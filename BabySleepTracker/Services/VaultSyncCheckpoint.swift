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
    struct Review: Equatable, Sendable {
        let scope: Scope
        let revision: Int
        let local: Int
        let server: Int
    }

    struct Confirmation: Equatable, Sendable {
        let revision: Int
        let minutes: Int
    }

    enum Status: Equatable, Sendable {
        case empty, queued(minutes: Int, previous: Confirmation? = nil), confirmed(revision: Int, minutes: Int = 30)
        case review(Review), conflict
    }

    private static let record = UUID(uuidString: "81c4abfa-65a7-4337-b151-2fb07a373a7d")!
    private static let start = Date(timeIntervalSinceReferenceDate: 810086400)
    static let durations = [30, 45, 60]

    private static func fixture(_ minutes: Int) -> OfflineSync.Observation {
        .init(kind: .nap, time: start, duration: minutes,
              endDate: start.addingTimeInterval(Double(minutes * 60)), createdAt: start, isOngoing: false)
    }

    private static func minutes(_ value: OfflineSync.Observation?) -> Int? {
        durations.first { fixture($0) == value }
    }

    private let scope: Scope
    private let store: SecureDataStore

    // Resolve the same isolated resources even if the encrypted queue cannot be opened.
    struct Storage {
        let files: ProtectedVaultFile
        let keys: any PrivateVaultKeys
        private let marker: ProtectedVaultFile
        private let binding: ProtectedVaultFile

        init(account: UUID, project: String, profile: TestProfile, root: URL? = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first,
             testKeys: (any PrivateVaultKeys)? = nil) throws {
            guard let root, project.range(of: #"^[a-z0-9]{20}\z"#, options: .regularExpression) != nil else {
                throw SecureStorageFailure.unavailable
            }
            let name = "SupabaseTest-v1.\(project).\(account.uuidString).\(profile.id.uuidString)"
            let service = (Bundle.main.bundleIdentifier ?? "SleepCoachAI") + "." + name
            let directory = root.appendingPathComponent(name, isDirectory: true)
            files = ProtectedVaultFile(directory: directory)
            keys = testKeys ?? KeychainVaultKey(service: service)
            binding = ProtectedVaultFile(directory: directory.appendingPathComponent("membership", isDirectory: true))
            marker = ProtectedVaultFile(directory: directory.appendingPathComponent("revoked", isDirectory: true))
        }

        var blocked: Bool { get throws { try marker.read() != nil } }

        var membership: UUID? {
            get throws {
                guard let bytes = try binding.read() else { return nil }
                return try JSONDecoder().decode(UUID.self, from: bytes)
            }
        }

        // Only synthetic vaults. Never relabel pending edits from a previous or
        // unversioned parent membership. Owner checkpoints remain compatible.
        func reconcile(allowed: Bool, membership current: UUID? = nil) throws {
            if try !allowed || membership != current {
                try purge()
                try binding.delete()
                if let current, allowed {
                    try binding.replace(with: JSONEncoder().encode(current))
                }
            }
            if allowed, try blocked {
                try purge()
                try marker.delete()
            }
        }

        // A crash between deletes must not resurrect an old queue, even after a new invitation.
        private func purge() throws {
            let state = try marker.read()
            if state == nil {
                try marker.replace(with: Data([0]))
            }
            if state != Data([1]) {
                try keys.delete()
                try files.delete()
                try marker.replace(with: Data([1]))
            }
        }
    }

    init(account: UUID, project: String, profile: TestProfile = .original, root: URL? = FileManager.default.urls(
        for: .applicationSupportDirectory, in: .userDomainMask).first,
         testKeys: (any PrivateVaultKeys)? = nil) throws {
        let storage = try Storage(account: account, project: project, profile: profile, root: root, testKeys: testKeys)
        guard try !storage.blocked else { throw SyncFailure.forbidden }
        let scope = Scope(account: account, profile: profile.id, membership: try storage.membership)
        self.scope = scope
        store = SecureDataStore(files: storage.files, keys: storage.keys,
                                observationQueue: .init(scope: scope), notifications: NotificationCenter())
        guard store.isAvailable else { throw SecureStorageFailure.unavailable }
    }

    func status() throws -> Status {
        let replica = try store.offlineReplica(for: scope)
        let version = replica.serverVersions[Self.record]
        if replica.pendingCount > 0 {
            guard let local = Self.minutes(replica.records[Self.record]) else { return .conflict }
            if replica.conflicts.isEmpty {
                let previous = version.flatMap { version in
                    Self.minutes(version.value).map { Confirmation(revision: version.revision, minutes: $0) }
                }
                return .queued(minutes: local, previous: previous)
            }
            guard let version, let server = Self.minutes(version.value) else { return .conflict }
            return .review(Review(scope: scope, revision: version.revision, local: local, server: server))
        }
        guard let version else { return .empty }
        guard let minutes = Self.minutes(version.value) else { return .conflict }
        return .confirmed(revision: version.revision, minutes: minutes)
    }

    func enqueue() throws -> Status {
        let current = try status()
        guard current == .empty else { return current }
        let nap = SleepRecord(id: Self.record, date: Self.start, duration: 30, createdAt: Self.start,
                              endDate: Self.start.addingTimeInterval(1800))
        // Stage through the vault queue without publishing dashboard recording notifications.
        guard store.object(forKey: "sleepRecords") == nil else { throw SecureStorageFailure.corruptData }
        try store.write(["sleepRecords": try JSONEncoder().encode([nap])])
        guard try status() == .queued(minutes: 30) else { throw SecureStorageFailure.writeFailed }
        return .queued(minutes: 30)
    }

    func repeatFixture(minutes: Int? = nil, expectedRevision: Int? = nil) throws -> Status {
        let current = try status()
        if case .queued(let pending, _) = current, let minutes, pending != minutes {
            throw SyncFailure.conflict
        }
        guard case .confirmed(let revision, let existing) = current else { return current }
        // A refresh may have downloaded a different version while the tap waited.
        if let expectedRevision, expectedRevision != revision { throw SecureStorageFailure.staleOperation }
        let duration = minutes ?? existing
        guard Self.durations.contains(duration) else { throw SyncFailure.invalidChange }
        var replica = try store.offlineReplica(for: scope)
        try replica.write(Self.fixture(duration), id: Self.record)
        return try status()
    }

    func resolve(_ review: Review, keeping choice: Replica.Choice, using transport: any Transport) async throws -> Status {
        guard review.scope == scope, try status() == .review(review) else {
            throw SecureStorageFailure.staleOperation
        }
        // Recheck membership and the displayed revision before discarding either edit.
        let current = try await synchronize(using: transport)
        guard current == .review(review) else { return current }
        try Task.checkCancellation()
        var replica = try store.offlineReplica(for: scope)
        try replica.resolve(Self.record, keeping: choice)
        return try status()
    }

    func synchronize(using transport: any Transport) async throws -> Status {
        var replica = try store.offlineReplica(for: scope)
        try await replica.sync(using: FixtureTransport(base: transport, expected: scope))
        // Both devices may independently enqueue the exact same immutable fixture.
        if replica.conflicts.contains(Self.record),
           let local = Self.minutes(replica.records[Self.record]),
           Self.minutes(replica.serverVersions[Self.record]?.value) == local {
            try replica.resolve(Self.record, keeping: .server)
        }
        return try status()
    }

    // Restore only committed server data. Never replay a local queue as part of recovery.
    func restore(using transport: any Transport) async throws -> Int? {
        var replica = try store.offlineReplica(for: scope)
        guard replica.pendingCount == 0, replica.conflicts.isEmpty else { return nil }
        try await replica.sync(using: FixtureTransport(base: transport, expected: scope))
        return replica.records.count
    }

    private struct FixtureTransport: Transport {
        let base: any Transport
        let expected: Scope

        func apply(_ mutation: Mutation, scope: Scope) async throws {
            guard scope == expected, mutation.recordID == record,
                  DevelopmentVault.minutes(mutation.value) != nil else { throw SyncFailure.invalidChange }
            try await base.apply(mutation, scope: scope)
        }

        func snapshot(scope: Scope) async throws -> [UUID: Version] {
            guard scope == expected else { throw SyncFailure.wrongScope }
            // The write allowlist remains fixture-only. Keep all versions, including
            // tombstones, so subsequent polling cannot drop restored observations.
            let versions = try await base.snapshot(scope: scope)
            for version in versions.values {
                guard let value = version.value else { continue }
                if value.kind == .awakeBreak {
                    guard let parent = value.parentNapID, let sleep = versions[parent]?.value,
                          sleep.kind == .nap || sleep.kind == .nightSleep else {
                        throw SyncFailure.unavailable
                    }
                }
                if value.kind == .morningWake && value.day == nil { throw SyncFailure.unavailable }
            }
            return versions
        }
    }
}

/// Serialize access across settings windows, including retries after a transient failure.
actor DevelopmentVaultRunner {
    static let shared = DevelopmentVaultRunner()
    enum Action: Equatable {
        case inspect, enqueue, edit(Int, revision: Int), synchronize
        case resolve(DevelopmentVault.Review, Replica.Choice)
    }
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    // Actors are reentrant at each network await. Hand ownership directly to the
    // oldest caller before reopening the vault, even after an error or cancellation.
    func withExclusiveAccess<T>(_ operation: (isolated DevelopmentVaultRunner) async throws -> T) async throws -> T {
        try Task.checkCancellation()
        if busy {
            await withCheckedContinuation { waiters.append($0) }
        } else {
            busy = true
        }
        defer {
            if waiters.isEmpty { busy = false }
            else { waiters.removeFirst().resume() }
        }
        try Task.checkCancellation()
        return try await operation(self)
    }

    // Only a successful, account-bound membership response authorizes removal.
    // The runner holds its busy flag across the request and every subsequent disk operation.
    private func vault(account: UUID, project: String, selection: Scope?,
                       checking session: SupabaseSession?) async throws -> DevelopmentVault {
        let scope = selection ?? Scope(account: account, profile: TestProfile.original.id)
        guard scope.account == account,
              let profile = TestProfile.allCases.first(where: { $0.id == scope.profile }) else {
            throw SyncFailure.wrongScope
        }
        if let session {
            let ids = try await reconcile(session: session, account: account, project: project)
            guard ids.contains(scope.profile) else { throw CleanupFailure.revoked }
        }
        return try DevelopmentVault(account: account, project: project, profile: profile)
    }

    private func reconcile(session: SupabaseSession, account: UUID, project: String) async throws -> Set<UUID> {
        let profiles = try await session.accessibleTestProfiles(account: account)
        try Task.checkCancellation()
        for item in TestProfile.allCases {
            let storage = try DevelopmentVault.Storage(account: account, project: project, profile: item)
            do { try storage.reconcile(allowed: profiles[item.id] != nil, membership: profiles[item.id]?.membership) }
            catch { throw CleanupFailure.pending }
        }
        return Set(profiles.keys)
    }

    struct RestoreSummary: Equatable, Sendable {
        var defaultScope: Scope?
        var profiles = 0
        var records = 0
        var skipped = 0
    }

    // Commit each profile independently. A retry reuses the last good encrypted
    // checkpoint and Replica rejects older revisions and incomplete snapshots.
    func restore(session: SupabaseSession, project: String) async throws -> RestoreSummary {
        try await withExclusiveAccess { runner in
            try await runner.restoreProfiles(session: session, project: project)
        }
    }

    private func restoreProfiles(session: SupabaseSession, project: String) async throws -> RestoreSummary {
        guard let account = try await session.savedAccount() else { throw SessionFailure.signedOut }
        let ids = try await reconcile(session: session, account: account, project: project)
        var summary = RestoreSummary()
        for profile in TestProfile.allCases where ids.contains(profile.id) {
            try Task.checkCancellation()
            if summary.defaultScope == nil {
                summary.defaultScope = Scope(account: account, profile: profile.id)
            }
            let current = try DevelopmentVault(account: account, project: project, profile: profile)
            do {
                if let count = try await current.restore(using: session) {
                    summary.profiles += 1
                    summary.records += count
                } else {
                    summary.skipped += 1
                }
            } catch SyncFailure.forbidden {
                let allowed = try await reconcile(session: session, account: account, project: project)
                guard allowed.contains(profile.id) else { throw CleanupFailure.revoked }
                throw SyncFailure.forbidden
            }
        }
        return summary
    }

    enum CleanupFailure: Error { case pending, revoked }

    func refresh(session: SupabaseSession, project: String, selection: Scope?) async throws -> DevelopmentVault.Status? {
        try await withExclusiveAccess { runner in
            guard let account = try await session.savedAccount() else { return nil }
            try Task.checkCancellation()
            return try await runner.execute(.synchronize, account: account, project: project, selection: selection,
                                            session: session, automatic: true)
        }
    }

    func run(_ action: Action, session: SupabaseSession, project: String, selection: Scope?) async throws -> DevelopmentVault.Status {
        try await withExclusiveAccess { runner in
            guard let account = try await session.savedAccount() else { throw SessionFailure.signedOut }
            try Task.checkCancellation()
            return try await runner.execute(action, account: account, project: project, selection: selection,
                                            session: session, automatic: false)
        }
    }

    private func execute(_ action: Action, account: UUID, project: String, selection: Scope?,
                         session: SupabaseSession, automatic: Bool) async throws -> DevelopmentVault.Status {
        let check: SupabaseSession?
        switch action {
        case .resolve, .synchronize: check = session
        default: check = nil // Offline reads and edits still respect the durable revocation marker.
        }
        let current = try await vault(account: account, project: project, selection: selection, checking: check)
        do {
            switch action {
            case .inspect: return try current.status()
            case .enqueue: return try current.enqueue()
            case .edit(let minutes, let revision):
                return try current.repeatFixture(minutes: minutes, expectedRevision: revision)
            case .resolve(let review, let choice):
                return try await current.resolve(review, keeping: choice, using: session)
            case .synchronize:
                if automatic { return try await current.synchronize(using: session) }
                return try await current.synchronizeWithRetry(using: session)
            }
        } catch SyncFailure.forbidden {
            // Membership may have changed after the preflight. Never purge on a bare 403.
            _ = try await vault(account: account, project: project, selection: selection, checking: session)
            throw SyncFailure.forbidden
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
    enum Event: Equatable {
        case empty, waiting(seconds: UInt64), confirmed(revision: Int, minutes: Int = 30)
        case review(DevelopmentVault.Review), conflict, denied, revoked, cleanupPending, failed, signedOut

        func vaultStatus(preserving previous: DevelopmentVault.Status?) -> DevelopmentVault.Status? {
            switch self {
            case .confirmed(let revision, let minutes): return .confirmed(revision: revision, minutes: minutes)
            case .review(let review): return .review(review)
            case .empty: return .empty
            case .conflict: return .conflict
            case .waiting: return previous
            case .signedOut, .denied, .revoked, .cleanupPending, .failed: return nil
            }
        }
    }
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
                case .confirmed(let revision, let minutes): report(.confirmed(revision: revision, minutes: minutes))
                case .review(let review): report(.review(review))
                case .conflict: report(.conflict)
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
                case SyncFailure.unavailable, SecureStorageFailure.staleOperation, DevelopmentVaultRunner.CleanupFailure.pending:
                    if error is DevelopmentVaultRunner.CleanupFailure { report(.cleanupPending) }
                    backingOff = true
                    if error as? SyncFailure == .unavailable { report(.waiting(seconds: seconds)) }
                    do { try await sleep(seconds * 1_000_000_000) } catch { return }
                    guard generation == epoch else { return }
                    backingOff = false
                    seconds = min(60, seconds * 2)
                    requested = true
                case DevelopmentVaultRunner.CleanupFailure.revoked: report(.revoked); return
                case SyncFailure.forbidden: report(.denied); return
                case SessionFailure.signedOut: report(.signedOut); return
                default: report(.failed); return
                }
            }
        }
    }
}
#endif
