import Foundation
import XCTest
@testable import OfflineSync

private final class MemorySession: SessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: Data?
    func read() throws -> Data? { lock.withLock { bytes } }
    func save(_ data: Data) throws { lock.withLock { bytes = data } }
    func clear() throws { lock.withLock { bytes = nil } }
}

private actor Gate {
    private let started: XCTestExpectation
    private var waiter: CheckedContinuation<Void, Never>?
    private var released = false

    init(started: XCTestExpectation) { self.started = started }

    func pause() async {
        guard !released else { return }
        await withCheckedContinuation {
            waiter = $0
            started.fulfill()
        }
    }

    func resume() {
        released = true
        waiter?.resume()
        waiter = nil
    }
}

final class SupabaseSessionTests: XCTestCase {
    private let id = UUID()
    private let store = MemorySession()
    private func token(_ label: String, _ expiry: Int, user: UUID? = nil) -> (Int, String) {
        (200, #"{"user":{"id":"\#(user ?? id)"},"access_token":"a-\#(label)","refresh_token":"r-\#(label)","expires_at":\#(expiry)}"#)
    }
    private func manager(_ stub: Stub, at seconds: TimeInterval = 100, gate: Gate? = nil) throws -> SupabaseSession {
        try SupabaseSession(project: "abcdefghijklmnopqrst", key: "sb_publishable_test", store: store,
            now: { Date(timeIntervalSince1970: seconds) }) { request in
                let reply = try await stub.send(request)
                if request.url?.query == "grant_type=refresh_token" { await gate?.pause() }
                return reply
            }
    }

    func testRestoreAndRotateOnceForParallelReads() async throws {
        let stub = Stub([token("old", 200), token("new", 500), (200, "[]"), (200, "[]"), (204, "")])
        try await manager(stub).signIn(email: "anne@example.com", password: "fixture")
        let restored = try manager(stub, at: 160)
        async let first = restored.profiles()
        async let second = restored.profiles()
        _ = try await (first, second)
        let saved = try await restored.savedAccount()
        XCTAssertEqual(saved, id)
        let data = try XCTUnwrap(store.read())
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("r-new"))
        XCTAssertFalse(json.contains("r-old") || json.contains("fixture"))
        try await restored.signOut()
        XCTAssertNil(try store.read())
        let calls = await stub.requests
        XCTAssertEqual(calls.filter { $0.url?.query == "grant_type=refresh_token" }.count, 1)
        XCTAssertEqual(calls.count, 5)
        for call in calls.dropFirst(2) {
            XCTAssertEqual(call.value(forHTTPHeaderField: "Authorization"), "Bearer a-new")
        }
    }

    func testUnauthorizedRetriesOnce() async throws {
        let stub = Stub([token("old", 800), (401, ""), token("new", 900), (401, "")])
        let session = try manager(stub)
        try await session.signIn(email: "anne@example.com", password: "fixture")
        do { _ = try await session.profiles(); XCTFail() } catch SupabaseTransport.SessionError.unauthorized {}
        let calls = await stub.requests
        XCTAssertEqual(calls.count, 4)
        XCTAssertEqual(calls.last?.value(forHTTPHeaderField: "Authorization"), "Bearer a-new")
    }

    func testTransientErrorsPreserveCredentialsButRevocationClearsThem() async throws {
        let stub = Stub([token("old", 120), (503, ""), (400, "{}"), token("wrong", 400, user: UUID()),
                         (400, #"{"code":"refresh_token_not_found"}"#)])
        let session = try manager(stub)
        try await session.signIn(email: "anne@example.com", password: "fixture")
        let before = try store.read()
        for expected in [SyncFailure.unavailable, .unavailable, .wrongScope] {
            do { _ = try await session.profiles(); XCTFail() }
            catch { XCTAssertEqual(error as? SyncFailure, expected) }
            XCTAssertEqual(try store.read(), before)
        }
        do { _ = try await session.profiles(); XCTFail() } catch SessionFailure.signedOut {}
        XCTAssertNil(try store.read())
    }

    func testOfflineSignOutAndScopeIsolation() async throws {
        let stub = Stub([token("old", 120)])
        let session = try manager(stub)
        try await session.signIn(email: "anne@example.com", password: "fixture")
        do { try await session.signIn(email: "baba@example.com", password: "fixture"); XCTFail() }
        catch SessionFailure.alreadySignedIn {}
        do { _ = try await session.snapshot(scope: Scope(account: UUID(), profile: UUID())); XCTFail() }
        catch SyncFailure.wrongScope {}
        let requests = await stub.requests
        XCTAssertEqual(requests.count, 1)
        do { _ = try await session.profiles(); XCTFail() } catch SyncFailure.unavailable {}
        XCTAssertNotNil(try store.read())
        do { try await session.signOut(); XCTFail() } catch SessionFailure.remoteLogout {}
        XCTAssertNil(try store.read())
    }

    func testLogoutDuringRefreshDiscardsLateReply() async throws {
        let started = expectation(description: "Refresh reply is held until sign-out")
        let gate = Gate(started: started)
        let stub = Stub([token("old", 120), token("late", 500), (204, "")])
        let session = try manager(stub, gate: gate)
        try await session.signIn(email: "anne@example.com", password: "fixture")
        let task = Task { try await session.profiles() }
        guard await XCTWaiter.fulfillment(of: [started], timeout: 1) == .completed else {
            task.cancel()
            await gate.resume()
            return XCTFail("Refresh did not start")
        }
        do {
            try await session.signOut()
        } catch {
            await gate.resume()
            throw error
        }
        await gate.resume()
        do { _ = try await task.value; XCTFail() } catch SessionFailure.signedOut {}
        XCTAssertNil(try store.read())
    }

    func testInvalidCredentialsAndUnreadableStorage() async throws {
        let stub = Stub([(400, #"{"code":"invalid_credentials"}"#)])
        let session = try manager(stub)
        do { try await session.signIn(email: "anne@example.com", password: "fixture"); XCTFail() }
        catch SyncFailure.forbidden {}
        XCTAssertNil(try store.read())
        try store.save(Data([0]))
        do { _ = try await session.profiles(); XCTFail() } catch SessionFailure.storage {}
        XCTAssertEqual(try store.read(), Data([0]))
        let calls = await stub.requests
        XCTAssertEqual(calls.count, 1)
    }

    #if canImport(Security)
    func testIsolatedKeychainItems() throws {
        let first = SessionKeychain(project: UUID().uuidString)
        let second = SessionKeychain(project: UUID().uuidString)
        defer { try? first.clear() }
        try first.save(Data([1]))
        try first.save(Data([2]))
        XCTAssertEqual(try first.read(), Data([2]))
        XCTAssertNil(try second.read())
        try first.clear()
        XCTAssertNil(try first.read())
    }
    #endif
}

#if DEBUG
extension SupabaseSessionTests {
    func testMembershipCheckRequiresMatchingSessionAndSuccessfulList() async throws {
        let profile = TestProfile.original.id
        let membership = UUID()
        let stub = Stub([token("parent", 900), (503, ""), (403, #"{"code":"42501"}"#),
            (200, #"[{"profile_id":"\#(profile)","is_owner":false}]"#),
            (200, #"[{"profile_id":"\#(profile)","is_owner":false,"membership_id":"\#(membership)"}]"#), (200, "[]")])
        let session = try manager(stub)
        try await session.signIn(email: "baba@example.com", password: "fixture")
        do { _ = try await session.accessibleTestProfiles(account: UUID()); XCTFail() } catch SyncFailure.wrongScope {}
        do { _ = try await session.accessibleTestProfiles(account: id); XCTFail() } catch SyncFailure.unavailable {}
        do { _ = try await session.accessibleTestProfiles(account: id); XCTFail() } catch SyncFailure.forbidden {}
        do { _ = try await session.accessibleTestProfiles(account: id); XCTFail() } catch SyncFailure.unavailable {}
        let before = try await session.accessibleTestProfiles(account: id)
        XCTAssertEqual(before[profile]?.membership, membership)
        let after = try await session.accessibleTestProfiles(account: id)
        XCTAssertTrue(after.isEmpty)
    }

    func testOwnerFamilyRPCsBindProfileAndRecipient() async throws {
        let profile = TestProfile.sharing.id
        let other = UUID(), invite = UUID()
        let stub = Stub([token("owner", 900), (200, "\"\(profile)\""),
            (200, "\"\(invite)\""),
            (200, #"[{"profile_id":"\#(profile)","is_owner":true},{"profile_id":"\#(UUID())","is_owner":true}]"#),
            (200, "[]"), (200, #"[{"account_id":"\#(other)","pending":true}]"#), (204, "")])
        let session = try manager(stub)
        try await session.signIn(email: "anne@example.com", password: "fixture")
        try await session.updateFamily(.create, account: id)
        try await session.updateFamily(.invite(other), account: id)
        let family = try await session.family()
        XCTAssertEqual(family.profiles.count, 1)
        XCTAssertEqual(try family.scope(for: .sharing), Scope(account: id, profile: profile))
        XCTAssertThrowsError(try family.scope(for: .original))
        XCTAssertEqual(family.members.first?.account_id, other)
        XCTAssertEqual(family.members.first?.pending, true)
        try await session.updateFamily(.remove(other), account: id)
        let calls = await stub.requests
        XCTAssertEqual(calls.dropFirst().map { $0.url?.lastPathComponent },
                       ["sc_create_profile", "sc_invite", "sc_profiles", "sc_invitations", "sc_members", "sc_remove_parent"])
        for index in [1, 2, 5, 6] {
            let payload = try JSONDecoder().decode([String: UUID].self, from: XCTUnwrap(calls[index].httpBody))
            XCTAssertEqual(payload["p_profile"], profile)
            if index == 2 { XCTAssertEqual(payload["p_recipient"], other) }
            if index == 6 { XCTAssertEqual(payload["p_account"], other) }
        }
    }

    func testInvitationAcceptanceAndRevocation() async throws {
        let profile = TestProfile.sharing.id
        let sender = UUID(), invitation = UUID()
        let stub = Stub([token("parent", 900), (200, "[]"),
            (200, #"[{"sender":"\#(sender)","token":"\#(invitation)","expires_at":"2030-01-01T00:00:00Z"}]"#),
            (200, "\"\(profile)\""), (200, #"[{"profile_id":"\#(profile)","is_owner":false}]"#),
            (200, "[]"), (200, "[]"), (200, "[]")])
        let session = try manager(stub)
        try await session.signIn(email: "baba@example.com", password: "fixture")
        let before = try await session.family()
        XCTAssertThrowsError(try before.scope(for: .sharing))
        let incoming = try XCTUnwrap(before.invitations.first)
        XCTAssertEqual(incoming.sender, sender)
        try await session.updateFamily(.accept(incoming.token), account: id)
        let joined = try await session.family()
        XCTAssertEqual(try joined.scope(for: .sharing).profile, profile)
        let revoked = try await session.family()
        XCTAssertThrowsError(try revoked.scope(for: .sharing))
        let calls = await stub.requests
        XCTAssertFalse(calls.contains { $0.url?.lastPathComponent == "sc_members" })
        let body = try JSONDecoder().decode([String: UUID].self, from: XCTUnwrap(calls[3].httpBody))
        XCTAssertEqual(body, ["p_token": invitation])
    }

    func testWrongAccountAndSelfInviteDoNotMakeRequests() async throws {
        let stub = Stub([token("parent", 900), (403, #"{"code":"42501"}"#)])
        let session = try manager(stub)
        try await session.signIn(email: "baba@example.com", password: "fixture")
        do { try await session.updateFamily(.create, account: UUID()); XCTFail() } catch SyncFailure.wrongScope {}
        do { try await session.updateFamily(.invite(id), account: id); XCTFail() } catch SyncFailure.invalidChange {}
        do { try await session.updateFamily(.remove(UUID()), account: id); XCTFail() } catch SyncFailure.forbidden {}
        let calls = await stub.requests
        XCTAssertEqual(calls.count, 2)
    }
}
#endif
