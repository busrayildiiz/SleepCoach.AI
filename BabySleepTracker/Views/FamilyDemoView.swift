#if DEBUG
import SwiftUI

struct FamilyDemoView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var demo: FamilyDemo
    @State private var unavailable = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("Sample data only", systemImage: "lock.shield")
                        .font(.headline)
                    Text("Create a baby as Parent A, invite Parent B, then switch accounts to accept. Nothing is uploaded or saved to your baby’s history.")
                        .font(.subheadline).foregroundStyle(HomeColor.muted)
                }
                .listRowBackground(HomeColor.coach)
                Section("Demo account") {
                    ForEach(FamilyDemo.Account.allCases, id: \.self) { user in
                        Button { demo.signIn(as: user) } label: {
                            Label(user.rawValue, systemImage: demo.account == user
                                  ? "checkmark.circle.fill" : "person.circle")
                        }.disabled(demo.account == user)
                    }
                    if demo.account != nil {
                        Button("Sign out") { demo.signIn(as: nil) }
                    }
                }
                .listRowBackground(HomeColor.card)
                if let account = demo.account {
                    if !demo.incoming(at: Date()).isEmpty {
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            invitations(at: context.date)
                        }
                    }
                    Section("Baby profiles") {
                        ForEach(demo.accessible) { baby in
                            Button { demo.select(baby.id) } label: {
                                Label(baby.label, systemImage: demo.selectedID == baby.id
                                      ? "checkmark.circle.fill" : "circle")
                            }
                        }
                        Button("Create sample baby") { demo.createProfile() }
                    }
                    .listRowBackground(HomeColor.card)
                    if let baby = demo.selected {
                        Section(baby.label) {
                            Text(demo.isOwner ? "You own this profile" : "Shared with you")
                            Button("Add sample nap") { demo.add(.nap, at: Date()) }
                            Button("Add sample morning wake") { demo.add(.wake, at: Date()) }
                            if demo.records.isEmpty { Text("No records yet").foregroundStyle(HomeColor.muted) }
                            ForEach(demo.records) { event in
                                LabeledContent(event.kind.rawValue) {
                                    Text(event.time, format: .dateTime.month().day().hour().minute())
                                }
                            }
                        }
                        .listRowBackground(HomeColor.card)
                        if demo.isOwner {
                            Section("Manage access") {
                                ForEach(FamilyDemo.Account.allCases.filter { $0 != account }, id: \.self) { user in
                                    accessButton(user)
                                }
                                Text("Invitations expire after 24 hours. Removing access keeps shared records.")
                                    .font(.footnote).foregroundStyle(HomeColor.muted)
                            }
                            .listRowBackground(HomeColor.card)
                        }
                    }
                }
                Section {
                    Button("Reset demo", role: .destructive) { demo = FamilyDemo() }
                } footer: {
                    Text("Demo accounts and records exist only in memory.")
                }
                .listRowBackground(HomeColor.card)
            }
            .scrollContentBackground(.hidden)
            .background(HomeColor.stage.ignoresSafeArea())
            .toolbarBackground(HomeColor.stage, for: .navigationBar)
            .tint(HomeColor.accent)
            .navigationTitle("Family sharing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .alert("Invitation unavailable", isPresented: $unavailable) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    @ViewBuilder
    private func invitations(at now: Date) -> some View {
        let incoming = demo.incoming(at: now)
        if !incoming.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(incoming) { invite in
                    Button {
                        unavailable = !demo.accept(invite.id, at: Date())
                    } label: {
                        VStack(alignment: .leading) {
                            Text("Accept invite from \(invite.sender.rawValue)")
                            Text("Profile \(String(invite.profileID.uuidString.prefix(6)))").font(.caption)
                            Text("Expires \(invite.expires.formatted())").font(.caption)
                        }
                    }.buttonStyle(.borderless)
                }
            }
        }
    }

    @ViewBuilder
    private func accessButton(_ user: FamilyDemo.Account) -> some View {
        switch demo.access(for: user, at: Date()) {
        case .none:
            Button("Invite \(user.rawValue)") { demo.invite(user, at: Date()) }
        case .pending:
            Button("Cancel invite to \(user.rawValue)", role: .destructive) { demo.revoke(user) }
        case .member:
            Button("Remove \(user.rawValue)", role: .destructive) { demo.revoke(user) }
        }
    }
}
#endif
