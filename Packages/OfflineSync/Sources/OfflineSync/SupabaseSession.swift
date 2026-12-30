import Foundation

public enum SessionFailure: Error { case storage, signedOut, alreadySignedIn, remoteLogout }

/// Keep one instance per project. A scope can never follow a switch to another account.
public actor SupabaseSession: Transport {
    private struct Credentials: Codable, Sendable {
        let account: UUID
        let access: String
        let refresh: String
        let expiry: Date
    }

    private struct Response: Decodable {
        struct User: Decodable { let id: UUID }
        let user: User
        let access_token, refresh_token: String
        let expires_at, expires_in: TimeInterval?

        func credentials(at now: Date) throws -> Credentials {
            let expiry = expires_at.map(Date.init(timeIntervalSince1970:))
                ?? now.addingTimeInterval(expires_in ?? 0)
            guard expiry > now, !access_token.isEmpty, !refresh_token.isEmpty else {
                throw SyncFailure.unavailable
            }
            return Credentials(account: user.id, access: access_token, refresh: refresh_token, expiry: expiry)
        }
    }

    private let api: SupabaseTransport.API
    private let store: any SessionStore
    private let now: @Sendable () -> Date
    private var generation = UUID()
    private var signingIn = false
    private var refreshing: Task<Credentials, Error>?

    #if canImport(Security)
    public init(project: String, publishableKey: String) throws {
        try self.init(project: project, key: publishableKey, store: SessionKeychain(project: project),
                      now: { Date() }, send: SupabaseTransport.sender())
    }
    #endif

    init(project: String, key: String, store: any SessionStore, now: @escaping @Sendable () -> Date,
         send: @escaping SupabaseTransport.Send) throws {
        api = try .init(project: project, key: key, send: send)
        self.store = store
        self.now = now
    }

    private func stored() throws -> Credentials? {
        guard let data = try store.read() else { return nil }
        guard let session = try? JSONDecoder().decode(Credentials.self, from: data),
              !session.access.isEmpty, !session.refresh.isEmpty else { throw SessionFailure.storage }
        return session
    }

    public func savedAccount() throws -> UUID? { try stored()?.account }

    public func signIn(email: String, password: String) async throws {
        guard !signingIn, try stored() == nil else { throw SessionFailure.alreadySignedIn }
        guard !password.isEmpty else { throw SyncFailure.invalidChange }
        signingIn = true
        defer { signingIn = false }
        let epoch = generation
        let response: Response = try await api.post("/auth/v1/token?grant_type=password",
            ["email": email, "password": password], token: nil)
        let session = try response.credentials(at: now())
        do {
            guard generation == epoch else { throw SessionFailure.signedOut }
            try Task.checkCancellation()
            try store.save(JSONEncoder().encode(session))
        } catch {
            let transport = client(session)
            Task { try? await transport.signOut() }
            throw error
        }
    }

    private func client(_ session: Credentials) -> SupabaseTransport {
        SupabaseTransport(account: session.account, api: api, token: session.access)
    }

    public func signOut() async throws {
        let previous = try? stored()
        try store.clear()
        generation = UUID()
        refreshing?.cancel()
        refreshing = nil
        if let previous {
            do { try await client(previous).signOut() }
            catch { throw SessionFailure.remoteLogout }
        }
    }

    private func renew(_ old: Credentials, epoch: UUID) async throws -> Credentials {
        guard epoch == generation else { throw SessionFailure.signedOut }
        if let refreshing { return try await refreshing.value }
        guard let current = try stored() else { throw SessionFailure.signedOut }
        if current.access != old.access { return current }
        let task = Task { try await self.rotate(current, epoch: epoch) }
        refreshing = task
        return try await task.value
    }

    private func rotate(_ old: Credentials, epoch: UUID) async throws -> Credentials {
        defer { if generation == epoch { refreshing = nil } }
        let response: Response
        do {
            response = try await api.post("/auth/v1/token?grant_type=refresh_token",
                ["refresh_token": old.refresh], token: nil)
        } catch SyncFailure.forbidden {
            guard generation == epoch else { throw SessionFailure.signedOut }
            try store.clear()
            generation = UUID()
            refreshing = nil
            throw SessionFailure.signedOut
        }
        let next = try response.credentials(at: now())
        guard next.account == old.account else { throw SyncFailure.wrongScope }
        guard generation == epoch else {
            let transport = client(next)
            Task { try? await transport.signOut() }
            throw SessionFailure.signedOut
        }
        try store.save(JSONEncoder().encode(next))
        return next
    }

    private func perform<T: Sendable>(_ account: UUID? = nil,
        _ operation: @Sendable (SupabaseTransport) async throws -> T) async throws -> T {
        guard var session = try stored() else { throw SessionFailure.signedOut }
        if let account, account != session.account { throw SyncFailure.wrongScope }
        let epoch = generation
        let needsRefresh = refreshing != nil || session.expiry.timeIntervalSince(now()) <= 60
        if needsRefresh { session = try await renew(session, epoch: epoch) }
        guard epoch == generation else { throw SessionFailure.signedOut }
        let result: T
        do { result = try await operation(client(session)) }
        catch SupabaseTransport.SessionError.unauthorized where !needsRefresh {
            let next = try await renew(session, epoch: epoch)
            guard epoch == generation else { throw SessionFailure.signedOut }
            result = try await operation(client(next))
        }
        guard epoch == generation else { throw SessionFailure.signedOut }
        return result
    }

    public func profiles() async throws -> [SupabaseTransport.Profile] {
        try await perform { try await $0.profiles() }
    }

    public func snapshot(scope: Scope) async throws -> [UUID: Version] {
        try await perform(scope.account) { try await $0.snapshot(scope: scope) }
    }

    public func apply(_ mutation: Mutation, scope: Scope) async throws {
        try await perform(scope.account) { try await $0.apply(mutation, scope: scope) }
    }
}

#if DEBUG
/// Only the second synthetic profile can be created or shared from the test panel.
public enum TestProfile: String, CaseIterable, Sendable {
    case original = "aaaaaaaa-1111-4111-8111-111111111111"
    case sharing = "ba004502-774e-42a3-8635-f6afe290dfa9"

    public var id: UUID { UUID(uuidString: rawValue)! }
}

extension SupabaseSession {
    public struct Family: Sendable {
        public let account: UUID
        public let profiles: [SupabaseTransport.Profile]
        public let invitations: [SupabaseTransport.Invitation]
        public let members: [SupabaseTransport.Member]

        public func scope(for profile: TestProfile) throws -> Scope {
            guard profiles.contains(where: { $0.id == profile.id }) else { throw SyncFailure.forbidden }
            return Scope(account: account, profile: profile.id)
        }
    }

    public enum FamilyAction: Sendable {
        case create
        case invite(UUID)
        case accept(UUID)
        case remove(UUID)
    }

    public func accessibleTestProfiles(account: UUID) async throws -> [UUID: SupabaseTransport.Profile] {
        let rows = try await perform(account) { try await $0.profiles() }
        var result: [UUID: SupabaseTransport.Profile] = [:]
        for row in rows where TestProfile.allCases.contains(where: { $0.id == row.id }) {
            // Validate the complete response before touching any local vault.
            guard result[row.id] == nil, row.isOwner == (row.membership == nil) else {
                throw SyncFailure.unavailable
            }
            result[row.id] = row
        }
        return result
    }

    public func family() async throws -> Family {
        guard let account = try savedAccount() else { throw SessionFailure.signedOut }
        let profiles = try await perform(account) { try await $0.profiles() }
            .filter { row in TestProfile.allCases.contains { $0.id == row.id } }
        let invitations = try await perform(account) { try await $0.invitations() }
        let id = TestProfile.sharing.id
        let owner = profiles.contains { $0.id == id && $0.isOwner }
        let members = owner ? try await perform(account) { try await $0.members(id) } : []
        return Family(account: account, profiles: profiles, invitations: invitations, members: members)
    }

    public func updateFamily(_ action: FamilyAction, account: UUID) async throws {
        let id = TestProfile.sharing.id
        switch action {
        case .create: _ = try await perform(account) { try await $0.createProfile(id) }
        case .invite(let user): _ = try await perform(account) { try await $0.invite(id, recipient: user) }
        case .accept(let token): _ = try await perform(account) { try await $0.accept(token) }
        case .remove(let user): try await perform(account) { try await $0.removeParent(id, parent: user) }
        }
    }
}
#endif
