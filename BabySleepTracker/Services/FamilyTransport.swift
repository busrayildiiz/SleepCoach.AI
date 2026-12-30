#if DEBUG
import Foundation

protocol SessionStore: Sendable {
    func read() throws -> Data?
    func save(_ data: Data) throws
    func clear() throws
}

#if canImport(Security)
import Security

struct SessionKeychain: SessionStore {
    let project: String
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "SleepCoach") + ".familyDev.session.v1",
         kSecAttrAccount as String: project,
         kSecAttrSynchronizable as String: false]
    }

    func read() throws -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw CaregiverSessionFailure.storage }
        return data
    }

    func save(_ data: Data) throws {
        let fields: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            let item = query.merging(fields) { _, new in new }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CaregiverSessionFailure.storage }
    }

    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw CaregiverSessionFailure.storage }
    }
}
#endif

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One short-lived session for the development project. No disk cache or refresh token storage.
public final class CaregiverSupabaseTransport: CaregiverTransport, Sendable {
    public enum SessionError: Error { case unauthorized }

    public struct Profile: Decodable, Sendable {
        public let id: UUID
        public let isOwner: Bool
        public let membership: UUID?
        enum CodingKeys: String, CodingKey {
            case id = "profile_id"
            case isOwner = "is_owner"
            case membership = "membership_id"
        }
    }

    public let account: UUID
    private let api: API
    private let token: String
    typealias Send = @Sendable (URLRequest) async throws -> (Data, Int)

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    public static func signIn(project: String, publishableKey: String, email: String,
                              password: String) async throws -> CaregiverSupabaseTransport {
        try await signIn(project: project, publishableKey: publishableKey, email: email,
                         password: password, send: sender())
    }

    static func sender() -> Send {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: config)
        return { request in
            let (data, response) = try await session.data(for: request, delegate: NoRedirect())
            guard let http = response as? HTTPURLResponse else { throw CaregiverSyncFailure.unavailable }
            return (data, http.statusCode)
        }
    }

    static func signIn(project: String, publishableKey: String, email: String,
                       password: String, send: @escaping Send) async throws -> CaregiverSupabaseTransport {
        guard !password.isEmpty else { throw CaregiverSyncFailure.invalidChange }
        let api = try API(project: project, key: publishableKey, send: send)
        struct Login: Decodable {
            struct User: Decodable { let id: UUID }
            let user: User
            let access_token: String
        }
        let login: Login = try await api.post("/auth/v1/token?grant_type=password",
                                             ["email": email, "password": password], token: nil)
        guard !login.access_token.isEmpty else { throw CaregiverSyncFailure.forbidden }
        return CaregiverSupabaseTransport(account: login.user.id, api: api, token: login.access_token)
    }

    init(account: UUID, api: API, token: String) {
        self.account = account
        self.api = api
        self.token = token
    }

    public func signOut() async throws {
        _ = try await api.request("/auth/v1/logout?scope=local", [String: String](), token: token)
    }

    public func profiles() async throws -> [Profile] {
        try await api.post("/rest/v1/rpc/sc_profiles", [String: String](), token: token)
    }

    public func apply(_ mutation: CaregiverMutation, scope: CaregiverScope) async throws {
        guard account == scope.account else { throw CaregiverSyncFailure.wrongScope }
        guard (0..<(Int.max - 1)).contains(mutation.baseRevision) else { throw CaregiverSyncFailure.invalidChange }
        struct Payload: Encodable {
            let p_profile, p_operation, p_record: UUID
            let p_base: Int
            let p_membership: UUID?
            // Explicit JSON null is required for deletions. Synthesized Optional omits the key.
            let p_value: Value
            struct Value: Encodable {
                let observation: CaregiverObservation?
                func encode(to encoder: Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(observation)
                }
            }
        }
        let body = Payload(p_profile: scope.profile, p_operation: mutation.operationID,
                           p_record: mutation.recordID, p_base: mutation.baseRevision, p_membership: scope.membership,
                           p_value: .init(observation: mutation.value))
        let revision: Int = try await api.post("/rest/v1/rpc/sc_apply", body, token: token)
        guard revision == mutation.baseRevision + 1 else { throw CaregiverSyncFailure.unavailable }
    }

    public func snapshot(scope: CaregiverScope) async throws -> [UUID: CaregiverVersion] {
        guard account == scope.account else { throw CaregiverSyncFailure.wrongScope }
        struct Row: Decodable {
            let revision: Int
            let value: CaregiverObservation?
            let caregiver: String?
            enum Key: String, CodingKey { case revision, value, caregiver }
            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: Key.self)
                caregiver = try fields.decodeIfPresent(String.self, forKey: .caregiver)
                revision = try fields.decode(Int.self, forKey: .revision)
                value = try fields.decode(CaregiverObservation?.self, forKey: .value)
            }
        }
        let rows: [String: Row] = try await api.post("/rest/v1/rpc/sc_caregiver_snapshot",
                                                    ["p_profile": scope.profile, "p_membership": scope.membership], token: token)
        var versions: [UUID: CaregiverVersion] = [:]
        for (key, row) in rows {
            guard let id = UUID(uuidString: key), versions[id] == nil,
                  row.revision > 0, row.revision < Int.max else { throw CaregiverSyncFailure.unavailable }
            versions[id] = CaregiverVersion(revision: row.revision, value: row.value, caregiver: row.caregiver)
        }
        return versions
    }

    struct API: Sendable {
        init(project: String, key: String, send: @escaping Send) throws {
            guard project.range(of: #"^[a-z0-9]{20}\z"#, options: .regularExpression) != nil,
                  key.range(of: #"^sb_publishable_[A-Za-z0-9_-]+\z"#, options: .regularExpression) != nil
            else { throw CaregiverSyncFailure.invalidChange }
            self.host = "https://\(project).supabase.co"
            self.key = key
            self.send = send
        }

        private struct ErrorCode: Decodable { let code: String }
        let host: String
        let key: String
        let send: Send

        func post<Body: Encodable, Result: Decodable>(_ path: String, _ body: Body,
                                                      token: String?) async throws -> Result {
            let data = try await request(path, body, token: token)
            guard let value = try? JSONDecoder().decode(Result.self, from: data) else {
                throw CaregiverSyncFailure.unavailable
            }
            return value
        }

        func request<Body: Encodable>(_ path: String, _ body: Body, token: String?) async throws -> Data {
            guard let url = URL(string: host + path) else { throw CaregiverSyncFailure.invalidChange }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(key, forHTTPHeaderField: "apikey")
            if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
            request.httpBody = try JSONEncoder().encode(body)
            let response: (Data, Int)
            try Task.checkCancellation()
            do { response = try await send(request) }
            catch {
                try Task.checkCancellation()
                throw CaregiverSyncFailure.unavailable
            }
            let (data, status) = response
            if status == 200 || status == 204 { return data }
            let code = (try? JSONDecoder().decode(ErrorCode.self, from: data))?.code
            switch status {
            case 403 where code == "42501": throw CaregiverSyncFailure.forbidden
            case 401: throw SessionError.unauthorized
            case 403: throw CaregiverSyncFailure.unavailable
            case 400 where path.hasSuffix("grant_type=refresh_token"):
                if let code, ["refresh_token_not_found", "refresh_token_already_used", "session_not_found", "invalid_grant"].contains(code) {
                    throw CaregiverSyncFailure.forbidden
                }
                throw CaregiverSyncFailure.unavailable
            case 400 where token == nil: throw CaregiverSyncFailure.forbidden
            case 409 where code == "PT409": throw CaregiverSyncFailure.conflict
            case 400 where code == "22023": throw CaregiverSyncFailure.invalidChange
            default: throw CaregiverSyncFailure.unavailable
            }
        }
    }
}

extension CaregiverSupabaseTransport {
    public struct Invitation: Decodable, Sendable {
        public let token: UUID
        public let sender: UUID
        public let expires_at: String
    }

    public struct Member: Decodable, Sendable {
        public let account_id: UUID
        public let pending: Bool
    }

    func createProfile(_ id: UUID) async throws -> UUID {
        let created: UUID = try await api.post("/rest/v1/rpc/sc_create_profile", ["p_profile": id], token: token)
        guard created == id else { throw CaregiverSyncFailure.wrongScope }
        return created
    }

    func members(_ id: UUID) async throws -> [Member] {
        try await api.post("/rest/v1/rpc/sc_members", ["p_profile": id], token: token)
    }

    func invite(_ id: UUID, recipient: UUID) async throws -> UUID {
        guard recipient != account else { throw CaregiverSyncFailure.invalidChange }
        return try await api.post("/rest/v1/rpc/sc_invite",
                                  ["p_profile": id, "p_recipient": recipient], token: token)
    }

    func invitations() async throws -> [Invitation] {
        try await api.post("/rest/v1/rpc/sc_invitations", [String: String](), token: token)
    }

    func accept(_ invitation: UUID) async throws -> UUID {
        try await api.post("/rest/v1/rpc/sc_accept", ["p_token": invitation], token: token)
    }

    func removeParent(_ id: UUID, parent: UUID) async throws {
        guard parent != account else { throw CaregiverSyncFailure.invalidChange }
        _ = try await api.request("/rest/v1/rpc/sc_remove_parent",
                                  ["p_profile": id, "p_account": parent], token: token)
    }
}

import Foundation

public enum CaregiverSessionFailure: Error { case storage, signedOut, alreadySignedIn, remoteLogout }

/// Keep one instance per project. A scope can never follow a switch to another account.
public actor CaregiverSupabaseSession: CaregiverTransport {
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
                throw CaregiverSyncFailure.unavailable
            }
            return Credentials(account: user.id, access: access_token, refresh: refresh_token, expiry: expiry)
        }
    }

    private let api: CaregiverSupabaseTransport.API
    private let store: any SessionStore
    private let now: @Sendable () -> Date
    private var generation = UUID()
    private var signingIn = false
    private var refreshing: Task<Credentials, Error>?

    #if canImport(Security)
    public init(project: String, publishableKey: String) throws {
        try self.init(project: project, key: publishableKey, store: SessionKeychain(project: project),
                      now: { Date() }, send: CaregiverSupabaseTransport.sender())
    }
    #endif

    init(project: String, key: String, store: any SessionStore, now: @escaping @Sendable () -> Date,
         send: @escaping CaregiverSupabaseTransport.Send) throws {
        api = try .init(project: project, key: key, send: send)
        self.store = store
        self.now = now
    }

    private func stored() throws -> Credentials? {
        guard let data = try store.read() else { return nil }
        guard let session = try? JSONDecoder().decode(Credentials.self, from: data),
              !session.access.isEmpty, !session.refresh.isEmpty else { throw CaregiverSessionFailure.storage }
        return session
    }

    public func savedAccount() throws -> UUID? { try stored()?.account }

    public func signIn(email: String, password: String) async throws {
        guard !signingIn, try stored() == nil else { throw CaregiverSessionFailure.alreadySignedIn }
        guard !password.isEmpty else { throw CaregiverSyncFailure.invalidChange }
        signingIn = true
        defer { signingIn = false }
        let epoch = generation
        let response: Response = try await api.post("/auth/v1/token?grant_type=password",
            ["email": email, "password": password], token: nil)
        let session = try response.credentials(at: now())
        do {
            guard generation == epoch else { throw CaregiverSessionFailure.signedOut }
            try Task.checkCancellation()
            try store.save(JSONEncoder().encode(session))
        } catch {
            let transport = client(session)
            Task { try? await transport.signOut() }
            throw error
        }
    }

    private func client(_ session: Credentials) -> CaregiverSupabaseTransport {
        CaregiverSupabaseTransport(account: session.account, api: api, token: session.access)
    }

    public func signOut() async throws {
        let previous = try? stored()
        try store.clear()
        generation = UUID()
        refreshing?.cancel()
        refreshing = nil
        if let previous {
            do { try await client(previous).signOut() }
            catch { throw CaregiverSessionFailure.remoteLogout }
        }
    }

    private func renew(_ old: Credentials, epoch: UUID) async throws -> Credentials {
        guard epoch == generation else { throw CaregiverSessionFailure.signedOut }
        if let refreshing { return try await refreshing.value }
        guard let current = try stored() else { throw CaregiverSessionFailure.signedOut }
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
        } catch CaregiverSyncFailure.forbidden {
            guard generation == epoch else { throw CaregiverSessionFailure.signedOut }
            try store.clear()
            generation = UUID()
            refreshing = nil
            throw CaregiverSessionFailure.signedOut
        }
        let next = try response.credentials(at: now())
        guard next.account == old.account else { throw CaregiverSyncFailure.wrongScope }
        guard generation == epoch else {
            let transport = client(next)
            Task { try? await transport.signOut() }
            throw CaregiverSessionFailure.signedOut
        }
        try store.save(JSONEncoder().encode(next))
        return next
    }

    private func perform<T: Sendable>(_ account: UUID? = nil,
        _ operation: @Sendable (CaregiverSupabaseTransport) async throws -> T) async throws -> T {
        guard var session = try stored() else { throw CaregiverSessionFailure.signedOut }
        if let account, account != session.account { throw CaregiverSyncFailure.wrongScope }
        let epoch = generation
        let needsRefresh = refreshing != nil || session.expiry.timeIntervalSince(now()) <= 60
        if needsRefresh { session = try await renew(session, epoch: epoch) }
        guard epoch == generation else { throw CaregiverSessionFailure.signedOut }
        let result: T
        do { result = try await operation(client(session)) }
        catch CaregiverSupabaseTransport.SessionError.unauthorized where !needsRefresh {
            let next = try await renew(session, epoch: epoch)
            guard epoch == generation else { throw CaregiverSessionFailure.signedOut }
            result = try await operation(client(next))
        }
        guard epoch == generation else { throw CaregiverSessionFailure.signedOut }
        return result
    }

    public func profiles() async throws -> [CaregiverSupabaseTransport.Profile] {
        try await perform { try await $0.profiles() }
    }

    public func snapshot(scope: CaregiverScope) async throws -> [UUID: CaregiverVersion] {
        try await perform(scope.account) { try await $0.snapshot(scope: scope) }
    }

    public func apply(_ mutation: CaregiverMutation, scope: CaregiverScope) async throws {
        try await perform(scope.account) { try await $0.apply(mutation, scope: scope) }
    }
}


extension CaregiverSupabaseSession {
    func register(email: String, password: String) async throws {
        guard try stored() == nil, !password.isEmpty else { throw CaregiverSyncFailure.invalidChange }
        _ = try await api.request("/auth/v1/signup", ["email":email,"password":password], token:nil)
    }

    func create(_ id: UUID) async throws -> UUID { try await perform { try await $0.createProfile(id) } }
    func invitations() async throws -> [CaregiverSupabaseTransport.Invitation] { try await perform { try await $0.invitations() } }
    func accept(_ token: UUID) async throws -> UUID { try await perform { try await $0.accept(token) } }
    func members(_ id: UUID) async throws -> [CaregiverSupabaseTransport.Member] { try await perform { try await $0.members(id) } }
    func invite(_ id: UUID, _ recipient: UUID) async throws { _ = try await perform { try await $0.invite(id, recipient: recipient) } }
    func revoke(_ id: UUID, _ recipient: UUID) async throws { try await perform { try await $0.removeParent(id, parent: recipient) } }
}
#endif

#if DEBUG
struct CaregiverRegistration: Encodable, Equatable, Sendable {
    let p_installation: UUID
    let p_token: String
    let p_profile: UUID
    let p_membership: UUID?
    let p_zone: String
    let p_start: Int?
    let p_end: Int?

    // PostgREST requires explicit nulls for the owner and disabled Quiet Hours.
    enum CodingKeys: String, CodingKey { case p_installation, p_token, p_profile, p_membership, p_zone, p_start, p_end }
    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(p_installation, forKey: .p_installation)
        try fields.encode(p_token, forKey: .p_token)
        try fields.encode(p_profile, forKey: .p_profile)
        try fields.encode(p_membership, forKey: .p_membership)
        try fields.encode(p_zone, forKey: .p_zone)
        try fields.encode(p_start, forKey: .p_start)
        try fields.encode(p_end, forKey: .p_end)
    }
}

extension CaregiverSupabaseTransport {
    func registerPush(_ settings: CaregiverRegistration) async throws {
        _ = try await api.request("/rest/v1/rpc/sc_register_push", settings, token: token)
    }

    func removePush(_ installation: UUID) async throws {
        _ = try await api.request("/rest/v1/rpc/sc_unregister_push", ["p_installation": installation], token: token)
    }
}

extension CaregiverSupabaseSession {
    func pushReady() async throws -> Bool {
        guard let url = URL(string: api.host + "/functions/v1/caregiver-push") else { throw CaregiverSyncFailure.invalidChange }
        let (_, status) = try await api.send(URLRequest(url: url))
        return status == 204
    }

    func registerPush(_ settings: CaregiverRegistration, account: UUID) async throws {
        try await perform(account) { try await $0.registerPush(settings) }
    }

    func removePush(_ installation: UUID) async throws {
        try await perform { try await $0.removePush(installation) }
    }
}
#endif
