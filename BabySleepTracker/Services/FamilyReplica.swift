#if DEBUG
import Foundation

// Keep these Debug types distinct from OfflineSync, which owns the separate test vault.
public struct CaregiverScope: Codable, Equatable, Sendable {
    public let account: UUID
    public let profile: UUID

    public let membership: UUID?
    public init(account: UUID, profile: UUID, membership: UUID? = nil) {
        self.membership = membership
        self.account = account
        self.profile = profile
    }
}

public struct CaregiverObservation: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case nap, nightSleep, awakeBreak, morningWake }
    public let kind: Kind
    public let time: Date

    public let duration: Int?
    public let endDate: Date?
    public let createdAt: Date?
    public let isOngoing: Bool?
    public let parentNapID: UUID?
    public let day: Date?

    public init(kind: Kind, time: Date, duration: Int? = nil, endDate: Date? = nil,
                createdAt: Date? = nil, isOngoing: Bool? = nil, parentNapID: UUID? = nil,
                day: Date? = nil) {
        self.duration = duration
        self.endDate = endDate
        self.createdAt = createdAt
        self.isOngoing = isOngoing
        self.parentNapID = parentNapID
        self.day = day
        self.kind = kind
        self.time = time
    }
}

public struct CaregiverMutation: Codable, Equatable, Sendable {
    public let operationID: UUID
    public let recordID: UUID
    public let baseRevision: Int
    public let value: CaregiverObservation? // nil is a deletion
}

public struct CaregiverVersion: Codable, Equatable, Sendable {
    public let revision: Int
    public let value: CaregiverObservation?

    public let caregiver: String?
    public init(revision: Int, value: CaregiverObservation?, caregiver: String? = nil) {
        self.caregiver = caregiver
        self.revision = revision
        self.value = value
    }
}

public enum CaregiverSyncFailure: Error, Equatable {
    case wrongScope, invalidChange, conflict, unavailable, forbidden
}

/// Implementations must authenticate the session, check membership on each call,
/// and deduplicate operation IDs before checking the expected revision.
public protocol CaregiverTransport: Sendable {
    func apply(_ mutation: CaregiverMutation, scope: CaregiverScope) async throws
    /// Return the full profile, including tombstones. Each accepted operation
    /// advances its record revision by one and record IDs are never reused.
    func snapshot(scope: CaregiverScope) async throws -> [UUID: CaregiverVersion]
}

/// Store one atomic checkpoint per account/profile. Production requires an encrypted store.
public protocol CaregiverCheckpoint {
    func read() throws -> Data?
    func replace(with data: Data, expecting previous: Data?) throws
}

public struct CaregiverReplica {
    private struct State: Codable {
        let scope: CaregiverScope
        var remote: [UUID: CaregiverVersion] = [:]
        var pending: [CaregiverMutation] = []
        var conflicts: Set<UUID> = []
        var initialized: Bool?
    }
    private var persisted: Data?
    private var state: State
    private let storage: any CaregiverCheckpoint

    public init(scope: CaregiverScope, storage: any CaregiverCheckpoint) throws {
        self.storage = storage
        persisted = try storage.read()
        if let bytes = persisted {
            state = try JSONDecoder().decode(State.self, from: bytes)
            guard scope == state.scope else { throw CaregiverSyncFailure.wrongScope }
        } else {
            state = State(scope: scope)
        }
    }

    var hasBaseline: Bool { state.initialized == true }
    public var pendingCount: Int { state.pending.count }
    public var conflicts: Set<UUID> { state.conflicts }
    public var serverVersions: [UUID: CaregiverVersion] { state.remote }

    // Pending edits overlay the server view, including unresolved conflicts.
    public var records: [UUID: CaregiverObservation] {
        var result = state.remote.compactMapValues(\.value)
        for op in state.pending { result[op.recordID] = op.value }
        return result
    }

    private mutating func commit(_ next: State) throws {
        let bytes = try JSONEncoder().encode(next)
        try storage.replace(with: bytes, expecting: persisted)
        persisted = bytes
        state = next
    }

    public mutating func write(_ value: CaregiverObservation?, id: UUID) throws {
        try enqueue([(id, value)])
    }

    /// Preserve dependency order and encode the entire batch only once.
    public mutating func enqueue(_ changes: [(UUID, CaregiverObservation?)]) throws {
        guard !changes.isEmpty else { return }
        var next = state
        var latest: [UUID: CaregiverMutation] = [:]
        for op in state.pending { latest[op.recordID] = op }
        for (id, value) in changes {
            guard !state.conflicts.contains(id) else { throw CaregiverSyncFailure.conflict }
            let revision: Int
            if let previous = latest[id] {
                guard previous.value != nil, previous.baseRevision < Int.max else {
                    throw CaregiverSyncFailure.invalidChange
                }
                revision = previous.baseRevision + 1
            } else if let version = state.remote[id] {
                guard version.value != nil else { throw CaregiverSyncFailure.invalidChange }
                revision = version.revision
            } else {
                guard value != nil else { throw CaregiverSyncFailure.invalidChange }
                revision = 0
            }
            guard revision < Int.max - 1 else { throw CaregiverSyncFailure.invalidChange }
            let op = CaregiverMutation(operationID: UUID(), recordID: id, baseRevision: revision, value: value)
            next.pending.append(op)
            latest[id] = op
        }
        try commit(next)
    }

    private func validateCheckpoint() throws {
        guard try storage.read() == persisted else { throw CaregiverSyncFailure.conflict }
        try Task.checkCancellation()
    }

    public mutating func sync(using transport: any CaregiverTransport) async throws {
        var next = state
        var remaining: [CaregiverMutation] = []
        for op in state.pending {
            if next.conflicts.contains(op.recordID) {
                remaining.append(op)
                continue
            }
            try validateCheckpoint()
            do {
                guard op.baseRevision < Int.max else { throw CaregiverSyncFailure.invalidChange }
                try await transport.apply(op, scope: state.scope)
                // Keep the minimum expected version until the full read confirms it.
                next.remote[op.recordID] = CaregiverVersion(revision: op.baseRevision + 1, value: op.value)
            } catch CaregiverSyncFailure.conflict {
                next.conflicts.insert(op.recordID)
                remaining.append(op)
            }
        }
        // An interrupted request or failed disk write leaves the original queue intact.
        try validateCheckpoint()
        let snapshot = try await transport.snapshot(scope: state.scope)
        try Task.checkCancellation()
        // Never replace a good encrypted checkpoint with a partial or stale read.
        guard snapshot.values.allSatisfy({ $0.revision > 0 && $0.revision < Int.max }),
              next.conflicts.allSatisfy({ snapshot[$0] != nil }) else {
            throw CaregiverSyncFailure.unavailable
        }
        for (id, expected) in next.remote {
            guard let received = snapshot[id],
                  received.revision >= expected.revision,
                  received.revision != expected.revision || received.value == expected.value,
                  expected.value != nil || received.value == nil else {
                throw CaregiverSyncFailure.unavailable
            }
        }
        // Foreground polling should not rewrite an unchanged encrypted checkpoint.
        if hasBaseline, state.pending.isEmpty, snapshot.mapValues(\.revision) == state.remote.mapValues(\.revision) {
            try validateCheckpoint()
            return
        }
        next.initialized = true
        next.remote = snapshot
        next.pending = remaining
        try commit(next)
    }

    public enum Choice { case server, local }

    public mutating func resolve(_ id: UUID, keeping choice: Choice) throws {
        guard state.conflicts.contains(id), let server = state.remote[id] else {
            throw CaregiverSyncFailure.invalidChange
        }
        var next = state
        next.pending.removeAll { $0.recordID == id }
        next.conflicts.remove(id)
        if choice == .local {
            guard server.value != nil else { throw CaregiverSyncFailure.invalidChange }
            next.pending.append(CaregiverMutation(operationID: UUID(), recordID: id,
                                         baseRevision: server.revision, value: records[id]))
        }
        try commit(next)
    }
}

#endif

#if DEBUG
// Checkpoints and their index live inside the existing encrypted vault. Scope includes the
// membership generation, so a fresh invitation never authorizes an old offline operation.
struct FamilyCheckpoint: CaregiverCheckpoint {
    let vault: SecureDataStore
    let scope: CaregiverScope
    let generation: UUID
    static let index = "familyDevScopes_v1"
    static let selection = "familyDevSelection_v1"

    static func key(_ scope: CaregiverScope) -> String {
        "familyDev_v1.\(scope.account).\(scope.profile).\(scope.membership?.uuidString ?? "owner")"
    }

    func read() throws -> Data? {
        guard vault.isAvailable, vault.generation == generation,
              try Self.scopes(vault).contains(scope) else { throw CaregiverSyncFailure.unavailable }
        return vault.data(forKey: Self.key(scope))
    }

    func replace(with data: Data, expecting previous: Data?) throws {
        guard try read() == previous else { throw CaregiverSyncFailure.conflict }
        try vault.write([Self.key(scope): data], ifGeneration: generation)
    }

    static func scopes(_ vault: SecureDataStore) throws -> [CaregiverScope] {
        guard vault.isAvailable else { throw CaregiverSyncFailure.unavailable }
        guard let data = vault.data(forKey: index) else { return [] }
        return try JSONDecoder().decode([CaregiverScope].self, from: data)
    }

    static func reconcile(_ vault: SecureDataStore, allowed: [CaregiverScope], selected: CaregiverScope?, generation: UUID) throws {
        let old = try scopes(vault)
        let next = selected.flatMap { allowed.contains($0) ? $0 : nil }
        let selectedData = try next.map { try JSONEncoder().encode($0) }
        let priorSelection = try vault.data(forKey: selection).map { try JSONDecoder().decode(CaregiverScope.self, from: $0) }
        if old == allowed && priorSelection == next { return }
        var remove = Set(old.filter { !allowed.contains($0) }.map(key))
        var updates = [index: try JSONEncoder().encode(allowed)]
        if let selectedData { updates[selection] = selectedData } else { remove.insert(selection) }
        try vault.write(updates, removing: remove, ifGeneration: generation)
    }
}

extension CaregiverReplica {
    func caregiverEvent(since old: [UUID: CaregiverVersion], now: Date) -> String? {
        // A first download or replay must not notify. Coalesce a burst into one recent change.
        serverVersions.compactMap { id, version -> (Date, String)? in
            guard version.revision > (old[id]?.revision ?? 0), !conflicts.contains(id),
                  let event = version.caregiver, let value = version.value,
                  value.kind == .nap || value.kind == .nightSleep else { return nil }
            let date: Date
            if event == "started", value.isOngoing == true { date = value.time }
            else if event == "ended", value.isOngoing == false, let end = value.endDate { date = end }
            else { return nil }
            guard (0..<300).contains(now.timeIntervalSince(date)) else { return nil }
            return (date, event)
        }.max { $0.0 < $1.0 }?.1
    }
}
#endif
