#if DEBUG
import Foundation

/// Read only the SQL test fixture. Never open an app checkpoint or send a mutation.
public enum DevelopmentCheck {
    public enum Account: String, CaseIterable, Sendable {
        case mother = "anne@example.com"
        case father = "baba@example.com"
        case outsider = "yabanci@example.com"
    }
    public enum Failure: Error { case unexpectedAccess, unexpectedRecord, logout }

    public static func run(project: String, key: String, account: Account, password: String) async throws {
        let client = try await SupabaseTransport.signIn(project: project, publishableKey: key,
                                                        email: account.rawValue, password: password)
        try await verifyAndClose(client, account: account)
    }

    static func verifyAndClose(_ client: SupabaseTransport, account: Account) async throws {
        let result: Result<Void, Error>
        do {
            try await verify(client, account: account)
            result = .success(())
        } catch { result = .failure(error) }
        // Even if the sheet disappeared, try to revoke just this session.
        do { try await Task { try await client.signOut() }.value }
        catch { throw Failure.logout }
        try result.get()
    }

    private static func verify(_ client: SupabaseTransport, account: Account) async throws {
        guard let profile = UUID(uuidString: "aaaaaaaa-1111-4111-8111-111111111111"),
              let record = UUID(uuidString: "cccccccc-3333-4333-8333-333333333333") else {
            throw Failure.unexpectedRecord
        }
        let scope = Scope(account: client.account, profile: profile)
        let membership = try await client.profiles().first { $0.id == profile }
        if account == .outsider {
            guard membership == nil else { throw Failure.unexpectedAccess }
            do {
                _ = try await client.snapshot(scope: scope)
                throw Failure.unexpectedAccess
            } catch SyncFailure.forbidden { return }
        }
        guard membership?.isOwner == (account == .mother) else { throw Failure.unexpectedAccess }
        let versions = try await client.snapshot(scope: scope)
        let nap = Observation(kind: .nap, time: Date(timeIntervalSinceReferenceDate: 810000000),
                              duration: 75, endDate: Date(timeIntervalSinceReferenceDate: 810004500),
                              isOngoing: false)
        guard versions[record] == Version(revision: 3, value: nap) else { throw Failure.unexpectedRecord }
    }
}
#endif
