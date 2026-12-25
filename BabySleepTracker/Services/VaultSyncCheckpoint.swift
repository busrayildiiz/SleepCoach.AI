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

#if DEBUG
/// A separate vault for the synthetic test profile. Never opens shared or legacy storage.
struct DevelopmentVault {
    enum Status: Equatable { case empty, queued, confirmed(revision: Int), conflict }

    private static let profile = UUID(uuidString: "aaaaaaaa-1111-4111-8111-111111111111")!
    private static let record = UUID(uuidString: "81c4abfa-65a7-4337-b151-2fb07a373a7d")!
    private static let start = Date(timeIntervalSinceReferenceDate: 810086400)
    private static let nap = OfflineSync.Observation(kind: .nap, time: start, duration: 30,
        endDate: start.addingTimeInterval(1800), createdAt: start, isOngoing: false)

    private let scope: Scope
    private let store: SecureDataStore

    init(account: UUID, project: String, root: URL? = FileManager.default.urls(
        for: .applicationSupportDirectory, in: .userDomainMask).first,
         testKeys: (any PrivateVaultKeys)? = nil) throws {
        guard let root, project.range(of: #"^[a-z0-9]{20}\z"#, options: .regularExpression) != nil else {
            throw SecureStorageFailure.unavailable
        }
        let scope = Scope(account: account, profile: Self.profile)
        self.scope = scope
        let name = "SupabaseTest-v1.\(project).\(account.uuidString).\(Self.profile.uuidString)"
        let service = (Bundle.main.bundleIdentifier ?? "SleepCoachAI") + "." + name
        let files = ProtectedVaultFile(directory: root.appendingPathComponent(name, isDirectory: true))
        store = SecureDataStore(files: files, keys: testKeys ?? KeychainVaultKey(service: service),
                                observationQueue: .init(scope: scope), notifications: NotificationCenter())
        guard store.isAvailable else { throw SecureStorageFailure.unavailable }
    }

    func status() throws -> Status {
        let replica = try store.offlineReplica(for: scope)
        if !replica.conflicts.isEmpty { return .conflict }
        if replica.pendingCount > 0 { return .queued }
        guard let version = replica.serverVersions[Self.record] else { return .empty }
        return version.value == Self.nap ? .confirmed(revision: version.revision) : .conflict
    }

    func enqueue() throws -> Status {
        let current = try status()
        guard current == .empty else { return current }
        let nap = SleepRecord(id: Self.record, date: Self.start, duration: 30, createdAt: Self.start,
                              endDate: Self.start.addingTimeInterval(1800))
        // Stage through the vault queue without publishing dashboard recording notifications.
        guard store.object(forKey: "sleepRecords") == nil else { throw SecureStorageFailure.corruptData }
        try store.write(["sleepRecords": try JSONEncoder().encode([nap])])
        guard try status() == .queued else { throw SecureStorageFailure.writeFailed }
        return .queued
    }

    /// Explicitly repeat the test after the original fixture was already confirmed.
    /// Keep the record ID and content, and use optimistic concurrency for the new operation.
    func repeatFixture() throws -> Status {
        let current = try status()
        guard case .confirmed = current else { return current }
        var replica = try store.offlineReplica(for: scope)
        try replica.write(Self.nap, id: Self.record)
        return .queued
    }

    func synchronize(using transport: any Transport) async throws -> Status {
        var replica = try store.offlineReplica(for: scope)
        try await replica.sync(using: FixtureTransport(base: transport))
        // Both devices may independently enqueue the exact same immutable fixture.
        if replica.conflicts.contains(Self.record),
           replica.serverVersions[Self.record]?.value == Self.nap,
           replica.records[Self.record] == Self.nap {
            try replica.resolve(Self.record, keeping: .server)
        }
        return try status()
    }

    private struct FixtureTransport: Transport {
        let base: any Transport

        func apply(_ mutation: Mutation, scope: Scope) async throws {
            guard scope.profile == profile, mutation.recordID == record,
                  mutation.value == nap else { throw SyncFailure.invalidChange }
            try await base.apply(mutation, scope: scope)
        }

        func snapshot(scope: Scope) async throws -> [UUID: Version] {
            guard scope.profile == profile else { throw SyncFailure.wrongScope }
            return try await base.snapshot(scope: scope).filter { $0.key == record }
        }
    }
}

/// Serialize access across settings windows, including retries after a transient failure.
actor DevelopmentVaultRunner {
    static let shared = DevelopmentVaultRunner()
    enum Action: Equatable { case inspect, enqueue, repeatFixture, synchronize }
    private var busy = false

    func refresh(session: SupabaseSession, project: String) async throws -> DevelopmentVault.Status? {
        guard !busy else { throw SecureStorageFailure.staleOperation }
        busy = true
        defer { busy = false }
        guard let account = try await session.savedAccount() else { return nil }
        try Task.checkCancellation()
        let vault = try DevelopmentVault(account: account, project: project)
        return try await vault.synchronize(using: session)
    }

    func run(_ action: Action, session: SupabaseSession, project: String) async throws -> DevelopmentVault.Status {
        guard !busy else { throw SecureStorageFailure.staleOperation }
        busy = true
        defer { busy = false }
        guard let account = try await session.savedAccount() else { throw SessionFailure.signedOut }
        try Task.checkCancellation()
        let vault = try DevelopmentVault(account: account, project: project)
        switch action {
        case .inspect: return try vault.status()
        case .enqueue: return try vault.enqueue()
        case .repeatFixture: return try vault.repeatFixture()
        case .synchronize: return try await vault.synchronizeWithRetry(using: session)
        }
    }
}

extension DevelopmentVault {
    func synchronizeWithRetry(using transport: any Transport,
                              delay: (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) })
        async throws -> Status {
        for seconds: UInt64 in [2, 4, 8] {
            do { return try await synchronize(using: transport) }
            catch SyncFailure.unavailable {
                try Task.checkCancellation()
                try await delay(seconds * 1_000_000_000)
            }
        }
        return try await synchronize(using: transport)
    }
}

/// A satisfied path does not guarantee that Supabase is reachable. Retry transient
/// failures while active, even if the system never reports another path change.
@MainActor
final class VaultAutoSync {
    enum Event: Equatable { case empty, waiting(seconds: UInt64), confirmed(revision: Int), conflict, denied, failed, signedOut }
    typealias Attempt = @MainActor () async throws -> DevelopmentVault.Status?
    private let attempt: Attempt
    private let report: @MainActor (Event) -> Void
    private let sleep: (UInt64) async throws -> Void
    private let pollSeconds: UInt64?
    private var polling = false
    private var active = false
    private var backingOff = false
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var requested = false

    init(attempt: @escaping Attempt, report: @escaping @MainActor (Event) -> Void,
         pollSeconds: UInt64? = nil, sleep: @escaping (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) }) {
        self.attempt = attempt
        self.report = report
        self.sleep = sleep
        self.pollSeconds = pollSeconds
    }

    func setActive(_ value: Bool) {
        guard active != value else { return }
        active = value
        if active { request() } else { cancel() }
    }

    // A missing or stale NWPath must never prevent an actual request. A positive
    // hint just shortens a retry delay, without cancelling an in-flight upload.
    func pathChanged(connected: Bool) {
        guard active, connected, backingOff || polling else { return }
        cancel()
        request()
    }

    func cancel() {
        generation = UUID()
        polling = false
        backingOff = false
        task?.cancel()
        task = nil
        requested = false
    }

    func request() {
        guard active else { return }
        if polling { cancel() }
        requested = true
        guard task == nil else { return }
        let epoch = generation
        task = Task { [weak self] in await self?.drain(epoch) }
    }

    private func drain(_ epoch: UUID) async {
        defer { if generation == epoch { task = nil; backingOff = false; polling = false } }
        var seconds: UInt64 = 2
        while requested && generation == epoch && !Task.isCancelled {
            requested = false
            do {
                let status = try await attempt()
                guard generation == epoch else { return }
                switch status {
                case .confirmed(let revision): report(.confirmed(revision: revision))
                case .conflict: report(.conflict); return
                case .empty: report(.empty)
                case nil, .queued: continue
                }
                seconds = 2
                guard let pollSeconds, !requested, generation == epoch else { continue }
                polling = true
                do { try await sleep(pollSeconds * 1_000_000_000) } catch { return }
                guard generation == epoch else { return }
                polling = false
                requested = true
            } catch {
                guard generation == epoch, !Task.isCancelled else { return }
                switch error {
                case SyncFailure.unavailable, SecureStorageFailure.staleOperation:
                    backingOff = true
                    if error as? SyncFailure == .unavailable { report(.waiting(seconds: seconds)) }
                    do { try await sleep(seconds * 1_000_000_000) } catch { return }
                    guard generation == epoch else { return }
                    backingOff = false
                    seconds = min(60, seconds * 2)
                    requested = true
                case SyncFailure.forbidden: report(.denied); return
                case SessionFailure.signedOut: report(.signedOut); return
                default: report(.failed); return
                }
            }
        }
    }
}
#endif
