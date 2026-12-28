import SwiftUI

/// A safe destination for the historical login route. Remote authentication is
/// not implemented, so this view never collects or accepts credentials.
struct LogInView: View {
    @Binding var authState: AuthState

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    AppArt.nap.image(size: 86)
                    AppPageTitle("Your profile lives here")
                    Text("This version uses a local profile on this device. You don't need an email address or password to track sleep.")
                        .homeFont(15).foregroundStyle(HomeColor.muted)
                    Button("Create a Profile") { authState = .creatingAccount }
                        .buttonStyle(HomeActionStyle(primary: true, minHeight: 52))
                }
                .multilineTextAlignment(.center)
                .padding(20)
                .modifier(HomeCardSurface())
                .padding(16)
            }
            .background(HomeColor.stage.ignoresSafeArea())
            .toolbarBackground(HomeColor.stage, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Back") { authState = .landing }
                }
            }
        }
    }
}
