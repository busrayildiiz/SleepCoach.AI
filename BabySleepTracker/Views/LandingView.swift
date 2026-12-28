import SwiftUI

struct LandingView: View {
    @Binding var authState: AuthState

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 24) {
                    Spacer(minLength: 8)
                    AppArt.night.image(size: min(166, proxy.size.width * 0.43))
                    VStack(spacing: 9) {
                        Text("SleepCoach.AI")
                            .homeFont(32, weight: .bold, relativeTo: .largeTitle)
                            .foregroundStyle(HomeColor.heading)
                            .accessibilityAddTraits(.isHeader)
                        Text("Understand your baby's sleep.")
                            .homeFont(16).foregroundStyle(HomeColor.muted)
                    }
                    Spacer(minLength: 8)
                    VStack(spacing: 16) {
                        Text("Create a local profile to start tracking sleep.")
                            .homeFont(17, weight: .semibold, relativeTo: .headline)
                            .foregroundStyle(HomeColor.heading)
                        Button { authState = .creatingAccount } label: {
                            Label("Create a Profile", systemImage: "person.crop.circle.badge.plus")
                        }
                        .buttonStyle(HomeActionStyle(primary: true, minHeight: 52))
                        .accessibilityIdentifier("profile.create")
                        Label("No email or password required.", systemImage: "lock.shield")
                            .homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
                    }
                    .padding(20)
                    .modifier(HomeCardSurface())
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520, minHeight: max(0, proxy.size.height - 48))
                .padding(.horizontal, 16)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
            .background(HomeColor.stage.ignoresSafeArea())
        }
    }
}
