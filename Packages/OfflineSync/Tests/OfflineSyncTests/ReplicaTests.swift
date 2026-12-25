import Foundation
import XCTest
@testable import OfflineSync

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
