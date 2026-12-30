#if DEBUG
import SwiftUI

@MainActor
final class FamilySharing: ObservableObject {
    static let shared = FamilySharing()
    // Public client configuration is restricted to the development target.
    let session = try? CaregiverSupabaseSession(project: "hdhjnkyqazwspuxodaku",
                                              publishableKey: "sb_publishable_ei7t8-yzsUJ3pCqnGPp74Q_t6_hryhW")
    private let vault = SecureDataStore.shared
    @Published private(set) var account: UUID?
    @Published private(set) var profiles: [CaregiverScope] = []
    @Published private(set) var selected: CaregiverScope?
    @Published private(set) var replica: CaregiverReplica?
    @Published private(set) var invitations: [CaregiverSupabaseTransport.Invitation] = []
    @Published private(set) var members: [CaregiverSupabaseTransport.Member] = []
    @Published private(set) var busy = false
    @Published private(set) var status = ""
    private var operation: Task<Void, Never>?
    private var epoch = UUID()
    private var panelVisible = false

    enum Action {
        case refresh, login(String, String), register(String, String), logout, create, select(UUID)
        case invite(UUID), accept(UUID), remove(UUID)
        case start(CaregiverObservation.Kind), finish(UUID), resolve(UUID, CaregiverReplica.Choice)
    }

    func close() {
        epoch = UUID()
        operation?.cancel()
        operation = nil
        account = nil
        profiles = []
        selected = nil
        replica = nil
        members = []
        invitations = []
        status = ""
        busy = false
    }

    func eraseSession() {
        close()
        Task {
            await CaregiverPush.shared.finishRemoval()
            try? await session?.signOut()
        }
    }

    func monitor() async {
        while !Task.isCancelled {
            if vault.isAvailable, vault.bool(forKey: "profileSetupComplete_v1"),
               account == nil || selected != nil || panelVisible {
                run(.refresh)
            }
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
        }
    }

    func show(_ value: Bool) {
        panelVisible = value
        if value { run(.refresh) }
    }

    func run(_ action: Action) {
        guard !busy, vault.isAvailable, let session else { return }
        busy = true
        let current = epoch
        let generation = vault.generation
        operation = Task {
            defer { if current == epoch { busy = false } }
            do {
                try await perform(action, session, generation)
            } catch {
                guard current == epoch, generation == vault.generation else { return }
                if case CaregiverSessionFailure.signedOut = error {
                    SmartReminders.shared.clearFamilyAlerts()
                    close()
                    status = "Sign in again to continue."
                } else if case CaregiverSyncFailure.forbidden = error {
                    members = []
                    status = "Access denied. Check your account and profile permissions."
                } else {
                    status = replica?.pendingCount ?? 0 > 0
                        ? "Saved on this device. Sync will retry when connected."
                        : "Couldn’t complete that request. Check your connection or account and try again."
                }
            }
        }
    }

    private func perform(_ action: Action, _ session: CaregiverSupabaseSession, _ generation: UUID) async throws {
        func check() throws {
            try Task.checkCancellation()
            guard vault.generation == generation, vault.isAvailable else { throw CaregiverSyncFailure.unavailable }
        }
        try check()
        var target = selected?.profile
        switch action {
        case .register(let email, let password):
            try await session.register(email: email, password: password)
            try check()
            status = "Check your test email for confirmation, then sign in."
            return
        case .login(let email, let password):
            try await session.signIn(email: email, password: password)
        case .logout:
            SmartReminders.shared.clearFamilyAlerts()
            try FamilyCheckpoint.reconcile(vault, allowed: [], selected: nil, generation: generation)
            await CaregiverPush.shared.finishRemoval()
            do { try await session.signOut() }
            catch CaregiverSessionFailure.remoteLogout { close(); status = "Signed out locally. Server logout couldn’t be confirmed."; return }
            close()
            return
        default: break
        }
        guard let id = try await session.savedAccount() else { return }
        try check()
        account = id
        if selected == nil, let data = vault.data(forKey: FamilyCheckpoint.selection) {
            let scope = try JSONDecoder().decode(CaregiverScope.self, from: data)
            if scope.account == id {
                profiles = try FamilyCheckpoint.scopes(vault).filter { $0.account == id }
                if profiles.contains(scope) { try load(scope, generation); target = scope.profile }
            }
        }

        switch action {
        case .create: target = try await session.create(UUID())
        case .accept(let token): target = try await session.accept(token)
        case .select(let profile): target = profile
        case .invite(let user):
            guard let target else { return }
            try await session.invite(target, user)
        case .remove(let user):
            guard let target else { return }
            try await session.revoke(target, user)
        case .start(let kind):
            guard var local = replica, !local.records.values.contains(where: { $0.isOngoing == true }) else { return }
            let now = Date()
            try local.write(CaregiverObservation(kind: kind, time: now, duration: 0, createdAt: now, isOngoing: true), id: UUID())
            replica = local
        case .finish(let key):
            guard var local = replica, let record = local.records[key], record.isOngoing == true else { return }
            let now = Date()
            guard now > record.time else { return }
            try local.write(CaregiverObservation(kind: record.kind, time: record.time,
                                        duration: Int(now.timeIntervalSince(record.time) / 60),
                                        endDate: now, createdAt: record.createdAt, isOngoing: false), id: key)
            replica = local
        case .resolve(let key, let choice):
            guard var local = replica else { return }
            try local.resolve(key, keeping: choice)
            replica = local
        default: break
        }

        let available = try await session.profiles()
        try check()
        let authorized = try available.map { profile -> CaregiverScope in
            guard profile.isOwner == (profile.membership == nil) else { throw CaregiverSyncFailure.wrongScope }
            return CaregiverScope(account: id, profile: profile.id, membership: profile.membership)
        }.sorted { $0.profile.uuidString < $1.profile.uuidString }
        let next = authorized.first { $0.profile == target }
        let revoked = selected.map { !authorized.contains($0) } ?? false
        try FamilyCheckpoint.reconcile(vault, allowed: authorized, selected: next, generation: generation)
        if revoked { SmartReminders.shared.clearFamilyAlerts() }
        profiles = authorized
        if selected != next || replica == nil {
            selected = nil
            members = []
            replica = nil
            if let next { try load(next, generation) }
        }
        CaregiverPush.shared.refresh()
        if var local = replica, next != nil {
            let initialized = local.hasBaseline
            let old = local.serverVersions
            do { try await local.sync(using: session) }
            catch CaregiverSyncFailure.forbidden {
                try check()
                replica = nil
                members = []
                SmartReminders.shared.clearFamilyAlerts()
                throw CaregiverSyncFailure.forbidden
            }
            try check()
            replica = local
            if initialized, !CaregiverPush.shared.remoteActive, let event = local.caregiverEvent(since: old, now: Date()) {
                SmartReminders.shared.caregiverUpdate(started: event == "started")
            }
        }
        status = revoked ? "Access changed. The previous local copy and queue were removed." :
            (replica?.conflicts.isEmpty == false ? "Choose which version to keep." : "Up to date")
        if panelVisible {
            let incoming = try await session.invitations()
            try check()
            invitations = incoming
            if let next, next.membership == nil {
                let list = try await session.members(next.profile)
                try check()
                members = list
            }
        }
    }

    private func load(_ scope: CaregiverScope, _ generation: UUID) throws {
        let storage = FamilyCheckpoint(vault: vault, scope: scope, generation: generation)
        replica = try CaregiverReplica(scope: scope, storage: storage)
        selected = scope
    }
}
#endif
