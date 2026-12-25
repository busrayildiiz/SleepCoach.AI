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
    func delete() throws { key = nil }
}

private actor SyntheticTransport: Transport {
    private let beforeReply: () -> Void
    init(beforeReply: @escaping () -> Void = {}) { self.beforeReply = beforeReply }
    var online = false
    var requests = 0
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
