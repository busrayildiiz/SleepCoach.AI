#if DEBUG
import Foundation

public struct Scope: Codable, Equatable, Sendable {
    public let account: UUID
    public let profile: UUID

    public let membership: UUID?
    public init(account: UUID, profile: UUID, membership: UUID? = nil) {
        self.membership = membership
        self.account = account
        self.profile = profile
    }
}

public struct Observation: Codable, Equatable, Sendable {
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

public struct Mutation: Codable, Equatable, Sendable {
    public let operationID: UUID
    public let recordID: UUID
    public let baseRevision: Int
    public let value: Observation? // nil is a deletion
}

public struct Version: Codable, Equatable, Sendable {
    public let revision: Int
    public let value: Observation?

    public let caregiver: String?
    public init(revision: Int, value: Observation?, caregiver: String? = nil) {
        self.caregiver = caregiver
        self.revision = revision
        self.value = value
    }
}

public enum SyncFailure: Error, Equatable {
    case wrongScope, invalidChange, conflict, unavailable, forbidden
}

/// Implementations must authenticate the session, check membership on each call,
/// and deduplicate operation IDs before checking the expected revision.
public protocol Transport: Sendable {
    func apply(_ mutation: Mutation, scope: Scope) async throws
    /// Return the full profile, including tombstones. Each accepted operation
    /// advances its record revision by one and record IDs are never reused.
    func snapshot(scope: Scope) async throws -> [UUID: Version]
}

/// Store one atomic checkpoint per account/profile. Production requires an encrypted store.
public protocol Checkpoint {
    func read() throws -> Data?
    func replace(with data: Data, expecting previous: Data?) throws
}

public struct Replica {
    private struct State: Codable {
        let scope: Scope
        var remote: [UUID: Version] = [:]
        var pending: [Mutation] = []
        var conflicts: Set<UUID> = []
        var initialized: Bool?
    }
    private var persisted: Data?
    private var state: State
    private let storage: any Checkpoint

    public init(scope: Scope, storage: any Checkpoint) throws {
        self.storage = storage
        persisted = try storage.read()
        if let bytes = persisted {
            state = try JSONDecoder().decode(State.self, from: bytes)
            guard scope == state.scope else { throw SyncFailure.wrongScope }
        } else {
            state = State(scope: scope)
        }
    }

    var hasBaseline: Bool { state.initialized == true }
    public var pendingCount: Int { state.pending.count }
    public var conflicts: Set<UUID> { state.conflicts }
    public var serverVersions: [UUID: Version] { state.remote }

    // Pending edits overlay the server view, including unresolved conflicts.
    public var records: [UUID: Observation] {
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

    public mutating func write(_ value: Observation?, id: UUID) throws {
        try enqueue([(id, value)])
    }

    /// Preserve dependency order and encode the entire batch only once.
    public mutating func enqueue(_ changes: [(UUID, Observation?)]) throws {
        guard !changes.isEmpty else { return }
        var next = state
        var latest: [UUID: Mutation] = [:]
        for op in state.pending { latest[op.recordID] = op }
        for (id, value) in changes {
            guard !state.conflicts.contains(id) else { throw SyncFailure.conflict }
            let revision: Int
            if let previous = latest[id] {
                guard previous.value != nil, previous.baseRevision < Int.max else {
                    throw SyncFailure.invalidChange
                }
                revision = previous.baseRevision + 1
            } else if let version = state.remote[id] {
                guard version.value != nil else { throw SyncFailure.invalidChange }
                revision = version.revision
            } else {
                guard value != nil else { throw SyncFailure.invalidChange }
                revision = 0
            }
            guard revision < Int.max - 1 else { throw SyncFailure.invalidChange }
            let op = Mutation(operationID: UUID(), recordID: id, baseRevision: revision, value: value)
            next.pending.append(op)
            latest[id] = op
        }
        try commit(next)
    }

    private func validateCheckpoint() throws {
        guard try storage.read() == persisted else { throw SyncFailure.conflict }
        try Task.checkCancellation()
    }

    public mutating func sync(using transport: any Transport) async throws {
        var next = state
        var remaining: [Mutation] = []
        for op in state.pending {
            if next.conflicts.contains(op.recordID) {
                remaining.append(op)
                continue
            }
            try validateCheckpoint()
            do {
                guard op.baseRevision < Int.max else { throw SyncFailure.invalidChange }
                try await transport.apply(op, scope: state.scope)
                // Keep the minimum expected version until the full read confirms it.
                next.remote[op.recordID] = Version(revision: op.baseRevision + 1, value: op.value)
            } catch SyncFailure.conflict {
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
            throw SyncFailure.unavailable
        }
        for (id, expected) in next.remote {
            guard let received = snapshot[id],
                  received.revision >= expected.revision,
                  received.revision != expected.revision || received.value == expected.value,
                  expected.value != nil || received.value == nil else {
                throw SyncFailure.unavailable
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
            throw SyncFailure.invalidChange
        }
        var next = state
        next.pending.removeAll { $0.recordID == id }
        next.conflicts.remove(id)
        if choice == .local {
            guard server.value != nil else { throw SyncFailure.invalidChange }
            next.pending.append(Mutation(operationID: UUID(), recordID: id,
                                         baseRevision: server.revision, value: records[id]))
        }
        try commit(next)
    }
}

#endif

#if DEBUG
// Checkpoints and their index live inside the existing encrypted vault. Scope includes the
// membership generation, so a fresh invitation never authorizes an old offline operation.
struct FamilyCheckpoint: Checkpoint {
    let vault: SecureDataStore
    let scope: Scope
    let generation: UUID
    static let index = "familyDevScopes_v1"
    static let selection = "familyDevSelection_v1"

    static func key(_ scope: Scope) -> String {
        "familyDev_v1.\(scope.account).\(scope.profile).\(scope.membership?.uuidString ?? "owner")"
    }

    func read() throws -> Data? {
        guard vault.isAvailable, vault.generation == generation,
              try Self.scopes(vault).contains(scope) else { throw SyncFailure.unavailable }
        return vault.data(forKey: Self.key(scope))
    }

    func replace(with data: Data, expecting previous: Data?) throws {
        guard try read() == previous else { throw SyncFailure.conflict }
        try vault.write([Self.key(scope): data], ifGeneration: generation)
    }

    static func scopes(_ vault: SecureDataStore) throws -> [Scope] {
        guard vault.isAvailable else { throw SyncFailure.unavailable }
        guard let data = vault.data(forKey: index) else { return [] }
        return try JSONDecoder().decode([Scope].self, from: data)
    }

    static func reconcile(_ vault: SecureDataStore, allowed: [Scope], selected: Scope?, generation: UUID) throws {
        let old = try scopes(vault)
        let next = selected.flatMap { allowed.contains($0) ? $0 : nil }
        let selectedData = try next.map { try JSONEncoder().encode($0) }
        let priorSelection = try vault.data(forKey: selection).map { try JSONDecoder().decode(Scope.self, from: $0) }
        if old == allowed && priorSelection == next { return }
        var remove = Set(old.filter { !allowed.contains($0) }.map(key))
        var updates = [index: try JSONEncoder().encode(allowed)]
        if let selectedData { updates[selection] = selectedData } else { remove.insert(selection) }
        try vault.write(updates, removing: remove, ifGeneration: generation)
    }
}

extension Replica {
    func caregiverEvent(since old: [UUID: Version], now: Date) -> String? {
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
