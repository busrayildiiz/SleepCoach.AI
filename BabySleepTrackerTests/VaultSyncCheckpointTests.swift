import XCTest
import OfflineSync
@testable import BabySleepTracker

private final class SyntheticKeys: PrivateVaultKeys {
    private var key: Data?
    func read() throws -> Data? { key }
    func create(_ proposed: Data) throws -> Data {
        if let key { return key }
        key = proposed
        return proposed
    }
    var failDelete = false
    func delete() throws {
        if failDelete { throw SecureStorageFailure.keyUnavailable }
        key = nil
    }
}

private actor SyntheticTransport: Transport {
    private let beforeReply: () -> Void
    init(beforeReply: @escaping () -> Void = {}) { self.beforeReply = beforeReply }
    var online = false
    var requests = 0
    private(set) var appliedIDs: [UUID] = []
    private var receipts: [UUID: Mutation] = [:]
    private var forcedReply: [UUID: Version]?
    func overrideSnapshot(_ reply: [UUID: Version]?) { forcedReply = reply }
    private var versions: [UUID: Version] = [:]
    func connect() { online = true }
    func apply(_ change: Mutation, scope: Scope) throws {
        requests += 1
        guard online else { throw SyncFailure.unavailable }
        if let original = receipts[change.operationID] {
            guard original == change else { throw SyncFailure.invalidChange }
            return
        }
        guard (versions[change.recordID]?.revision ?? 0) == change.baseRevision else {
            throw SyncFailure.conflict
        }
        appliedIDs.append(change.recordID)
        receipts[change.operationID] = change
        versions[change.recordID] = Version(revision: change.baseRevision + 1, value: change.value)
    }
    func snapshot(scope: Scope) throws -> [UUID: Version] {
        beforeReply()
        return forcedReply ?? versions
    }
}

final class VaultSyncCheckpointTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let keys = SyntheticKeys()
    private let scope = Scope(account: UUID(), profile: UUID())
    private let nap = OfflineSync.Observation(kind: .nap, time: Date(timeIntervalSince1970: 1_800_000_000))
    private let id = UUID()
    private var files: ProtectedVaultFile { ProtectedVaultFile(directory: directory) }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    func testObservationSavesQueueLinkedEventsAndEditsAcrossRestart() async throws {
        let store = SecureDataStore(files: files, keys: keys, observationQueue: .init(scope: scope))
        let sleeps = SleepRecordPersistence(defaults: store)
        let wakes = DailyWakeRecordPersistence(defaults: store)
        let start = nap.time
        let end = start.addingTimeInterval(3600)
        let night = SleepRecord(date: start, duration: 60, kind: .nightSleep, createdAt: start, endDate: end)
        let pause = SleepRecord(date: start.addingTimeInterval(600), duration: 5, kind: .break,
                                parentNapID: night.id, createdAt: start)
        let wake = DailyWakeRecord(day: start, wakeTime: end)
        XCTAssertTrue(sleeps.save([pause, night]))
        XCTAssertTrue(wakes.save([wake]))
        XCTAssertTrue(sleeps.save([night, pause]))
        store.reload()
        var replica = try store.offlineReplica(for: scope)
        XCTAssertEqual(replica.pendingCount, 3)
        XCTAssertEqual(replica.records[night.id]?.kind, .nightSleep)
        XCTAssertEqual(replica.records[night.id]?.endDate, end)
        XCTAssertEqual(replica.records[night.id]?.createdAt, start)
        XCTAssertEqual(replica.records[pause.id]?.kind, .awakeBreak)
        XCTAssertEqual(replica.records[pause.id]?.parentNapID, night.id)
        XCTAssertEqual(replica.records[pause.id]?.duration, 5)
        XCTAssertEqual(replica.records[wake.id]?.kind, .morningWake)
        XCTAssertEqual(replica.records[wake.id]?.day, start)
        XCTAssertEqual(replica.records[wake.id]?.time, end)
        let server = SyntheticTransport()
        await server.connect()
        try await replica.sync(using: server)
        let moved = DailyWakeRecord(id: wake.id, day: start, wakeTime: end.addingTimeInterval(60))
        XCTAssertTrue(wakes.save([moved]))
        XCTAssertTrue(sleeps.save([]))
        var edited = try store.offlineReplica(for: scope)
        XCTAssertEqual(edited.pendingCount, 3)
        try await edited.sync(using: server)
        let order = await server.appliedIDs
        XCTAssertEqual(order, [night.id, pause.id, wake.id, wake.id, pause.id, night.id])
        XCTAssertEqual(edited.records.count, 1)
        XCTAssertEqual(edited.records[wake.id]?.time, moved.wakeTime)
        XCTAssertTrue(wakes.save([]))
        XCTAssertEqual(try store.offlineReplica(for: scope).pendingCount, 1)
    }

    func testQueueDisabledByDefaultAndExistingHistoryIsNotImported() throws {
        let local = SecureDataStore(files: files, keys: keys)
        let old = SleepRecord(date: nap.time, duration: 10, createdAt: nap.time)
        XCTAssertTrue(SleepRecordPersistence(defaults: local).save([old]))
        XCTAssertEqual(try local.offlineReplica(for: scope).pendingCount, 0)
        local.lock()
        let store = SecureDataStore(files: files, keys: keys, observationQueue: .init(scope: scope))
        let ongoing = SleepRecord(date: nap.time, duration: 0, isOngoing: true, createdAt: nap.time)
        XCTAssertTrue(SleepRecordPersistence(defaults: store).save([old, ongoing]))
        let replica = try store.offlineReplica(for: scope)
        XCTAssertEqual(replica.pendingCount, 1)
        XCTAssertNil(replica.records[old.id])
        XCTAssertEqual(replica.records[ongoing.id]?.kind, .nap)
        XCTAssertEqual(replica.records[ongoing.id]?.isOngoing, true)
        XCTAssertNil(replica.records[ongoing.id]?.endDate)
    }

    func testOrphanBreakAndWrongScopeCannotReplaceHistory() throws {
        let store = SecureDataStore(files: files, keys: keys, observationQueue: .init(scope: scope))
        let sleep = SleepRecord(date: nap.time, duration: 20, createdAt: nap.time)
        let pause = SleepRecord(date: nap.time, duration: 2, kind: .break,
                                parentNapID: sleep.id, createdAt: nap.time)
        try store.write(["sleepRecords": JSONEncoder().encode([sleep, pause])])
        let before = try files.read()
        XCTAssertThrowsError(try store.write(["sleepRecords": JSONEncoder().encode([pause])]))
        XCTAssertTrue(store.isAvailable)
        XCTAssertTrue(try files.read() == before)
        store.lock()
        let other = Scope(account: UUID(), profile: scope.profile)
        let reopened = SecureDataStore(files: files, keys: keys, observationQueue: .init(scope: other))
        XCTAssertThrowsError(try reopened.write(["sleepRecords": JSONEncoder().encode([sleep])]))
        XCTAssertTrue(try files.read() == before)
        XCTAssertEqual(try reopened.offlineReplica(for: other).pendingCount, 0)
    }

    func testCombinedWriteRollsBackBothCollectionsAndQueue() throws {
        var fail = false
        let disk = ProtectedVaultFile(directory: directory) { bytes, url, options in
            if fail { throw SecureStorageFailure.writeFailed }
            try bytes.write(to: url, options: options)
        }
        let store = SecureDataStore(files: disk, keys: keys, observationQueue: .init(scope: scope))
        let sleep = SleepRecord(date: nap.time, duration: 20, createdAt: nap.time)
        let wake = DailyWakeRecord(day: nap.time, wakeTime: nap.time)
        let update = ["sleepRecords": try JSONEncoder().encode([sleep]),
                      "dailyWakeRecords_v1": try JSONEncoder().encode([wake])]
        fail = true
        XCTAssertThrowsError(try store.write(update))
        fail = false
        store.reload()
        XCTAssertNil(store.data(forKey: "sleepRecords"))
        XCTAssertNil(store.data(forKey: "dailyWakeRecords_v1"))
        XCTAssertEqual(try store.offlineReplica(for: scope).pendingCount, 0)
        try store.write(update)
        XCTAssertEqual(try store.offlineReplica(for: scope).pendingCount, 2)
        try store.write([ObservationCompletionPending.key: Data()])
        XCTAssertThrowsError(try store.offlineReplica(for: scope))
        try store.write([:], removing: [ObservationCompletionPending.key])
        XCTAssertEqual(try store.offlineReplica(for: scope).pendingCount, 2)
    }

    func testEncryptedQueueSurvivesOfflineRestartAndAcknowledgement() async throws {
        let server = SyntheticTransport()
        let existing = Data("synthetic history".utf8)
        do {
            let store = SecureDataStore(files: files, keys: keys)
            try store.write(["sleepRecords": existing])
            var replica = try store.offlineReplica(for: scope)
            try replica.write(nap, id: id)
            do {
                try await replica.sync(using: server)
                XCTFail("Expected interruption")
            } catch SyncFailure.unavailable {}
            let encrypted = try XCTUnwrap(files.read())
            let clear = try XCTUnwrap(VaultSyncCheckpoint(store: store, scope: scope).read())
            XCTAssertNil(encrypted.range(of: clear))
            XCTAssertNil(encrypted.range(of: Data(id.uuidString.utf8)))
        }
        let reopened = SecureDataStore(files: files, keys: keys)
        var recovered = try reopened.offlineReplica(for: scope)
        XCTAssertEqual(recovered.pendingCount, 1)
        XCTAssertEqual(recovered.records[id], nap)
        await server.connect()
        try await recovered.sync(using: server)
        reopened.reload()
        let synced = try reopened.offlineReplica(for: scope)
        XCTAssertEqual(synced.pendingCount, 0)
        XCTAssertEqual(synced.records[id], nap)
        XCTAssertEqual(reopened.data(forKey: "sleepRecords"), existing)
    }

    func testMissingAcknowledgedRecordKeepsEncryptedQueueAcrossRestart() async throws {
        let server = SyntheticTransport()
        await server.connect()
        await server.overrideSnapshot([:])
        let store = SecureDataStore(files: files, keys: keys)
        var replica = try store.offlineReplica(for: scope)
        try replica.write(nap, id: id)
        let before = try files.read()
        do {
            try await replica.sync(using: server)
            XCTFail("Missing record acknowledged")
        } catch SyncFailure.unavailable {}
        XCTAssertTrue(try files.read() == before)
        store.reload()
        var reopened = try store.offlineReplica(for: scope)
        XCTAssertEqual(reopened.pendingCount, 1)
        XCTAssertEqual(reopened.records[id], nap)
        await server.overrideSnapshot(nil)
        try await reopened.sync(using: server)
        XCTAssertEqual(reopened.pendingCount, 0)
        XCTAssertEqual(reopened.serverVersions[id]?.revision, 1)
        XCTAssertTrue(reopened.conflicts.isEmpty)
    }

    func testStaleSnapshotCannotRollBackOrResurrectVaultRecords() async throws {
        let server = SyntheticTransport()
        await server.connect()
        let store = SecureDataStore(files: files, keys: keys)
        var replica = try store.offlineReplica(for: scope)
        try replica.write(nap, id: id)
        try await replica.sync(using: server)
        try replica.write(nil, id: id)
        try await replica.sync(using: server)
        let before = try files.read()
        for revision in [1, 2, 3] {
            await server.overrideSnapshot([id: Version(revision: revision, value: nap)])
            do {
                try await replica.sync(using: server)
                XCTFail("Deleted observation restored")
            } catch SyncFailure.unavailable {}
            XCTAssertTrue(try files.read() == before)
        }
        store.reload()
        let reopened = try store.offlineReplica(for: scope)
        XCTAssertTrue(reopened.records.isEmpty)
        XCTAssertEqual(reopened.serverVersions[id]?.revision, 2)
    }

    func testIsolationAndStaleCopies() throws {
        let store = SecureDataStore(files: files, keys: keys)
        var first = try store.offlineReplica(for: scope)
        var stale = first
        try first.write(nap, id: id)
        XCTAssertThrowsError(try stale.write(nap, id: UUID()))
        XCTAssertTrue(store.isAvailable)
        for other in [Scope(account: UUID(), profile: scope.profile),
                      Scope(account: scope.account, profile: UUID())] {
            var separate = try store.offlineReplica(for: other)
            XCTAssertTrue(separate.records.isEmpty)
            try separate.write(nap, id: UUID())
        }
        XCTAssertEqual(try store.offlineReplica(for: scope).records, [id: nap])
    }

    func testLockReloadAndEraseInvalidateQueuedWork() async throws {
        let store = SecureDataStore(files: files, keys: keys)
        var replica = try store.offlineReplica(for: scope)
        try replica.write(nap, id: id)
        store.lock()
        XCTAssertThrowsError(try store.offlineReplica(for: scope))
        store.reload()
        let server = SyntheticTransport()
        await server.connect()
        do {
            try await replica.sync(using: server)
            XCTFail("Stale session must not send")
        } catch SecureStorageFailure.staleOperation {}
        let requests = await server.requests
        XCTAssertEqual(requests, 0)
        var current = try store.offlineReplica(for: scope)
        try store.eraseAll()
        XCTAssertThrowsError(try current.write(nap, id: UUID()))
        XCTAssertTrue(try store.offlineReplica(for: scope).records.isEmpty)
    }

    func testLateReplyAfterLockCannotAcknowledgePendingChange() async throws {
        let store = SecureDataStore(files: files, keys: keys)
        var replica = try store.offlineReplica(for: scope)
        try replica.write(nap, id: id)
        let before = try files.read()
        let server = SyntheticTransport {
            store.lock()
            store.reload()
        }
        await server.connect()
        do {
            try await replica.sync(using: server)
            XCTFail("A reply from the previous generation was committed")
        } catch SecureStorageFailure.staleOperation {}
        XCTAssertEqual(try files.read(), before)
        let reopened = try store.offlineReplica(for: scope)
        XCTAssertEqual(reopened.pendingCount, 1)
        XCTAssertEqual(reopened.records, [id: nap])
        XCTAssertTrue(reopened.serverVersions.isEmpty)
    }

    func testFailedReplacementRetainsPreviousEncryptedQueue() throws {
        var fail = false
        let disk = ProtectedVaultFile(directory: directory) { data, url, options in
            if fail { throw SecureStorageFailure.writeFailed }
            try data.write(to: url, options: options)
        }
        let store = SecureDataStore(files: disk, keys: keys)
        var replica = try store.offlineReplica(for: scope)
        try replica.write(nap, id: id)
        let before = try files.read()
        fail = true
        XCTAssertThrowsError(try replica.write(nap, id: UUID()))
        XCTAssertEqual(try files.read(), before)
        store.reload()
        XCTAssertEqual(try store.offlineReplica(for: scope).records, [id: nap])
    }

    func testInvalidCheckpointOrTamperedCiphertextDoesNotResetHistory() throws {
        let store = SecureDataStore(files: files, keys: keys)
        let key = VaultSyncCheckpoint(store: store, scope: scope).key
        for bad in ["wrong type" as Any, Data([1, 2, 3]) as Any] {
            try store.write([key: bad])
            let before = try files.read()
            XCTAssertThrowsError(try store.offlineReplica(for: scope))
            XCTAssertEqual(try files.read(), before)
        }
        var bytes = try XCTUnwrap(files.read())
        bytes[bytes.count - 1] ^= 1
        try files.replace(with: bytes)
        store.reload()
        XCTAssertFalse(store.isAvailable)
        XCTAssertThrowsError(try store.offlineReplica(for: scope))
        XCTAssertEqual(try files.read(), bytes)
    }
}

#if DEBUG
extension VaultSyncCheckpointTests {
    func testRestorePersistsFullProfileAndRejectsIncompleteOrOlderRetries() async throws {
        let project = "abcdefghijklmnopqrst"
        func open() throws -> DevelopmentVault {
            try DevelopmentVault(account: scope.account, project: project, root: directory, testKeys: keys)
        }
        let server = SyntheticTransport()
        let start = nap.time
        let night = UUID(), pause = UUID(), wake = UUID(), removed = UUID()
        let snapshot: [UUID: Version] = [
            id: Version(revision: 1, value: nap),
            night: Version(revision: 3, value: .init(kind: .nightSleep, time: start, duration: 480)),
            pause: Version(revision: 2, value: .init(kind: .awakeBreak, time: start.addingTimeInterval(600),
                                                     duration: 5, parentNapID: night)),
            wake: Version(revision: 4, value: .init(kind: .morningWake, time: start.addingTimeInterval(28800),
                                                    day: start)),
            removed: Version(revision: 5, value: nil)
        ]
        await server.overrideSnapshot(snapshot)
        let count = try await open().restore(using: server)
        XCTAssertEqual(count, 4)
        let storage = try DevelopmentVault.Storage(account: scope.account, project: project, profile: .original,
                                                   root: directory, testKeys: keys)
        let before = try XCTUnwrap(storage.files.read())
        let reopened = try open()
        let repeated = try await reopened.restore(using: server)
        XCTAssertEqual(repeated, count)
        _ = try await reopened.synchronize(using: server)
        var stale = snapshot
        stale[wake] = Version(revision: 3, value: snapshot[wake]?.value)
        for reply in [stale, snapshot.filter { $0.key != removed }, snapshot.filter { $0.key != night }] {
            await server.overrideSnapshot(reply)
            do { _ = try await reopened.restore(using: server); XCTFail("Invalid restore accepted") }
            catch SyncFailure.unavailable {}
        }
        XCTAssertEqual(try storage.files.read(), before)
        let store = SecureDataStore(files: storage.files, keys: keys)
        let profile = Scope(account: scope.account, profile: TestProfile.original.id)
        XCTAssertEqual(try store.offlineReplica(for: profile).serverVersions, snapshot)
        let requests = await server.requests
        XCTAssertEqual(requests, 0)
    }

    func testDeviceRestoreReopensVaultAndRemovesKeyOnRevocation() async throws {
        // The simulator uses the app's Keychain under a unique account per test.
        // The portable Linux suite exercises the same flow with in-memory keys.
        #if targetEnvironment(simulator)
        let keyOverride: (any PrivateVaultKeys)? = nil
        #else
        let keyOverride: (any PrivateVaultKeys)? = keys
        #endif
        let project = "abcdefghijklmnopqrst"
        let profile = Scope(account: scope.account, profile: TestProfile.original.id)
        func storage() throws -> DevelopmentVault.Storage {
            try DevelopmentVault.Storage(account: profile.account, project: project, profile: .original,
                                         root: directory, testKeys: keyOverride)
        }
        func open() throws -> DevelopmentVault {
            try DevelopmentVault(account: profile.account, project: project, root: directory, testKeys: keyOverride)
        }
        let initial = try storage()
        guard try initial.keys.read() == nil else { return XCTFail("Expected an unused test account") }
        defer { try? initial.keys.delete() }

        let server = SyntheticTransport()
        let snapshot = [id: Version(revision: 3, value: nap)]
        await server.overrideSnapshot(snapshot)
        let count = try await open().restore(using: server)
        XCTAssertEqual(count, 1)
        let sealed = try XCTUnwrap(initial.files.read())
        XCTAssertNil(sealed.range(of: Data(id.uuidString.utf8)))

        let reopened = try storage()
        XCTAssertEqual(try reopened.keys.read()?.count, 32)
        let store = SecureDataStore(files: reopened.files, keys: reopened.keys)
        XCTAssertEqual(try store.offlineReplica(for: profile).serverVersions, snapshot)
        store.lock()
        let repeated = try await open().restore(using: server)
        XCTAssertEqual(repeated, count)
        XCTAssertEqual(try reopened.files.read(), sealed)

        try reopened.reconcile(allowed: false)
        XCTAssertNil(try storage().keys.read())
        XCTAssertNil(try storage().files.read())
        XCTAssertThrowsError(try open()) { XCTAssertEqual($0 as? SyncFailure, .forbidden) }
    }

    func testDeviceRestoreSkipsPendingQueueWithoutContactingServer() async throws {
        let vault = try DevelopmentVault(account: scope.account, project: "abcdefghijklmnopqrst",
                                         root: directory, testKeys: keys)
        _ = try vault.enqueue()
        let server = SyntheticTransport { XCTFail("Unexpected snapshot") }
        let count = try await vault.restore(using: server)
        XCTAssertNil(count)
        XCTAssertEqual(try vault.status(), .queued(minutes: 30))
        let requests = await server.requests
        XCTAssertEqual(requests, 0)
    }

    func testInterruptedDeviceRestoreCanResumeOnReopen() async throws {
        struct Offline: Transport {
            func apply(_ mutation: Mutation, scope: Scope) async throws { XCTFail("Unexpected upload") }
            func snapshot(scope: Scope) async throws -> [UUID: Version] { throw SyncFailure.unavailable }
        }
        func open() throws -> DevelopmentVault {
            try DevelopmentVault(account: scope.account, project: "abcdefghijklmnopqrst",
                                 root: directory, testKeys: keys)
        }
        do { _ = try await open().restore(using: Offline()); XCTFail() }
        catch SyncFailure.unavailable {}
        let server = SyntheticTransport()
        await server.overrideSnapshot([id: Version(revision: 2, value: nap)])
        let count = try await open().restore(using: server)
        XCTAssertEqual(count, 1)
    }

    func testDevelopmentVaultQueuesOfflineAndSharesAcrossSeparateAccounts() async throws {
        let project = "abcdefghijklmnopqrst"
        let father = UUID()
        let fatherKeys = SyntheticKeys()
        func open(_ account: UUID, _ key: SyntheticKeys) throws -> DevelopmentVault {
            try DevelopmentVault(account: account, project: project, root: directory, testKeys: key)
        }
        let mother = try open(scope.account, keys)
        let server = SyntheticTransport()
        XCTAssertEqual(try mother.enqueue(), .queued(minutes: 30))
        XCTAssertEqual(try mother.enqueue(), .queued(minutes: 30))
        do { _ = try await mother.synchronize(using: server); XCTFail() }
        catch SyncFailure.unavailable {}
        let restarted = try open(scope.account, keys)
        XCTAssertEqual(try restarted.status(), .queued(minutes: 30))
        let other = try open(father, fatherKeys)
        XCTAssertEqual(try other.status(), .empty)
        await server.connect()
        let pushed = try await restarted.synchronize(using: server)
        XCTAssertEqual(pushed, .confirmed(revision: 1))
        let pulled = try await other.synchronize(using: server)
        XCTAssertEqual(pulled, .confirmed(revision: 1))
        XCTAssertEqual(try open(father, fatherKeys).status(), .confirmed(revision: 1))
        XCTAssertEqual(try other.enqueue(), .confirmed(revision: 1))
        let ids = await server.appliedIDs
        XCTAssertEqual(ids.count, 1)
        XCTAssertEqual(try DevelopmentVault(account: scope.account, project: "bbbbbbbbbbbbbbbbbbbb",
                                            root: directory, testKeys: SyntheticKeys()).status(), .empty)
    }

    func testFirstEditWaitsForRefreshThenQueuesOnce() async throws {
        let runner = DevelopmentVaultRunner()
        let server = SyntheticTransport()
        await server.connect()
        let project = "abcdefghijklmnopqrst"
        let vault = try DevelopmentVault(account: scope.account, project: project, root: directory, testKeys: keys)
        _ = try vault.enqueue()
        let started = expectation(description: "Refresh owns the vault")
        let gate = AsyncStream<Void>.makeStream()
        let refresh = Task {
            try await runner.withExclusiveAccess { _ in
                started.fulfill()
                for await _ in gate.stream { break }
                return try await vault.synchronize(using: server)
            }
        }
        await fulfillment(of: [started], timeout: 3)
        // Hand off on the runner's actor so the edit arrives before refresh can release it.
        func edit(on owner: isolated DevelopmentVaultRunner) async throws -> DevelopmentVault.Status {
            gate.continuation.finish()
            return try await owner.withExclusiveAccess { _ in
                try vault.repeatFixture(minutes: 60, expectedRevision: 1)
            }
        }
        let queued = try await edit(on: runner)
        let confirmed = try await refresh.value
        XCTAssertEqual(confirmed, .confirmed(revision: 1))
        XCTAssertEqual(queued, .queued(minutes: 60, previous: .init(revision: 1, minutes: 30)))
        let reopened = try DevelopmentVault(account: scope.account, project: project, root: directory, testKeys: keys)
        XCTAssertEqual(try reopened.status(), queued)
        let result = try await reopened.synchronize(using: server)
        XCTAssertEqual(result, .confirmed(revision: 2, minutes: 60))
    }

    func testCancelledEditNeverRunsAfterRefresh() async throws {
        let runner = DevelopmentVaultRunner()
        let vault = try DevelopmentVault(account: scope.account, project: "abcdefghijklmnopqrst",
                                         root: directory, testKeys: keys)
        let started = expectation(description: "Refresh owns the vault")
        let editing = expectation(description: "User requests a write")
        let gate = AsyncStream<Void>.makeStream()
        let refresh = Task {
            try await runner.withExclusiveAccess { _ in
                started.fulfill()
                for await _ in gate.stream { break }
                throw SyncFailure.unavailable
            }
        }
        await fulfillment(of: [started], timeout: 3)
        func enqueue(on owner: isolated DevelopmentVaultRunner) async throws {
            editing.fulfill()
            try await owner.withExclusiveAccess { _ in _ = try vault.enqueue() }
        }
        let edit = Task { try await enqueue(on: runner) }
        await fulfillment(of: [editing], timeout: 3)
        edit.cancel()
        gate.continuation.finish()
        do { try await refresh.value; XCTFail() } catch SyncFailure.unavailable {}
        do { try await edit.value; XCTFail() } catch is CancellationError {}
        let next = try await runner.withExclusiveAccess { _ in try vault.status() }
        XCTAssertEqual(next, .empty)
    }

    func testRetryKeepsBothDurationsUntilConfirmationOrLossOfAccess() {
        let queued = DevelopmentVault.Status.queued(minutes: 60, previous: .init(revision: 15, minutes: 30))
        let retry = VaultAutoSync.Event.waiting(seconds: 2)
        XCTAssertEqual(retry.vaultStatus(preserving: queued), queued)
        let ack = VaultAutoSync.Event.confirmed(revision: 16, minutes: 60)
        XCTAssertEqual(ack.vaultStatus(preserving: queued), .confirmed(revision: 16, minutes: 60))
        for event in [VaultAutoSync.Event.revoked, .signedOut, .denied, .cleanupPending] {
            XCTAssertNil(event.vaultStatus(preserving: queued))
        }
    }

    func testWaitingEditCannotOverwriteAnUnseenServerRevision() async throws {
        let server = SyntheticTransport()
        await server.connect()
        let project = "abcdefghijklmnopqrst"
        let vault = try DevelopmentVault(account: scope.account, project: project, root: directory, testKeys: keys)
        _ = try vault.enqueue()
        _ = try await vault.synchronize(using: server)
        let other = try DevelopmentVault(account: UUID(), project: project, root: directory, testKeys: SyntheticKeys())
        _ = try await other.synchronize(using: server)
        _ = try other.repeatFixture(minutes: 45)
        _ = try await other.synchronize(using: server)
        _ = try await vault.synchronize(using: server)
        XCTAssertThrowsError(try vault.repeatFixture(minutes: 60, expectedRevision: 1)) { error in
            XCTAssertEqual(error as? SecureStorageFailure, .staleOperation)
        }
        XCTAssertEqual(try vault.status(), .confirmed(revision: 2, minutes: 45))
    }

    func testChangingTheSelectionDoesNotSilentlyReuseADifferentPendingDuration() async throws {
        let project = "abcdefghijklmnopqrst"
        let server = SyntheticTransport()
        await server.connect()
        let vault = try DevelopmentVault(account: scope.account, project: project, root: directory, testKeys: keys)
        _ = try vault.enqueue()
        _ = try await vault.synchronize(using: server)
        for _ in 0..<3 { _ = try vault.repeatFixture(minutes: 60) }
        XCTAssertThrowsError(try vault.repeatFixture(minutes: 45)) { error in
            XCTAssertEqual(error as? SyncFailure, .conflict)
        }
        let reopened = try DevelopmentVault(account: scope.account, project: project, root: directory, testKeys: keys)
        XCTAssertEqual(try reopened.status(), .queued(minutes: 60, previous: .init(revision: 1, minutes: 30)))
        let accepted = try await reopened.synchronize(using: server)
        XCTAssertEqual(accepted, .confirmed(revision: 2, minutes: 60))
        let writes = await server.requests
        XCTAssertEqual(writes, 2)
    }

    func testDevelopmentVaultRetriesOfflineOnlyAndKeepsQueuedRecord() async throws {
        let vault = try DevelopmentVault(account: scope.account, project: "abcdefghijklmnopqrst",
                                         root: directory, testKeys: keys)
        let server = SyntheticTransport()
        XCTAssertEqual(try vault.enqueue(), .queued(minutes: 30))
        var delays: [UInt64] = []
        do {
            _ = try await vault.synchronizeWithRetry(using: server) { delays.append($0) }
            XCTFail()
        } catch SyncFailure.unavailable {}
        XCTAssertEqual(delays, [2_000_000_000, 4_000_000_000, 8_000_000_000])
        XCTAssertEqual(try vault.status(), .queued(minutes: 30))
        let restored = try await vault.synchronizeWithRetry(using: server) { _ in await server.connect() }
        XCTAssertEqual(restored, .confirmed(revision: 1))
        let ids = await server.appliedIDs
        XCTAssertEqual(ids.count, 1)
    }

    func testOfflineReinviteDiscardsOnlyPreviousMembershipBeforeSync() async throws {
        let project = "abcdefghijklmnopqrst"
        let other = UUID(), first = UUID(), next = UUID()
        let originalKeys = SyntheticKeys(), otherKeys = SyntheticKeys()
        func open(_ account: UUID, _ profile: TestProfile, _ key: SyntheticKeys) throws -> DevelopmentVault {
            try DevelopmentVault(account: account, project: project, profile: profile, root: directory, testKeys: key)
        }
        let storage = try DevelopmentVault.Storage(account: scope.account, project: project, profile: .sharing,
                                                   root: directory, testKeys: keys)
        _ = try open(scope.account, .original, originalKeys).enqueue()
        _ = try open(other, .sharing, otherKeys).enqueue()
        _ = try open(scope.account, .sharing, keys).enqueue() // Legacy, no membership proof.
        try storage.reconcile(allowed: true, membership: first)
        XCTAssertEqual(try open(scope.account, .sharing, keys).status(), .empty)
        _ = try open(scope.account, .sharing, keys).enqueue()
        try storage.reconcile(allowed: true, membership: first)
        XCTAssertEqual(try open(scope.account, .sharing, keys).status(), .queued(minutes: 30))

        // Both checks returned allowed. Removal and reacceptance happened offline.
        try storage.reconcile(allowed: true, membership: next)
        let fresh = try open(scope.account, .sharing, keys)
        XCTAssertEqual(try fresh.status(), .empty)
        let server = SyntheticTransport()
        await server.connect()
        _ = try await fresh.synchronize(using: server)
        let sent = await server.appliedIDs
        XCTAssertTrue(sent.isEmpty)
        XCTAssertEqual(try open(scope.account, .original, originalKeys).status(), .queued(minutes: 30))
        XCTAssertEqual(try open(other, .sharing, otherKeys).status(), .queued(minutes: 30))
    }

    func testRevocationPurgesOnlyMissingProfileAndRegrantStartsEmpty() async throws {
        let project = "abcdefghijklmnopqrst"
        let other = UUID()
        let originalKeys = SyntheticKeys()
        let otherKeys = SyntheticKeys()
        func open(_ account: UUID, _ profile: TestProfile, _ key: SyntheticKeys) throws -> DevelopmentVault {
            try DevelopmentVault(account: account, project: project, profile: profile, root: directory, testKeys: key)
        }
        _ = try open(scope.account, .original, originalKeys).enqueue()
        _ = try open(other, .sharing, otherKeys).enqueue()
        let second = try open(scope.account, .sharing, keys)
        let server = SyntheticTransport()
        await server.connect()
        _ = try second.enqueue()
        _ = try await second.synchronize(using: server)
        _ = try second.repeatFixture(minutes: 60)
        let storage = try DevelopmentVault.Storage(account: scope.account, project: project, profile: .sharing,
                                                    root: directory, testKeys: keys)
        XCTAssertNotNil(try storage.files.read())
        XCTAssertNotNil(try keys.read())
        try storage.reconcile(allowed: false)
        try storage.reconcile(allowed: false)
        XCTAssertNil(try storage.files.read())
        XCTAssertNil(try keys.read())
        XCTAssertThrowsError(try open(scope.account, .sharing, keys)) {
            XCTAssertEqual($0 as? SyncFailure, .forbidden)
        }
        XCTAssertEqual(try open(scope.account, .original, originalKeys).status(), .queued(minutes: 30))
        XCTAssertEqual(try open(other, .sharing, otherKeys).status(), .queued(minutes: 30))
        try storage.reconcile(allowed: true)
        let restored = try open(scope.account, .sharing, keys)
        XCTAssertEqual(try restored.status(), .empty)
        let result = try await restored.synchronize(using: server)
        XCTAssertEqual(result, .confirmed(revision: 1, minutes: 30))
    }

    func testInterruptedRevocationBlocksReopenUntilCleanupCompletes() throws {
        let project = "abcdefghijklmnopqrst"
        let storage = try DevelopmentVault.Storage(account: scope.account, project: project, profile: .original,
                                                    root: directory, testKeys: keys)
        func open() throws -> DevelopmentVault {
            try DevelopmentVault(account: scope.account, project: project, root: directory, testKeys: keys)
        }
        _ = try open().enqueue()
        try storage.reconcile(allowed: true)
        XCTAssertEqual(try open().status(), .queued(minutes: 30))
        keys.failDelete = true
        XCTAssertThrowsError(try storage.reconcile(allowed: false))
        XCTAssertThrowsError(try open())
        XCTAssertThrowsError(try storage.reconcile(allowed: true))
        keys.failDelete = false
        try storage.reconcile(allowed: true)
        XCTAssertNil(try keys.read())
        XCTAssertEqual(try open().status(), .empty)
    }

    func testDevelopmentVaultDenialDoesNotRetryOrDiscard() async throws {
        struct Denied: Transport {
            func apply(_ mutation: Mutation, scope: Scope) async throws { throw SyncFailure.forbidden }
            func snapshot(scope: Scope) async throws -> [UUID: Version] { throw SyncFailure.forbidden }
        }
        let vault = try DevelopmentVault(account: scope.account, project: "abcdefghijklmnopqrst",
                                         root: directory, testKeys: keys)
        XCTAssertEqual(try vault.enqueue(), .queued(minutes: 30))
        do {
            _ = try await vault.synchronizeWithRetry(using: Denied()) { _ in XCTFail() }
            XCTFail()
        } catch SyncFailure.forbidden {}
        XCTAssertEqual(try vault.status(), .queued(minutes: 30))
    }

    private func conflictingDevices() async throws -> (DevelopmentVault, DevelopmentVault, SyntheticTransport, DevelopmentVault.Review) {
        let server = SyntheticTransport()
        await server.connect()
        let project = "abcdefghijklmnopqrst"
        let mother = try DevelopmentVault(account: UUID(), project: project, root: directory, testKeys: SyntheticKeys())
        let father = try DevelopmentVault(account: scope.account, project: project, root: directory, testKeys: keys)
        _ = try mother.enqueue()
        _ = try await mother.synchronize(using: server)
        _ = try await father.synchronize(using: server)
        XCTAssertEqual(try mother.repeatFixture(minutes: 45), .queued(minutes: 45, previous: .init(revision: 1, minutes: 30)))
        XCTAssertEqual(try father.repeatFixture(minutes: 60), .queued(minutes: 60, previous: .init(revision: 1, minutes: 30)))
        let first = try await mother.synchronize(using: server)
        XCTAssertEqual(first, .confirmed(revision: 2, minutes: 45))
        let second = try await father.synchronize(using: server)
        let review = DevelopmentVault.Review(scope: Scope(account: scope.account, profile: TestProfile.original.id), revision: 2, local: 60, server: 45)
        XCTAssertEqual(second, .review(review))
        let reopened = try DevelopmentVault(account: scope.account, project: project, root: directory, testKeys: keys)
        XCTAssertEqual(try reopened.status(), .review(review))
        return (mother, reopened, server, review)
    }

    func testChoosingServerAfterRestartDoesNotWriteAnotherRevision() async throws {
        let (_, father, server, review) = try await conflictingDevices()
        let result = try await father.resolve(review, keeping: .server, using: server)
        XCTAssertEqual(result, .confirmed(revision: 2, minutes: 45))
        let count = await server.appliedIDs.count
        XCTAssertEqual(count, 2)
        XCTAssertThrowsError(try father.repeatFixture(minutes: 99))
    }

    func testChoosingLocalRebasesAndOtherDeviceDownloadsDuration() async throws {
        let (mother, father, server, review) = try await conflictingDevices()
        let result = try await father.resolve(review, keeping: .local, using: server)
        XCTAssertEqual(result, .queued(minutes: 60, previous: .init(revision: 2, minutes: 45)))
        let sent = try await father.synchronize(using: server)
        let received = try await mother.synchronize(using: server)
        XCTAssertEqual(sent, .confirmed(revision: 3, minutes: 60))
        XCTAssertEqual(received, sent)
    }

    func testNewRevisionWhileChoosingRequiresAnotherDecision() async throws {
        let (mother, father, server, review) = try await conflictingDevices()
        _ = try mother.repeatFixture(minutes: 30)
        _ = try await mother.synchronize(using: server)
        let result = try await father.resolve(review, keeping: .local, using: server)
        XCTAssertEqual(result, .review(.init(scope: Scope(account: scope.account, profile: TestProfile.original.id), revision: 3, local: 60, server: 30)))
        do {
            _ = try await father.resolve(review, keeping: .server, using: server)
            XCTFail("Stale choice discarded local edit")
        } catch SecureStorageFailure.staleOperation {}
        XCTAssertEqual(try father.status(), result)
    }

    func testDeletedFixtureCannotBeRestoredByChoosingLocal() async throws {
        let (_, father, server, review) = try await conflictingDevices()
        let ids = await server.appliedIDs
        let record = try XCTUnwrap(ids.first)
        await server.overrideSnapshot([record: Version(revision: 3, value: nil)])
        let result = try await father.resolve(review, keeping: .local, using: server)
        XCTAssertEqual(result, .conflict)
        XCTAssertEqual(try father.repeatFixture(minutes: 45), .conflict)
        let count = await server.appliedIDs.count
        XCTAssertEqual(count, 2)
    }

    func testTwoProfilesOnOneAccountHaveIndependentEncryptedQueues() async throws {
        let project = "abcdefghijklmnopqrst"
        let sharedKeys = SyntheticKeys()
        let original = try DevelopmentVault(account: scope.account, project: project, root: directory, testKeys: keys)
        let second = try DevelopmentVault(account: scope.account, project: project, profile: .sharing,
                                          root: directory, testKeys: sharedKeys)
        XCTAssertEqual(try original.enqueue(), .queued(minutes: 30))
        XCTAssertEqual(try second.status(), .empty)
        let server = SyntheticTransport()
        await server.connect()
        _ = try second.enqueue()
        _ = try await second.synchronize(using: server)
        _ = try second.repeatFixture(minutes: 45)
        let reopened = try DevelopmentVault(account: scope.account, project: project, profile: .sharing,
                                            root: directory, testKeys: sharedKeys)
        XCTAssertEqual(try reopened.status(), .queued(minutes: 45, previous: .init(revision: 1, minutes: 30)))
        XCTAssertEqual(try original.status(), .queued(minutes: 30))
    }

    func testDevelopmentVaultSameFixtureConflictDoesNotOverwriteServer() async throws {
        let server = SyntheticTransport()
        await server.connect()
        for _ in 0..<2 {
            let vault = try DevelopmentVault(account: UUID(), project: "abcdefghijklmnopqrst",
                                             root: directory, testKeys: SyntheticKeys())
            XCTAssertEqual(try vault.enqueue(), .queued(minutes: 30))
            let status = try await vault.synchronize(using: server)
            XCTAssertEqual(status, .confirmed(revision: 1))
        }
        let ids = await server.appliedIDs
        XCTAssertEqual(ids.count, 1)
    }
}
#endif

#if DEBUG
extension VaultSyncCheckpointTests {
    @MainActor
    func testIdleParentReceivesTwoRevisionsWithoutUploading() async throws {
        let server = SyntheticTransport()
        await server.connect()
        let project = "abcdefghijklmnopqrst"
        let mother = try DevelopmentVault(account: UUID(), project: project, root: directory, testKeys: SyntheticKeys())
        let father = try DevelopmentVault(account: scope.account, project: project, root: directory, testKeys: keys)
        let done = expectation(description: "Second revision received")
        var events: [VaultAutoSync.Event] = []
        var ticks = 0
        let auto = VaultAutoSync(attempt: { try await father.synchronize(using: server) },
            report: { event in
                events.append(event)
                if event == .confirmed(revision: 2) { done.fulfill() }
            }, pollSeconds: 15, sleep: { delay in
                XCTAssertEqual(delay, 15_000_000_000)
                ticks += 1
                if ticks > 2 { throw CancellationError() }
                let queued = try ticks == 1 ? mother.enqueue() : mother.repeatFixture()
                XCTAssertEqual(queued, .queued(minutes: 30, previous: ticks == 1 ? nil : .init(revision: 1, minutes: 30)))
                _ = try await mother.synchronize(using: server)
            })
        auto.setActive(true)
        await fulfillment(of: [done], timeout: 3)
        auto.setActive(false)
        XCTAssertEqual(events, [.empty, .confirmed(revision: 1), .confirmed(revision: 2)])
        let writes = await server.requests
        XCTAssertEqual(writes, 2)
        let reopened = try DevelopmentVault(account: scope.account, project: project, root: directory, testKeys: keys)
        XCTAssertEqual(try reopened.status(), .confirmed(revision: 2))
    }

    @MainActor
    func testConflictPollingRetriesInterruptedCleanupAndStopsAfterRevocation() async {
        let done = expectation(description: "Revoked after retry")
        var attempts = 0
        var events: [VaultAutoSync.Event] = []
        var delays: [UInt64] = []
        let auto = VaultAutoSync(attempt: {
            attempts += 1
            if attempts == 1 { return .conflict }
            if attempts == 2 { throw DevelopmentVaultRunner.CleanupFailure.pending }
            throw DevelopmentVaultRunner.CleanupFailure.revoked
        }, report: { event in
            events.append(event)
            if event == .revoked { done.fulfill() }
        }, pollSeconds: 15, sleep: { delay in
            delays.append(delay)
            if delays.count > 2 { throw CancellationError() }
        })
        auto.setActive(true)
        await fulfillment(of: [done], timeout: 2)
        auto.cancel()
        XCTAssertEqual(events, [.conflict, .cleanupPending, .revoked])
        XCTAssertEqual(delays, [15_000_000_000, 2_000_000_000])
    }

    @MainActor
    func testFamilyPollingYieldsToLocalRequestAndStopsOnDenial() async {
        let waiting = expectation(description: "Idle until next snapshot")
        let denied = expectation(description: "Revoked membership")
        var calls = 0
        let auto = VaultAutoSync(attempt: {
            calls += 1
            if calls == 1 { return .empty }
            throw SyncFailure.forbidden
        }, report: { if $0 == .denied { denied.fulfill() } }, pollSeconds: 15, sleep: { delay in
            waiting.fulfill()
            try await Task.sleep(nanoseconds: delay)
        })
        auto.setActive(true)
        await fulfillment(of: [waiting], timeout: 2)
        auto.request()
        await fulfillment(of: [denied], timeout: 2)
        auto.pathChanged(connected: true)
        await Task.yield()
        XCTAssertEqual(calls, 2)
        auto.cancel()
    }

    @MainActor
    func testFamilyPollingStopsInBackgroundAndOnLogout() async {
        let background = expectation(description: "Background cancelled poll")
        let logout = expectation(description: "Logout cancelled poll")
        let first = expectation(description: "Active")
        let second = expectation(description: "Resumed")
        var calls = 0
        let auto = VaultAutoSync(attempt: { calls += 1; return .empty },
            report: { _ in }, pollSeconds: 15, sleep: { delay in
                let initial = calls == 1
                (initial ? first : second).fulfill()
                do { try await Task.sleep(nanoseconds: delay) }
                catch { (initial ? background : logout).fulfill(); throw error }
            })
        auto.setActive(true)
        await fulfillment(of: [first], timeout: 2)
        auto.setActive(false)
        await fulfillment(of: [background], timeout: 2)
        auto.setActive(true)
        await fulfillment(of: [second], timeout: 2)
        auto.cancel()
        await fulfillment(of: [logout], timeout: 2)
        XCTAssertEqual(calls, 2)
    }

    @MainActor
    func testAutoSyncReopensQueueOnReconnectWithoutManualSync() async throws {
        let project = "abcdefghijklmnopqrst"
        let server = SyntheticTransport()
        let vault = try DevelopmentVault(account: scope.account, project: project, root: directory, testKeys: keys)
        XCTAssertEqual(try vault.enqueue(), .queued(minutes: 30))
        let reopened = try DevelopmentVault(account: scope.account, project: project, root: directory, testKeys: keys)
        let done = expectation(description: "Automatic upload")
        var attempts = 0
        let auto = VaultAutoSync(attempt: {
            attempts += 1
            return try await reopened.synchronize(using: server)
        }, report: {
            XCTAssertEqual($0, .confirmed(revision: 1))
            done.fulfill()
        })
        auto.setActive(false)
        auto.request()
        await Task.yield()
        XCTAssertEqual(attempts, 0)
        await server.connect()
        auto.setActive(true)
        auto.setActive(true)
        await fulfillment(of: [done], timeout: 3)
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(try reopened.status(), .confirmed(revision: 1))
        let clean = try await reopened.synchronize(using: server)
        XCTAssertEqual(clean, .confirmed(revision: 1))
        XCTAssertEqual(try reopened.repeatFixture(), .queued(minutes: 30, previous: .init(revision: 1, minutes: 30)))
        XCTAssertEqual(try reopened.repeatFixture(), .queued(minutes: 30, previous: .init(revision: 1, minutes: 30)))
        let result = try await reopened.synchronize(using: server)
        XCTAssertEqual(result, .confirmed(revision: 2))
        let applied = await server.appliedIDs
        XCTAssertEqual(applied.count, 2)
        XCTAssertEqual(Set(applied).count, 1)
    }

    @MainActor
    func testAutoSyncContinuesAfterThreeFailuresAndCapsDelay() async {
        var delays: [UInt64] = []
        var attempts = 0
        let done = expectation(description: "Network recovered")
        let auto = VaultAutoSync(attempt: {
            attempts += 1
            if attempts <= 7 { throw SyncFailure.unavailable }
            return .confirmed(revision: 1)
        }, report: { if $0 == .confirmed(revision: 1) { done.fulfill() } },
        sleep: { delays.append($0 / 1_000_000_000) })
        auto.setActive(true)
        await fulfillment(of: [done], timeout: 3)
        XCTAssertEqual(delays, [2, 4, 8, 16, 32, 60, 60])
    }

    @MainActor
    func testAutoSyncCancellationSuppressesLateReplyAndForegroundResumes() async {
        let started = expectation(description: "First attempt")
        let done = expectation(description: "New foreground attempt")
        var held: CheckedContinuation<Void, Never>?
        var events: [VaultAutoSync.Event] = []
        var count = 0
        let auto = VaultAutoSync(attempt: {
            count += 1
            if count == 1 {
                await withCheckedContinuation { held = $0; started.fulfill() }
                return .confirmed(revision: 1)
            }
            throw SyncFailure.forbidden
        }, report: {
            events.append($0)
            if $0 == .denied { done.fulfill() }
        }, sleep: { _ in XCTFail("Permission errors must not be retried") })
        auto.setActive(true)
        await fulfillment(of: [started], timeout: 3)
        auto.setActive(false)
        held?.resume()
        auto.setActive(true)
        await fulfillment(of: [done], timeout: 3)
        XCTAssertEqual(events, [.denied])
        XCTAssertEqual(count, 2)
    }

    @MainActor
    func testAutoSyncCoalescesEventsDuringQueueInspection() async {
        var count = 0
        let done = expectation(description: "Enqueue during initial inspection")
        var auto: VaultAutoSync!
        auto = VaultAutoSync(attempt: {
            count += 1
            if count == 1 {
                auto.request()
                auto.request()
                return nil
            }
            return .confirmed(revision: 1)
        }, report: { _ in done.fulfill() })
        auto.setActive(true)
        await fulfillment(of: [done], timeout: 3)
        XCTAssertEqual(count, 2)
        auto = nil
    }

    @MainActor
    func testAutoSyncReportsRepeatedFixtureRevisionAfterLocalInspection() async throws {
        let project = "abcdefghijklmnopqrst"
        let server = SyntheticTransport()
        await server.connect()
        let vault = try DevelopmentVault(account: scope.account, project: project, root: directory, testKeys: keys)
        XCTAssertEqual(try vault.enqueue(), .queued(minutes: 30))
        let initial = try await vault.synchronize(using: server)
        XCTAssertEqual(initial, .confirmed(revision: 1))
        XCTAssertEqual(try vault.repeatFixture(), .queued(minutes: 30, previous: .init(revision: 1, minutes: 30)))
        let done = expectation(description: "Repeated fixture confirmed")
        var events: [VaultAutoSync.Event] = []
        let auto = VaultAutoSync(attempt: { try await vault.synchronize(using: server) },
                                 report: { events.append($0); done.fulfill() })
        auto.setActive(true)
        await fulfillment(of: [done], timeout: 3)
        let reopened = try DevelopmentVault(account: scope.account, project: project, root: directory, testKeys: keys)
        XCTAssertEqual(try reopened.status(), .confirmed(revision: 2))
        XCTAssertEqual(events, [.confirmed(revision: 2)])
    }

    @MainActor
    func testAutoSyncRecoversWhenMonitorNeverReportsReconnect() async throws {
        let server = SyntheticTransport()
        let vault = try DevelopmentVault(account: scope.account, project: "abcdefghijklmnopqrst",
                                         root: directory, testKeys: keys)
        await server.connect()
        XCTAssertEqual(try vault.enqueue(), .queued(minutes: 30))
        let initial = try await vault.synchronize(using: server)
        XCTAssertEqual(initial, .confirmed(revision: 1))
        let offline = SyntheticTransport()
        var attempts = 0
        let done = expectation(description: "Queued revision sent without a path callback")
        let auto = VaultAutoSync(attempt: {
            attempts += 1
            return try await vault.synchronize(using: attempts == 1 ? offline : server)
        }, report: { if $0 == .confirmed(revision: 2) { done.fulfill() } },
        sleep: { _ in await Task.yield() })
        auto.setActive(true)
        auto.pathChanged(connected: false)
        XCTAssertEqual(try vault.repeatFixture(), .queued(minutes: 30, previous: .init(revision: 1, minutes: 30)))
        auto.request()
        await fulfillment(of: [done], timeout: 2)
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(try vault.status(), .confirmed(revision: 2))
    }

    @MainActor
    func testAutoSyncReconnectInterruptsBackoffButNotAnActiveUpload() async {
        let sleeping = expectation(description: "Waiting for retry")
        let sent = expectation(description: "Retry triggered immediately")
        var attempts = 0
        var events: [VaultAutoSync.Event] = []
        let auto = VaultAutoSync(attempt: {
            attempts += 1
            if attempts == 1 { throw SyncFailure.unavailable }
            return .confirmed(revision: 2)
        }, report: { event in
            events.append(event)
            if event == .confirmed(revision: 2) { sent.fulfill() }
        }, sleep: { _ in
            sleeping.fulfill()
            try await Task.sleep(nanoseconds: 60_000_000_000)
        })
        auto.setActive(true)
        await fulfillment(of: [sleeping], timeout: 2)
        auto.pathChanged(connected: false)
        auto.pathChanged(connected: true)
        auto.pathChanged(connected: true)
        await fulfillment(of: [sent], timeout: 2)
        auto.setActive(false)
        XCTAssertEqual(events, [.waiting(seconds: 2), .confirmed(revision: 2)])
        XCTAssertEqual(attempts, 2)
    }
}
#endif
