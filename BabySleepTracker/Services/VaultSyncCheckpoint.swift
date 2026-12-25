import Foundation
import OfflineSync

/// Bound to one unlocked vault generation. Never fall back to a fresh queue
/// when the ciphertext, checkpoint type or session is invalid.
struct VaultSyncCheckpoint: Checkpoint {
    private let store: SecureDataStore
    private let generation: UUID
    let key: String

    init(store: SecureDataStore, scope: Scope) {
        self.store = store
        generation = store.generation
        key = Self.key(for: scope)
    }

    static func key(for scope: Scope) -> String {
        "offlineSync_v1.\(scope.account.uuidString).\(scope.profile.uuidString)"
    }

    func read() throws -> Data? {
        guard store.object(forKey: ObservationCompletionPending.key) == nil,
              store.object(forKey: StandaloneWakePending.key) == nil else {
            throw SyncFailure.unavailable
        }
        let raw = store.object(forKey: key)
        guard store.isAvailable else { throw SecureStorageFailure.unavailable }
        guard store.generation == generation else { throw SecureStorageFailure.staleOperation }
        guard let raw else { return nil }
        guard let bytes = raw as? Data else { throw SecureStorageFailure.corruptData }
        return bytes
    }

    func replace(with data: Data, expecting previous: Data?) throws {
        try store.write([key: data], ifGeneration: generation, matching: (key, previous))
    }
}

extension SecureDataStore {
    func offlineReplica(for scope: Scope) throws -> Replica {
        try Replica(scope: scope, storage: VaultSyncCheckpoint(store: self, scope: scope))
    }
}

/// Opt in only on an isolated, scope-specific store. Never opens a transport.
struct VaultObservationQueue {
    let scope: Scope
    private typealias Event = OfflineSync.Observation

    // Stage in memory under the vault lock. A nested store.write would publish
    // the checkpoint before the observation and could lose one of the writes.
    private final class Staging: Checkpoint {
        var bytes: Data?
        func read() throws -> Data? { bytes }
        func replace(with data: Data, expecting previous: Data?) throws {
            guard bytes == previous else { throw SecureStorageFailure.staleOperation }
            bytes = data
        }
    }

    func stage(previous: [String: Any], proposed: inout [String: Any]) throws {
        let key = VaultSyncCheckpoint.key(for: scope)
        let binding = "observationQueueScope_v1"
        if let existing = previous[binding] {
            guard existing as? String == key else { throw SecureStorageFailure.staleOperation }
        }
        let old = try events(previous)
        let new = try events(proposed)
        let staging = Staging()
        if let raw = previous[key] {
            guard let bytes = raw as? Data else { throw SecureStorageFailure.corruptData }
            staging.bytes = bytes
        }
        var replica = try Replica(scope: scope, storage: staging)
        let queued = replica.records
        var changes: [(UUID, Event?)] = []
        // Parents must exist before their breaks. Delete in reverse order.
        for isBreak in [false, true] {
            for (id, value) in new where (value.kind == .awakeBreak) == isBreak && old[id] != value {
                if let parent = value.parentNapID, queued[parent] == nil, old[parent] == new[parent] {
                    throw SecureStorageFailure.invalidValue
                }
                if queued[id] != value { changes.append((id, value)) }
            }
        }
        for isBreak in [true, false] {
            for (id, value) in old where (value.kind == .awakeBreak) == isBreak &&
                new[id] == nil && queued[id] != nil {
                changes.append((id, nil))
            }
        }
        guard !changes.isEmpty else { return }
        try replica.enqueue(changes)
        proposed[key] = staging.bytes
        proposed[binding] = key
    }

    private func events(_ values: [String: Any]) throws -> [UUID: Event] {
        func decode<T: Decodable>(_ key: String) throws -> [T] {
            guard let raw = values[key] else { return [] }
            guard let data = raw as? Data else { throw SecureStorageFailure.corruptData }
            return try JSONDecoder().decode([T].self, from: data)
        }
        let sleeps: [SleepRecord] = try decode("sleepRecords")
        let wakes: [DailyWakeRecord] = try decode("dailyWakeRecords_v1")
        var result: [UUID: Event] = [:]
        for sleep in sleeps {
            guard result[sleep.id] == nil else { throw SecureStorageFailure.corruptData }
            let kind: Event.Kind
            switch sleep.kind {
            case .dayNap: kind = .nap
            case .nightSleep: kind = .nightSleep
            case .break: kind = .awakeBreak
            }
            result[sleep.id] = Event(kind: kind, time: sleep.date, duration: sleep.duration,
                                     endDate: sleep.endDate, createdAt: sleep.createdAt,
                                     isOngoing: sleep.isOngoing, parentNapID: sleep.parentNapID)
        }
        for sleep in sleeps where sleep.kind == .break {
            guard let parent = sleep.parentNapID, let target = result[parent],
                  target.kind != .awakeBreak else { throw SecureStorageFailure.invalidValue }
        }
        for wake in wakes {
            guard result[wake.id] == nil else { throw SecureStorageFailure.corruptData }
            result[wake.id] = Event(kind: .morningWake, time: wake.wakeTime, day: wake.day)
        }
        return result
    }
}
