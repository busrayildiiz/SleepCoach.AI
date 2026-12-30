#if DEBUG
import SwiftUI
import UserNotifications

@MainActor
struct FamilySharingView: View {
    @ObservedObject private var push = CaregiverPush.shared
    @ObservedObject private var family = FamilySharing.shared
    @ObservedObject private var reminders = SmartReminders.shared
    @AppStorage("familyDevAlerts") private var alerts = false
    @State private var email = ""
    @State private var password = ""
    @State private var recipient = ""
    @State private var confirmLogout = false
    @State private var removal: UUID?

    var body: some View {
        Form {
            Section {
                Text("Test family · Development only").font(.headline)
                Text("Use synthetic data only. Both parents use separate test accounts. Shared logs sync while this app is open. Personal logs, photos and coaching stay separate.")
                    .font(.footnote)
                if !family.status.isEmpty { Text(family.status).foregroundStyle(.secondary) }
            }
            if let account = family.account {
                Section("My test account") {
                    Text(account.uuidString).font(.caption.monospaced()).textSelection(.enabled)
                    Button("Copy account ID") { UIPasteboard.general.string = account.uuidString }
                    Button("Refresh") { family.run(.refresh) }
                    Button("Sign Out", role: .destructive) { confirmLogout = true }
                }
                profiles
                if let selected = family.selected, let replica = family.replica {
                    if selected.membership == nil { sharing }
                    Section("Caregiver Update") {
                        Toggle("Silent updates", isOn: $alerts)
                            .onChange(of: alerts) { value in
                                if value { SmartReminders.shared.refreshPermission(request: true) }
                                else { SmartReminders.shared.clearFamilyAlerts() }
                            }
                        if alerts {
                            Text(push.status).font(.footnote).foregroundStyle(.secondary)
                            if !push.remoteActive {
                                Button("Retry Push Setup") { push.refresh(force: true) }
                            }
                        }
                        if alerts && reminders.authorization == .denied {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                                Link("Allow Notifications in Settings", destination: url)
                            }
                        }
                        Text("When another parent starts or ends sleep on the selected profile. Quiet Hours apply.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    sleepLog(replica)
                }
            } else {
                Section("Separate test accounts") {
                    TextField("Test email", text: $email)
                        .textInputAutocapitalization(.never).keyboardType(.emailAddress).autocorrectionDisabled()
                    SecureField("Password", text: $password)
                    Button("Sign In") { family.run(.login(email, password)); password = "" }
                        .disabled(email.isEmpty || password.isEmpty)
                    Button("Create Test Account") { family.run(.register(email, password)); password = "" }
                        .disabled(email.isEmpty || password.isEmpty)
                }
            }
        }
        .navigationTitle("Caregiver Update")
        .disabled(family.busy)
        .onAppear { family.show(true) }
        .onDisappear { family.show(false); password = "" }
        .confirmationDialog("Remove local test copies and unsent changes? Shared records stay on the server.",
                            isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { family.run(.logout) }
        }
        .confirmationDialog("Revoke this invitation or parent’s access?", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), titleVisibility: .visible, presenting: removal) { id in
            Button("Revoke", role: .destructive) { family.run(.remove(id)) }
        }
    }

    private var profiles: some View {
        Section("Shared profiles") {
            ForEach(family.invitations, id: \.token) { invitation in
                Text("Invitation from \(invitation.sender.uuidString)").font(.caption)
                Button("Accept Invitation") { family.run(.accept(invitation.token)) }
            }
            ForEach(family.profiles, id: \.profile) { scope in
                Button { family.run(.select(scope.profile)) } label: {
                    HStack {
                        Text(scope.membership == nil ? "Owner" : "Parent")
                        Text(scope.profile.uuidString.prefix(8)).font(.caption.monospaced())
                        if family.selected == scope { Image(systemName: "checkmark") }
                    }
                }
            }
            Button("Create Shared Test Profile") { family.run(.create) }
        }
    }

    private var sharing: some View {
        Section("Parent access") {
            TextField("Other parent’s account ID", text: $recipient)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Invite Parent") {
                if let id = UUID(uuidString: recipient) { family.run(.invite(id)); recipient = "" }
            }.disabled(UUID(uuidString: recipient) == nil || UUID(uuidString: recipient) == family.account)
            ForEach(family.members, id: \.account_id) { member in
                if member.account_id != family.account {
                    Text(member.account_id.uuidString).font(.caption.monospaced())
                    Button(member.pending ? "Cancel Invitation" : "Remove Parent", role: .destructive) {
                        removal = member.account_id
                    }
                }
            }
        }
    }

    private func sleepLog(_ replica: CaregiverReplica) -> some View {
        Section("Shared sleep log · \(replica.pendingCount) pending") {
            if !replica.records.values.contains(where: { $0.isOngoing == true }) {
                Button("Start Nap") { family.run(.start(.nap)) }
                Button("Start Night Sleep") { family.run(.start(.nightSleep)) }
            }
            ForEach(replica.records.keys.sorted { replica.records[$0]!.time > replica.records[$1]!.time }, id: \.self) { key in
                if let record = replica.records[key] {
                    VStack(alignment: .leading) {
                        Text(record.kind.rawValue).font(.headline)
                        Text(record.time, style: .date)
                        Text(record.time, style: .time)
                        if let end = record.endDate { Text("Ended \(end.formatted())") }
                    }
                    if replica.conflicts.contains(key) {
                        let remote = replica.serverVersions[key]?.value
                        Text(remote.map { $0.isOngoing == true ? "Server · In progress" : "Server · \($0.duration ?? 0) min" } ?? "Deleted on server")
                        Button("Keep Server Version") { family.run(.resolve(key, .server)) }
                        if remote != nil { Button("Keep My Version") { family.run(.resolve(key, .local)) } }
                    } else if record.isOngoing == true {
                        Button("End Sleep") { family.run(.finish(key)) }
                    }
                }
            }
        }
    }
}
#endif
