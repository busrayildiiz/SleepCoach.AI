import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import OfflineSync

actor Stub {
    var replies: [(Int, String)]
    var requests: [URLRequest] = []
    init(_ replies: [(Int, String)]) { self.replies = replies }
    func send(_ request: URLRequest) throws -> (Data, Int) {
        requests.append(request)
        guard !replies.isEmpty else { throw URLError(.notConnectedToInternet) }
        let (status, body) = replies.removeFirst()
        return (Data(body.utf8), status)
    }
}

private final class TestStore: Checkpoint {
    var data: Data?
    func read() throws -> Data? { data }
    func replace(with data: Data, expecting previous: Data?) throws {
        guard self.data == previous else { throw SyncFailure.conflict }
        self.data = data
    }
}

final class SupabaseTransportTests: XCTestCase {
    private let scope = Scope(account: UUID(), profile: UUID())
    private let id = UUID()
    private let nap = Observation(kind: .nap, time: Date(timeIntervalSinceReferenceDate: 810000000),
                                  duration: 75, isOngoing: false)
    private var login: (Int, String) {
        (200, #"{"access_token":"synthetic","user":{"id":"\#(scope.account)"}}"#)
    }
    private func connect(_ stub: Stub) async throws -> SupabaseTransport {
        try await SupabaseTransport.signIn(project: "abcdefghijklmnopqrst",
            publishableKey: "sb_publishable_test", email: "anne@example.com",
            password: "fixture", send: { try await stub.send($0) })
    }

    func testPendingWriteCannotBeReboundAfterReinvite() async throws {
        let original = Scope(account: scope.account, profile: scope.profile, membership: UUID())
        let replacement = Scope(account: scope.account, profile: scope.profile, membership: UUID())
        let store = TestStore()
        var replica = try Replica(scope: original, storage: store)
        try replica.write(nap, id: id)
        XCTAssertThrowsError(try Replica(scope: replacement, storage: store)) {
            XCTAssertEqual($0 as? SyncFailure, .wrongScope)
        }
        let stub = Stub([login, (403, #"{"code":"42501"}"#)])
        let client = try await connect(stub)
        do { try await replica.sync(using: client); XCTFail() } catch SyncFailure.forbidden {}
        let requests = await stub.requests
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: requests[1].httpBody!) as? [String: Any])
        XCTAssertEqual(body["p_membership"] as? String, original.membership?.uuidString)
        XCTAssertEqual(replica.pendingCount, 1)
    }

    func testLoginProfileWriteReadDeleteAndLogout() async throws {
        let stub = Stub([login, (200, #"[{"profile_id":"\#(scope.profile)","is_owner":true}]"#),
            (200, "1"), (200, #"{"\#(id)":{"revision":1,"value":{"kind":"nap","time":810000000,"duration":75,"isOngoing":false}}}"#),
            (200, "2"), (200, #"{"\#(id)":{"revision":2,"value":null}}"#), (204, "")])
        let client = try await connect(stub)
        let profiles = try await client.profiles()
        XCTAssertEqual(profiles.first?.id, scope.profile)
        XCTAssertEqual(profiles.first?.isOwner, true)
        var replica = try Replica(scope: scope, storage: TestStore())
        try replica.write(nap, id: id)
        try await replica.sync(using: client)
        XCTAssertEqual(replica.records[id], nap)
        try replica.write(nil, id: id)
        try await replica.sync(using: client)
        XCTAssertEqual(replica.serverVersions[id], Version(revision: 2, value: nil))
        XCTAssertEqual(replica.pendingCount, 0)
        try await client.signOut()
        let calls = await stub.requests
        XCTAssertEqual(calls.map { $0.url?.path }, ["/auth/v1/token", "/rest/v1/rpc/sc_profiles",
            "/rest/v1/rpc/sc_apply", "/rest/v1/rpc/sc_snapshot", "/rest/v1/rpc/sc_apply",
            "/rest/v1/rpc/sc_snapshot", "/auth/v1/logout"])
        XCTAssertEqual(calls.first?.url?.query, "grant_type=password")
        XCTAssertEqual(calls.last?.url?.query, "scope=local")
        XCTAssertNil(calls.first?.value(forHTTPHeaderField: "Authorization"))
        for call in calls.dropFirst() {
            XCTAssertEqual(call.value(forHTTPHeaderField: "Authorization"), "Bearer synthetic")
            XCTAssertEqual(call.value(forHTTPHeaderField: "apikey"), "sb_publishable_test")
        }
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: calls[4].httpBody!) as? [String: Any])
        XCTAssertTrue(body["p_value"] is NSNull)
        XCTAssertEqual(body["p_base"] as? Int, 1)
        XCTAssertEqual(body["p_record"] as? String, id.uuidString)
        XCTAssertEqual(body["p_profile"] as? String, scope.profile.uuidString)
    }

    func testOnlyRevisionConflictKeepsLocalProposalAlongsideServer() async throws {
        let client = try await connect(Stub([login, (409, #"{"code":"PT409"}"#),
            (200, #"{"\#(id)":{"revision":1,"value":{"kind":"nap","time":810000000,"duration":90,"isOngoing":false}}}"#)]))
        var replica = try Replica(scope: scope, storage: TestStore())
        try replica.write(nap, id: id)
        try await replica.sync(using: client)
        XCTAssertEqual(replica.conflicts, [id])
        XCTAssertEqual(replica.records[id], nap)
        XCTAssertEqual(replica.serverVersions[id]?.value?.duration, 90)
        XCTAssertEqual(replica.pendingCount, 1)
    }

    func testWrongAccountNeverContactsServer() async throws {
        let stub = Stub([login])
        let client = try await connect(stub)
        var replica = try Replica(scope: Scope(account: UUID(), profile: scope.profile), storage: TestStore())
        try replica.write(nap, id: id)
        do { try await replica.sync(using: client); XCTFail() } catch SyncFailure.wrongScope {}
        let calls = await stub.requests
        XCTAssertEqual(calls.count, 1)
    }

    func testInterruptedOrRejectedRequestsNeverDrainQueue() async throws {
        let stub = Stub([login, (403, #"{"code":"42501"}"#), (409, #"{"code":"23505"}"#),
                         (200, "2"), (200, "1"), (200, #"{"\#(id)":{"revision":2}}"#)])
        let client = try await connect(stub)
        let store = TestStore()
        var replica = try Replica(scope: scope, storage: store)
        try replica.write(nap, id: id)
        let before = store.data
        for expected in [SyncFailure.forbidden, .unavailable, .unavailable, .unavailable, .unavailable] {
            do { try await replica.sync(using: client); XCTFail() }
            catch { XCTAssertEqual(error as? SyncFailure, expected) }
            XCTAssertEqual(store.data, before)
            XCTAssertEqual(replica.pendingCount, 1)
        }
        let calls = await stub.requests
        let ops = try calls.filter { $0.url?.lastPathComponent == "sc_apply" }.map {
            try XCTUnwrap((JSONSerialization.jsonObject(with: $0.httpBody!) as? [String: Any])?["p_operation"] as? String)
        }
        XCTAssertEqual(Set(ops).count, 1)
    }

    func testRejectsUnsafeConfiguration() async throws {
        for (project, key) in [("evil.com/path", "sb_publishable_test"), ("abcdefghijklmnopqrst", "sb_secret_test")] {
            do {
                _ = try await SupabaseTransport.signIn(project: project, publishableKey: key,
                    email: "baba@example.com", password: "fixture") { _ in XCTFail(); return (Data(), 500) }
                XCTFail()
            } catch SyncFailure.invalidChange {}
        }
    }
}

#if DEBUG
extension SupabaseTransportTests {
    func testBothParentsReadFixtureWithoutUploading() async throws {
        for account in [DevelopmentCheck.Account.mother, .father] {
            let profiles = #"[{"profile_id":"aaaaaaaa-1111-4111-8111-111111111111","is_owner":\#(account == .mother)}]"#
            let snapshot = #"{"cccccccc-3333-4333-8333-333333333333":{"revision":3,"value":{"kind":"nap","time":810000000,"duration":75,"endDate":810004500,"isOngoing":false}}}"#
            let stub = Stub([login, (200, profiles), (200, snapshot), (204, "")])
            let client = try await connect(stub)
            try await DevelopmentCheck.verifyAndClose(client, account: account)
            let calls = await stub.requests
            XCTAssertEqual(calls.map { $0.url?.lastPathComponent }, ["token", "sc_profiles", "sc_snapshot", "logout"])
        }
    }

    func testOutsiderMustReceiveExplicitDatabaseDenial() async throws {
        for response in [(403, #"{"code":"42501"}"#), (401, ""), (403, ""), (200, "{}")] {
            let stub = Stub([login, (200, "[]"), response, (204, "")])
            let client = try await connect(stub)
            do {
                try await DevelopmentCheck.verifyAndClose(client, account: .outsider)
                XCTAssertTrue(response.1.contains("42501"))
            } catch {
                XCTAssertFalse(response.1.contains("42501"))
            }
            let calls = await stub.requests
            XCTAssertEqual(calls.last?.url?.lastPathComponent, "logout")
        }
    }
}
#endif
