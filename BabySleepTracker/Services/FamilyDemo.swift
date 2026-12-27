#if DEBUG
import Foundation

/// Isolated in-memory simulation. No account credentials or local vault access.
struct FamilyDemo {
    enum Account: String, CaseIterable, Hashable {
        case first = "Parent A", second = "Parent B", guest = "Parent C"
    }

    struct Profile: Identifiable {
        let id = UUID()
        let label: String
        let owner: Account
        fileprivate var parents: Set<Account> = []
        fileprivate var events: [Event] = []
    }

    struct Event: Identifiable {
        enum Kind: String { case nap = "Nap started", wake = "Morning wake" }
        let id = UUID()
        let kind: Kind
        let time: Date
    }

    struct Invite: Identifiable {
        let id = UUID()
        let profileID: UUID
        let sender: Account
        let recipient: Account
        let expires: Date
    }

    private var profiles: [Profile] = []
    private var invites: [Invite] = []
    private(set) var account: Account?
    private(set) var selectedID: UUID?

    var accessible: [Profile] {
        guard let account else { return [] }
        return profiles.filter { $0.owner == account || $0.parents.contains(account) }
    }

    var selected: Profile? { accessible.first { $0.id == selectedID } }
    var records: [Event] { selected?.events ?? [] }
    var isOwner: Bool { account != nil && selected?.owner == account }

    mutating func signIn(as user: Account?) {
        selectedID = nil
        account = user
    }

    mutating func createProfile() {
        guard let account else { return }
        let number = profiles.filter { $0.owner == account }.count + 1
        let baby = Profile(label: "Baby \(number) · \(account.rawValue)", owner: account)
        profiles.append(baby)
        selectedID = baby.id
    }

    mutating func select(_ id: UUID) {
        selectedID = accessible.first { $0.id == id }?.id
    }

    func incoming(at now: Date) -> [Invite] {
        invites.filter { $0.recipient == account && $0.expires > now }
    }

    enum Access { case member, pending, none }

    func access(for user: Account, at now: Date) -> Access {
        guard isOwner, let baby = selected else { return .none }
        if baby.parents.contains(user) || baby.owner == user { return .member }
        return invites.contains {
            $0.profileID == baby.id && $0.recipient == user && $0.expires > now
        } ? .pending : .none
    }

    mutating func invite(_ user: Account, at now: Date) {
        guard isOwner, let baby = selected, user != baby.owner,
              !baby.parents.contains(user) else { return }
        invites.removeAll { $0.profileID == baby.id && $0.recipient == user }
        invites.append(Invite(profileID: baby.id, sender: baby.owner, recipient: user,
                              expires: now.addingTimeInterval(86_400)))
    }

    @discardableResult
    mutating func accept(_ id: UUID, at now: Date) -> Bool {
        guard let invitation = incoming(at: now).first(where: { $0.id == id }),
              let index = profiles.firstIndex(where: { $0.id == invitation.profileID }) else { return false }
        invites.removeAll { $0.id == id }
        profiles[index].parents.insert(invitation.recipient)
        selectedID = invitation.profileID
        return true
    }

    mutating func revoke(_ user: Account) {
        guard isOwner, account != user, let index = profiles.firstIndex(where: { $0.id == selectedID })
        else { return }
        let id = profiles[index].id
        invites.removeAll { $0.profileID == id && $0.recipient == user }
        profiles[index].parents.remove(user)
    }

    mutating func add(_ kind: Event.Kind, at time: Date) {
        guard let baby = selected, let index = profiles.firstIndex(where: { $0.id == baby.id }) else { return }
        profiles[index].events.insert(Event(kind: kind, time: time), at: 0)
    }
}
#endif
