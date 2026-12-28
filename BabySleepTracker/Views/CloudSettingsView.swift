import SwiftUI

/// Only the local inventory is available for a real profile. The developer
/// accounts and their sync queues must never be a destination for this data.
@MainActor
struct CloudSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var generation = SecureDataStore.shared.generation
    @State private var review: Review = .idle

    private enum Review {
        case idle
        case ready(CloudMigrationPreview)
        case unavailable(String)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    localStatus
                    scopeCard
                    SettingsSection("CLOUD ACCESS") {
                        detail("Transfer permission", icon: "lock.shield",
                               text: "Off. Sync needs a verified account, access to this profile and your permission. Cloud AI coaching has a separate permission.")
                            .accessibilityIdentifier("cloud.permission")
                        SettingsDivider()
                        detail("Family sharing", icon: "person.2",
                               text: "This profile is local. You can’t invite or manage other caregivers yet.")
                        SettingsDivider()
                        detail("Restore on a new device", icon: "arrow.down.circle",
                               text: "SleepCoach can’t restore these records from the cloud. Keep them on this device until you’ve checked your new one.")
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 16)
            }
            .accessibilityIdentifier("cloud.scroll")
            .background(HomeColor.stage.ignoresSafeArea())
            .toolbarBackground(HomeColor.stage, for: .navigationBar)
            .navigationTitle("Cloud & Family")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("cloud.done")
                }
            }
        }
        .tint(HomeColor.accent)
        .privacySensitive()
        .onReceive(NotificationCenter.default.publisher(for: .secureDataStoreDidChange)
            .receive(on: RunLoop.main)) { _ in
            let store = SecureDataStore.shared
            if store.generation != generation || !store.isAvailable {
                review = .idle
                dismiss()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .sleepRecordsDidChange)
            .receive(on: RunLoop.main)) { _ in review = .idle }
        .onReceive(NotificationCenter.default.publisher(for: .dailyWakeRecordsDidChange)
            .receive(on: RunLoop.main)) { _ in review = .idle }
    }

    private var localStatus: some View {
        HStack(spacing: 12) {
            SettingsArt.nap.image(size: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text("This device only")
                    .homeFont(18, weight: .bold, relativeTo: .headline)
                    .foregroundStyle(HomeColor.heading)
                    .accessibilityAddTraits(.isHeader)
                Text("No cloud account is connected. SleepCoach sync is unavailable in this version.")
                    .homeFont(14, relativeTo: .subheadline)
                    .foregroundStyle(HomeColor.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .modifier(HomeCardSurface())
    }

    private var scopeCard: some View {
        SettingsSection("LOCAL RECORDS", art: .overview) {
            VStack(alignment: .leading, spacing: 12) {
                switch review {
                case .idle:
                    Text("Count sleep sessions, awake breaks and morning wakes. Your first review creates a private profile ID on this device.")
                case .ready(let summary):
                    VStack(spacing: 10) {
                        count("Sleep sessions", summary.sleepSessionCount, id: "cloud.sessions")
                        count("Awake breaks", summary.awakeBreakCount, id: "cloud.breaks")
                        count("Morning wakes", summary.morningWakeCount, id: "cloud.wakes")
                    }
                    .padding(12)
                    .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 14))
                case .unavailable(let reason):
                    Label(reason, systemImage: "exclamationmark.circle")
                        .foregroundStyle(HomeColor.warm)
                        .accessibilityIdentifier("cloud.reviewFailure")
                }
                Text("Photos, profile details, daily check-ins, plans and AI messages are excluded. Nothing is uploaded.")
                    .homeFont(13, relativeTo: .footnote)
                    .foregroundStyle(HomeColor.muted)
                Button(action: reviewLocally) {
                    Text(reviewTitle)
                }
                .buttonStyle(HomeActionStyle(primary: true, minHeight: 48))
                .accessibilityIdentifier("cloud.review")
            }
            .homeFont(14, relativeTo: .subheadline)
            .foregroundStyle(HomeColor.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 8)
        }
    }

    private var reviewTitle: LocalizedStringKey {
        switch review {
        case .idle: return "Review local records"
        case .ready: return "Refresh counts"
        case .unavailable: return "Try again"
        }
    }

    private func count(_ title: LocalizedStringKey, _ value: Int, id: String) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
            Text(value.formatted())
                .homeFont(16, weight: .bold)
                .monospacedDigit()
                .foregroundStyle(HomeColor.accent)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(value.formatted()))
        .accessibilityIdentifier(id)
    }

    private func detail(_ title: LocalizedStringKey, icon: String, text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 9) {
            SettingsSymbol(name: icon)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .homeFont(15, weight: .semibold, relativeTo: .subheadline)
                    .foregroundStyle(HomeColor.heading)
                Text(text)
                    .homeFont(13, relativeTo: .footnote)
                    .foregroundStyle(HomeColor.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func reviewLocally() {
        do {
            guard let summary = try SecureDataStore.shared.prepareCloudMigration(.reviewLocally(generation: generation))
            else { return }
            review = .ready(summary)
        } catch CloudMigrationPreview.Failure.pendingObservation {
            review = .unavailable("Finish the pending wake correction, then try again.")
        } catch CloudMigrationPreview.Failure.incompleteProfile {
            review = .unavailable("Complete this profile before reviewing records.")
        } catch SecureStorageFailure.staleOperation {
            review = .idle
            dismiss()
        } catch SecureStorageFailure.corruptData {
            review = .unavailable("Some records could not be read or have duplicate IDs. No records were changed.")
        } catch {
            review = .unavailable("Secure storage is unavailable. Unlock this device and try again.")
        }
    }
}
