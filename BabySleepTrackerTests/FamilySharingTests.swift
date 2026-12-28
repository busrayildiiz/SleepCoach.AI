#if DEBUG
import Foundation
import XCTest
@testable import BabySleepTracker

private final class Memory: Checkpoint {
    var bytes: Data?
    var fail = false
    func read() throws -> Data? { bytes }
    func replace(with data: Data, expecting previous: Data?) throws {
        guard try read() == previous else { throw SyncFailure.conflict }
        if fail { throw SyncFailure.unavailable }
        bytes = data
    }
}

// Each actor operation is one simulated server transaction.
private actor Server: Transport {
    enum Network { case online, offline, loseReply }
    private var network = Network.online
    private var members: Set<UUID>
    private let profile: UUID
    private var receipts: [UUID: (Scope, Mutation)] = [:]
    private var data: [UUID: Version] = [:]

    init(profile: UUID, members: Set<UUID>) {
        self.profile = profile
        self.members = members
    }

    func set(_ mode: Network) { network = mode }
    func revoke(_ id: UUID) { members.remove(id) }

    private func authorize(_ scope: Scope) throws {
        guard network != .offline else { throw SyncFailure.unavailable }
        guard scope.profile == profile, members.contains(scope.account) else { throw SyncFailure.forbidden }
    }

    func apply(_ op: Mutation, scope: Scope) throws {
        try authorize(scope)
        if let (owner, original) = receipts[op.operationID] {
            guard owner == scope, original == op else { throw SyncFailure.invalidChange }
            return
        }
        let current = data[op.recordID]
        guard (current?.revision ?? 0) == op.baseRevision,
              current == nil || current?.value != nil else { throw SyncFailure.conflict }
        data[op.recordID] = Version(revision: op.baseRevision + 1, value: op.value)
        receipts[op.operationID] = (scope, op)
        if network == .loseReply {
            network = .online
            throw SyncFailure.unavailable
        }
    }

    func snapshot(scope: Scope) throws -> [UUID: Version] {
        try authorize(scope)
        return data
    }
}

final class ReplicaTests: XCTestCase {
    private let mother = UUID(), father = UUID(), baby = UUID(), record = UUID()
    private let nap = Observation(kind: .nap, time: Date(timeIntervalSince1970: 1800000000))
    private let wake = Observation(kind: .morningWake, time: Date(timeIntervalSince1970: 1799990000))
    private lazy var server = Server(profile: baby, members: [mother, father])

    private func device(_ user: UUID, _ storage: Memory = Memory()) throws -> Replica {
        try Replica(scope: Scope(account: user, profile: baby), storage: storage)
    }

    func testUnchangedPollSkipsDiskWriteButStillChecksMembership() async throws {
        let disk = Memory()
        var replica = try device(mother, disk)
        try replica.write(nap, id: record)
        try await replica.sync(using: server)
        disk.fail = true
        try await replica.sync(using: server)
        await server.revoke(mother)
        do {
            try await replica.sync(using: server)
            XCTFail("Revoked user could refresh")
        } catch SyncFailure.forbidden {}
    }

    func testDiskReopenAndNewDeviceBeforeAndAfterUpload() async throws {
        struct SyntheticFile: Checkpoint {
            let url: URL
            func read() throws -> Data? {
                guard FileManager.default.fileExists(atPath: url.path) else { return nil }
                return try Data(contentsOf: url)
            }
            func replace(with data: Data, expecting previous: Data?) throws {
                guard try read() == previous else { throw SyncFailure.conflict }
                try data.write(to: url, options: .atomic)
            }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let scope = Scope(account: mother, profile: baby)
        do {
            var old = try Replica(scope: scope, storage: SyntheticFile(url: url))
            try old.write(nap, id: record)
        }
        var replacement = try device(mother)
        try await replacement.sync(using: server)
        XCTAssertTrue(replacement.records.isEmpty)
        var reopened = try Replica(scope: scope, storage: SyntheticFile(url: url))
        XCTAssertEqual(reopened.pendingCount, 1)
        try await reopened.sync(using: server)
        try await replacement.sync(using: server)
        XCTAssertEqual(replacement.records, [record: nap])
        XCTAssertEqual(try Replica(scope: scope, storage: SyntheticFile(url: url)).pendingCount, 0)
    }

    func testOfflineRestartAndLostAcknowledgement() async throws {
        let disk = Memory()
        var a = try device(mother, disk)
        try a.write(nap, id: record)
        try a.write(wake, id: UUID())
        for mode in [Server.Network.offline, .loseReply] {
            await server.set(mode)
            do { try await a.sync(using: server); XCTFail("Expected interruption") }
            catch SyncFailure.unavailable {}
            a = try device(mother, disk)
            XCTAssertEqual(a.pendingCount, 2)
            XCTAssertEqual(a.records.count, 2)
        }
        try await a.sync(using: server)
        XCTAssertEqual(a.pendingCount, 0)
        XCTAssertEqual(a.serverVersions[record]?.revision, 1)
        XCTAssertEqual(a.records.count, 2)
        XCTAssertTrue(a.conflicts.isEmpty)
    }

    func testConcurrentParentsAndReplacementDevice() async throws {
        var a = try device(mother)
        var b = try device(father)
        try a.write(nap, id: record)
        try b.write(wake, id: UUID())
        let shared = server
        @Sendable func upload(_ replica: Replica) async throws -> Replica {
            var copy = replica
            try await copy.sync(using: shared)
            return copy
        }
        let (one, two) = (a, b)
        async let first = upload(one)
        async let second = upload(two)
        var (left, right) = try await (first, second)
        try await left.sync(using: shared)
        try await right.sync(using: shared)
        var replacement = try device(mother)
        try await replacement.sync(using: shared)
        XCTAssertEqual(left.records.count, 2)
        XCTAssertEqual(left.records, right.records)
        XCTAssertEqual(left.records, replacement.records)
        XCTAssertEqual(replacement.pendingCount, 0)
    }

    func testSameBaseEditsPreserveBothAndDoNotBlockOtherRecords() async throws {
        var a = try device(mother)
        var b = try device(father)
        try a.write(nap, id: record)
        try await a.sync(using: server)
        try await b.sync(using: server)
        let early = Observation(kind: .nap, time: nap.time.addingTimeInterval(-60))
        let late = Observation(kind: .nap, time: nap.time.addingTimeInterval(60))
        try a.write(early, id: record)
        try b.write(late, id: record)
        try b.write(wake, id: UUID())
        try await a.sync(using: server)
        try await b.sync(using: server)
        XCTAssertEqual(b.conflicts, [record])
        XCTAssertEqual(b.records[record], late)
        XCTAssertEqual(b.serverVersions[record]?.value, early)
        XCTAssertEqual(b.pendingCount, 1)
        try b.resolve(record, keeping: .local)
        try await b.sync(using: server)
        try await a.sync(using: server)
        XCTAssertEqual(a.records, b.records)
        XCTAssertEqual(a.records[record], late)
        XCTAssertEqual(a.records.count, 2)
    }

    func testDeletedRecordCannotBeResurrectedByOfflineEdit() async throws {
        var a = try device(mother)
        var b = try device(father)
        try a.write(nap, id: record)
        try await a.sync(using: server)
        try await b.sync(using: server)
        try b.write(nap, id: record)
        try a.write(nil, id: record)
        try await a.sync(using: server)
        try await b.sync(using: server)
        XCTAssertThrowsError(try b.resolve(record, keeping: .local))
        try b.resolve(record, keeping: .server)
        XCTAssertTrue(b.records.isEmpty)
        XCTAssertThrowsError(try b.write(nap, id: record))
    }

    func testFailedCheckpointAndRevokedSession() async throws {
        let disk = Memory()
        var a = try device(mother, disk)
        disk.fail = true
        XCTAssertThrowsError(try a.write(nap, id: record))
        XCTAssertTrue(a.records.isEmpty)
        disk.fail = false
        try a.write(nap, id: record)
        XCTAssertThrowsError(try device(father, disk))
        await server.revoke(mother)
        do { try await a.sync(using: server); XCTFail("Expected denial") }
        catch SyncFailure.forbidden {}
        XCTAssertEqual(a.pendingCount, 1)
        var b = try device(father)
        try await b.sync(using: server)
        XCTAssertTrue(b.records.isEmpty)
    }
}

import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import BabySleepTracker

actor CaregiverHTTPStub {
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
    private func connect(_ stub: CaregiverHTTPStub) async throws -> SupabaseTransport {
        try await SupabaseTransport.signIn(project: "abcdefghijklmnopqrst",
            publishableKey: "sb_publishable_test", email: "anne@example.com",
            password: "fixture", send: { try await stub.send($0) })
    }

    func testLoginProfileWriteReadDeleteAndLogout() async throws {
        let stub = CaregiverHTTPStub([login, (200, #"[{"profile_id":"\#(scope.profile)","is_owner":true}]"#),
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
            "/rest/v1/rpc/sc_apply", "/rest/v1/rpc/sc_caregiver_snapshot", "/rest/v1/rpc/sc_apply",
            "/rest/v1/rpc/sc_caregiver_snapshot", "/auth/v1/logout"])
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
        let client = try await connect(CaregiverHTTPStub([login, (409, #"{"code":"PT409"}"#),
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
        let stub = CaregiverHTTPStub([login])
        let client = try await connect(stub)
        var replica = try Replica(scope: Scope(account: UUID(), profile: scope.profile), storage: TestStore())
        try replica.write(nap, id: id)
        do { try await replica.sync(using: client); XCTFail() } catch SyncFailure.wrongScope {}
        let calls = await stub.requests
        XCTAssertEqual(calls.count, 1)
    }

    func testInterruptedOrRejectedRequestsNeverDrainQueue() async throws {
        let stub = CaregiverHTTPStub([login, (403, #"{"code":"42501"}"#), (409, #"{"code":"23505"}"#),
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

import Foundation
import XCTest
@testable import BabySleepTracker

private final class MemorySession: SessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: Data?
    func read() throws -> Data? { lock.withLock { bytes } }
    func save(_ data: Data) throws { lock.withLock { bytes = data } }
    func clear() throws { lock.withLock { bytes = nil } }
}

private actor Gate {
    private var waiter: CheckedContinuation<Void, Never>?
    func pause() async { await withCheckedContinuation { waiter = $0 } }
    var waiting: Bool { waiter != nil }
    func resume() { waiter?.resume(); waiter = nil }
}

final class SupabaseSessionTests: XCTestCase {
    private let id = UUID()
    private let store = MemorySession()
    private func token(_ label: String, _ expiry: Int, user: UUID? = nil) -> (Int, String) {
        (200, #"{"user":{"id":"\#(user ?? id)"},"access_token":"a-\#(label)","refresh_token":"r-\#(label)","expires_at":\#(expiry)}"#)
    }
    private func manager(_ stub: CaregiverHTTPStub, at seconds: TimeInterval = 100, gate: Gate? = nil) throws -> SupabaseSession {
        try SupabaseSession(project: "abcdefghijklmnopqrst", key: "sb_publishable_test", store: store,
            now: { Date(timeIntervalSince1970: seconds) }) { request in
                let reply = try await stub.send(request)
                if request.url?.query == "grant_type=refresh_token" { await gate?.pause() }
                return reply
            }
    }

    func testRestoreAndRotateOnceForParallelReads() async throws {
        let stub = CaregiverHTTPStub([token("old", 200), token("new", 500), (200, "[]"), (200, "[]"), (204, "")])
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
        let stub = CaregiverHTTPStub([token("old", 800), (401, ""), token("new", 900), (401, "")])
        let session = try manager(stub)
        try await session.signIn(email: "anne@example.com", password: "fixture")
        do { _ = try await session.profiles(); XCTFail() } catch SupabaseTransport.SessionError.unauthorized {}
        let calls = await stub.requests
        XCTAssertEqual(calls.count, 4)
        XCTAssertEqual(calls.last?.value(forHTTPHeaderField: "Authorization"), "Bearer a-new")
    }

    func testTransientErrorsPreserveCredentialsButRevocationClearsThem() async throws {
        let stub = CaregiverHTTPStub([token("old", 120), (503, ""), (400, "{}"), token("wrong", 400, user: UUID()),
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
        let stub = CaregiverHTTPStub([token("old", 120)])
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
        let gate = Gate()
        let stub = CaregiverHTTPStub([token("old", 120), token("late", 500), (204, "")])
        let session = try manager(stub, gate: gate)
        try await session.signIn(email: "anne@example.com", password: "fixture")
        let task = Task { try await session.profiles() }
        for _ in 0..<200 {
            if await gate.waiting { break }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        guard await gate.waiting else { task.cancel(); return XCTFail("Refresh did not start") }
        try await session.signOut()
        await gate.resume()
        do { _ = try await task.value; XCTFail() } catch SessionFailure.signedOut {}
        XCTAssertNil(try store.read())
    }

    func testInvalidCredentialsAndUnreadableStorage() async throws {
        let stub = CaregiverHTTPStub([(400, #"{"code":"invalid_credentials"}"#)])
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

#endif

#if DEBUG
final class CaregiverTests: XCTestCase {
    private final class Files: PrivateVaultFiles {
        var data: Data?
        func read() throws -> Data? { data }
        func replace(with ciphertext: Data) throws { data = ciphertext }
        func delete() throws { data = nil }
    }
    private final class Keys: PrivateVaultKeys {
        var data: Data?
        func read() throws -> Data? { data }
        func create(_ proposed: Data) throws -> Data { data = proposed; return proposed }
        func delete() throws { data = nil }
    }

    func testRevocationAndReinvitePurgeOnlyObsoleteQueue() throws {
        let files = Files(), keys = Keys()
        let vault = SecureDataStore(files: files, keys: keys)
        let original = Scope(account: UUID(), profile: UUID(), membership: UUID())
        let other = Scope(account: original.account, profile: UUID())
        let fresh = Scope(account: original.account, profile: original.profile, membership: UUID())
        let generation = vault.generation
        func checkpoint(_ scope: Scope) -> FamilyCheckpoint {
            FamilyCheckpoint(vault: vault, scope: scope, generation: generation)
        }
        try FamilyCheckpoint.reconcile(vault, allowed: [original, other], selected: original, generation: generation)
        for scope in [original, other] {
            var replica = try Replica(scope: scope, storage: checkpoint(scope))
            try replica.write(Observation(kind: .nap, time: Date(timeIntervalSince1970: 1800000000),
                                          duration: 0, isOngoing: true), id: UUID())
        }
        XCTAssertNil(try XCTUnwrap(files.data).range(of: Data(original.account.uuidString.utf8)))
        try FamilyCheckpoint.reconcile(vault, allowed: [fresh, other], selected: fresh, generation: generation)
        XCTAssertNil(vault.object(forKey: FamilyCheckpoint.key(original)))
        XCTAssertThrowsError(try checkpoint(original).read())
        XCTAssertEqual(try Replica(scope: fresh, storage: checkpoint(fresh)).pendingCount, 0)
        XCTAssertEqual(try Replica(scope: other, storage: checkpoint(other)).pendingCount, 1)
        vault.lock()
        XCTAssertThrowsError(try checkpoint(other).read())
    }

    func testMembershipOnReadAndWriteAndNoRepeatedOrLateAlerts() async throws {
        let scope = Scope(account: UUID(), profile: UUID(), membership: UUID())
        let record = UUID()
        let now = Date(timeIntervalSinceReferenceDate: 800000000)
        let nap = Observation(kind: .nap, time: now, duration: 0, isOngoing: true)
        let login = #"{"access_token":"synthetic","user":{"id":"\#(scope.account)"}}"#
        let started = #"{"\#(record)":{"revision":1,"caregiver":"started","value":{"kind":"nap","time":800000000,"duration":0,"isOngoing":true}}}"#
        let ended = #"{"\#(record)":{"revision":2,"caregiver":null,"value":{"kind":"nap","time":800000000,"duration":1,"isOngoing":false,"endDate":800000060}}}"#
        let stub = CaregiverHTTPStub([(200, login), (200, "{}"), (200, started), (200, "2"), (200, ended)])
        let client = try await SupabaseTransport.signIn(project: "abcdefghijklmnopqrst", publishableKey: "sb_publishable_test",
            email: "fixture@example.com", password: "fixture", send: { try await stub.send($0) })
        let disk = Memory()
        var device = try Replica(scope: scope, storage: disk)
        XCTAssertFalse(device.hasBaseline)
        try await device.sync(using: client)
        XCTAssertTrue(try Replica(scope: scope, storage: disk).hasBaseline)
        try await device.sync(using: client)
        XCTAssertEqual(device.records[record], nap)
        XCTAssertEqual(device.caregiverEvent(since: [:], now: now), "started")
        XCTAssertNil(device.caregiverEvent(since: [:], now: now.addingTimeInterval(300)))
        let old = device.serverVersions
        XCTAssertNil(device.caregiverEvent(since: old, now: now))
        try device.write(Observation(kind: .nap, time: now, duration: 1, endDate: now.addingTimeInterval(60),
                                     isOngoing: false), id: record)
        try await device.sync(using: client)
        XCTAssertNil(device.caregiverEvent(since: old, now: now.addingTimeInterval(60)))
        let calls = await stub.requests
        for request in calls.dropFirst() {
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(payload["p_membership"] as? String, scope.membership?.uuidString)
        }
    }
}
#endif

#if DEBUG
extension SupabaseSessionTests {
    func testDevelopmentFamilyEndpointsUseTheCurrentSession() async throws {
        let profile = UUID(), parent = UUID(), invite = UUID()
        let stub = CaregiverHTTPStub([
            token("family", 900), (200, "\"\(profile)\""), (200, "\"\(invite)\""),
            (200, #"[{"account_id":"\#(parent)","pending":true}]"#), (204, "")
        ])
        let session = try manager(stub)
        try await session.signIn(email: "owner@example.com", password: "fixture")
        let created = try await session.create(profile)
        XCTAssertEqual(created, profile)
        try await session.invite(profile, parent)
        let pending = try await session.members(profile)
        XCTAssertEqual(pending.first?.account_id, parent)
        XCTAssertEqual(pending.first?.pending, true)
        try await session.revoke(profile, parent)
        let requests = await stub.requests
        XCTAssertEqual(requests.compactMap { $0.url?.lastPathComponent },
                       ["token", "sc_create_profile", "sc_invite", "sc_members", "sc_remove_parent"])
        for request in requests.dropFirst() {
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer a-family")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
            XCTAssertEqual(body["p_profile"], profile.uuidString)
        }
    }
}
#endif

#if DEBUG
extension SupabaseSessionTests {
    func testAPNsRegistrationIsScopedAndSendsExplicitQuietHours() async throws {
        let stub = CaregiverHTTPStub([token("push", 900), (204, ""), (204, ""), (204, ""), (204, "")])
        let session = try manager(stub)
        try await session.signIn(email: "fixture@example.com", password: "fixture")
        let device = UUID(), profile = UUID(), member = UUID()
        let registration = CaregiverRegistration(p_installation: device, p_token: String(repeating: "ab", count: 32),
            p_profile: profile, p_membership: member, p_zone: "Europe/Istanbul", p_start: 1320, p_end: 420)
        do { try await session.registerPush(registration, account: UUID()); XCTFail() }
        catch SyncFailure.wrongScope {}
        try await session.registerPush(registration, account: id)
        let ready = try await session.pushReady()
        XCTAssertTrue(ready)
        let unrestricted = CaregiverRegistration(p_installation: device, p_token: registration.p_token,
            p_profile: profile, p_membership: nil, p_zone: "UTC", p_start: nil, p_end: nil)
        try await session.registerPush(unrestricted, account: id)
        try await session.removePush(device)
        let calls = await stub.requests
        XCTAssertEqual(calls.compactMap { $0.url?.lastPathComponent },
            ["token", "sc_register_push", "caregiver-push", "sc_register_push", "sc_unregister_push"])
        XCTAssertNil(calls[2].value(forHTTPHeaderField: "Authorization"))
        let first = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(calls[1].httpBody)) as? [String: Any])
        XCTAssertEqual(first["p_start"] as? Int, 1320)
        XCTAssertEqual(first["p_end"] as? Int, 420)
        XCTAssertEqual(first["p_zone"] as? String, "Europe/Istanbul")
        XCTAssertEqual(first["p_membership"] as? String, member.uuidString)
        let second = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(calls[3].httpBody)) as? [String: Any])
        for key in ["p_membership", "p_start", "p_end"] { XCTAssertTrue(second[key] is NSNull) }
    }
}
#endif
