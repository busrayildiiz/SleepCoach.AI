import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One short-lived session for the development project. No disk cache or refresh token storage.
public final class SupabaseTransport: Transport, Sendable {
    public enum SessionError: Error { case unauthorized }

    public struct Profile: Decodable, Sendable {
        public let id: UUID
        public let isOwner: Bool
        public let membership: UUID?
        enum CodingKeys: String, CodingKey {
            case id = "profile_id"
            case membership = "membership_id"
            case isOwner = "is_owner"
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
                              password: String) async throws -> SupabaseTransport {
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
            guard let http = response as? HTTPURLResponse else { throw SyncFailure.unavailable }
            return (data, http.statusCode)
        }
    }

    static func signIn(project: String, publishableKey: String, email: String,
                       password: String, send: @escaping Send) async throws -> SupabaseTransport {
        guard !password.isEmpty else { throw SyncFailure.invalidChange }
        let api = try API(project: project, key: publishableKey, send: send)
        struct Login: Decodable {
            struct User: Decodable { let id: UUID }
            let user: User
            let access_token: String
        }
        let login: Login = try await api.post("/auth/v1/token?grant_type=password",
                                             ["email": email, "password": password], token: nil)
        guard !login.access_token.isEmpty else { throw SyncFailure.forbidden }
        return SupabaseTransport(account: login.user.id, api: api, token: login.access_token)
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

    public func apply(_ mutation: Mutation, scope: Scope) async throws {
        guard account == scope.account else { throw SyncFailure.wrongScope }
        guard (0..<(Int.max - 1)).contains(mutation.baseRevision) else { throw SyncFailure.invalidChange }
        struct Payload: Encodable {
            let p_profile, p_operation, p_record: UUID
            let p_membership: UUID?
            let p_base: Int
            // Explicit JSON null is required for deletions. Synthesized Optional omits the key.
            let p_value: Value
            struct Value: Encodable {
                let observation: Observation?
                func encode(to encoder: Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(observation)
                }
            }
        }
        let body = Payload(p_profile: scope.profile, p_operation: mutation.operationID,
                           p_record: mutation.recordID, p_membership: scope.membership,
                           p_base: mutation.baseRevision,
                           p_value: .init(observation: mutation.value))
        let revision: Int = try await api.post("/rest/v1/rpc/sc_apply", body, token: token)
        guard revision == mutation.baseRevision + 1 else { throw SyncFailure.unavailable }
    }

    public func snapshot(scope: Scope) async throws -> [UUID: Version] {
        guard account == scope.account else { throw SyncFailure.wrongScope }
        struct Row: Decodable {
            let revision: Int
            let value: Observation?
            enum Key: String, CodingKey { case revision, value }
            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: Key.self)
                revision = try fields.decode(Int.self, forKey: .revision)
                value = try fields.decode(Observation?.self, forKey: .value)
            }
        }
        let rows: [String: Row] = try await api.post("/rest/v1/rpc/sc_snapshot",
                                                    ["p_profile": scope.profile], token: token)
        var versions: [UUID: Version] = [:]
        for (key, row) in rows {
            guard let id = UUID(uuidString: key), versions[id] == nil,
                  row.revision > 0, row.revision < Int.max else { throw SyncFailure.unavailable }
            versions[id] = Version(revision: row.revision, value: row.value)
        }
        return versions
    }

    struct API: Sendable {
        init(project: String, key: String, send: @escaping Send) throws {
            guard project.range(of: #"^[a-z0-9]{20}\z"#, options: .regularExpression) != nil,
                  key.range(of: #"^sb_publishable_[A-Za-z0-9_-]+\z"#, options: .regularExpression) != nil
            else { throw SyncFailure.invalidChange }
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
                throw SyncFailure.unavailable
            }
            return value
        }

        func request<Body: Encodable>(_ path: String, _ body: Body, token: String?) async throws -> Data {
            guard let url = URL(string: host + path) else { throw SyncFailure.invalidChange }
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
                throw SyncFailure.unavailable
            }
            let (data, status) = response
            if status == 200 || status == 204 { return data }
            let code = (try? JSONDecoder().decode(ErrorCode.self, from: data))?.code
            switch status {
            case 403 where code == "42501": throw SyncFailure.forbidden
            case 401: throw SessionError.unauthorized
            case 403: throw SyncFailure.unavailable
            case 400 where path.hasSuffix("grant_type=refresh_token"):
                if let code, ["refresh_token_not_found", "refresh_token_already_used", "session_not_found", "invalid_grant"].contains(code) {
                    throw SyncFailure.forbidden
                }
                throw SyncFailure.unavailable
            case 400 where token == nil: throw SyncFailure.forbidden
            case 409 where code == "PT409": throw SyncFailure.conflict
            case 400 where code == "22023": throw SyncFailure.invalidChange
            default: throw SyncFailure.unavailable
            }
        }
    }
}

#if DEBUG
extension SupabaseTransport {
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
        guard created == id else { throw SyncFailure.wrongScope }
        return created
    }

    func members(_ id: UUID) async throws -> [Member] {
        try await api.post("/rest/v1/rpc/sc_members", ["p_profile": id], token: token)
    }

    func invite(_ id: UUID, recipient: UUID) async throws -> UUID {
        guard recipient != account else { throw SyncFailure.invalidChange }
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
        guard parent != account else { throw SyncFailure.invalidChange }
        _ = try await api.request("/rest/v1/rpc/sc_remove_parent",
                                  ["p_profile": id, "p_account": parent], token: token)
    }
}
#endif
