//
//  AuthFlow.swift
//  BabySleepTracker
//
//  Created by MacBook on 6.06.2026.
//

import Foundation
import SwiftUI

// MARK: - Auth State

enum AuthState {
    case landing
    case creatingAccount
    case loggingIn
    case onboarding
    case loggedIn
}

// MARK: - Root Router

@MainActor
struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("authComplete") private var authComplete: Bool = false
    @AppStorage("onboardingComplete") private var onboardingComplete: Bool = false
    @State private var authState: AuthState = .landing
    @State private var storageStatus = StorageStatus()

    /// Record maintenance and coaching writes publish during initial navigation
    /// attachment. They must not invalidate the root router through the shared
    /// SecureStorage observer; only an actual routing change belongs here.
    private struct StorageStatus: Equatable {
        let isAvailable: Bool
        let hasLocalProfile: Bool
        let failureMessage: String?

        init() {
            let store = SecureDataStore.shared
            isAvailable = store.isAvailable
            hasLocalProfile = store.bool(forKey: "profileSetupComplete_v1")
            failureMessage = store.failureMessage
        }
    }

    var body: some View {
        // Keep lifecycle and privacy modifiers on one stable hosting container,
        // rather than forwarding them through the conditional route's children.
        ZStack {
            if storageStatus.isAvailable {
                routedContent
            } else {
                protectedDataUnavailable
            }
        }
        .tint(HomeColor.accent)
        .fontDesign(.rounded)
        .privacySensitive()
        .background(AppPrivacyShield())
        .overlay {
            if scenePhase != .active {
                HomeColor.stage
                    .ignoresSafeArea()
                    .overlay {
                        Image(systemName: "moon.stars.fill")
                            .font(.largeTitle)
                            .foregroundStyle(HomeColor.accent)
                    }
                    .accessibilityLabel("SleepCoach")
            }
        }
        .onAppear { reopenPrivateData() }
        .onReceive(NotificationCenter.default.publisher(for: .secureDataStoreDidChange)
            .receive(on: RunLoop.main)) { _ in
            refreshStorageStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            closePrivateData()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            if scenePhase == .active { reopenPrivateData() }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background { closePrivateData() }
            else if phase == .active { reopenPrivateData() }
        }
        .onChange(of: authComplete) { complete in
            if !complete { authState = .landing }
        }
    }

    @ViewBuilder
    private var routedContent: some View {
        if storageStatus.hasLocalProfile {
            ContentView()
        } else {
            switch authState {
            case .landing:
                LandingView(authState: $authState)
            case .creatingAccount:
                CreateAccountView(authState: $authState)
            case .loggingIn:
                LogInView(authState: $authState)
            case .onboarding:
                WelcomeView {
                    guard SecureDataStore.shared.bool(forKey: "profileSetupComplete_v1") else {
                        authState = .creatingAccount
                        return
                    }
                    onboardingComplete = true
                    authComplete = true
                    authState = .loggedIn
                }
            case .loggedIn:
                // Routing preferences are not proof that a local profile exists.
                CreateAccountView(authState: $authState)
            }
        }
    }

    private var protectedDataUnavailable: some View {
        ScrollView {
            VStack(spacing: 16) {
                AppSymbol(name: "lock.shield")
                AppPageTitle("Your data is protected")
                Text(storageStatus.failureMessage ?? "Unlock your device to open your saved profile and sleep records.")
                    .homeFont(15).foregroundStyle(HomeColor.muted)
                Button("Try Again") { reopenPrivateData() }
                    .buttonStyle(HomeActionStyle(primary: true, minHeight: 52))
            }
            .multilineTextAlignment(.center)
            .padding(20)
            .modifier(HomeCardSurface())
            .padding(16)
        }
        .background(HomeColor.stage.ignoresSafeArea())
        .accessibilityIdentifier("protectedDataUnavailable")
    }

    private func refreshStorageStatus() {
        let current = StorageStatus()
        guard current != storageStatus else { return }
        storageStatus = current
    }

    private func closePrivateData() {
        SleepCoachOrchestrator.shared.clearPrivateState()
        SecureDataStore.shared.lock()
        refreshStorageStatus()
    }

    private func reopenPrivateData() {
        guard UIApplication.shared.isProtectedDataAvailable else {
            closePrivateData()
            return
        }
        // A temporary inactive phase (for example the photo picker) does not
        // rotate the vault generation while an allowed import is still running.
        if !SecureDataStore.shared.isAvailable { SecureDataStore.shared.reload() }
        refreshStorageStatus()
    }
}

/// Cover the existing app window so presented sheets and full-screen editors are
/// hidden too, without introducing another window/controller during attachment.
private struct AppPrivacyShield: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.onWindowChange = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window)
        }
        return view
    }

    func updateUIView(_ uiView: AnchorView, context: Context) { }

    static func dismantleUIView(_ uiView: AnchorView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class AnchorView: UIView {
        var onWindowChange: ((UIWindow?) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindowChange?(window)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        private weak var window: UIWindow?
        private var cover: UIView?

        override init() {
            super.init()
            NotificationCenter.default.addObserver(self, selector: #selector(show),
                name: UIApplication.willResignActiveNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(show),
                name: UIApplication.didEnterBackgroundNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(hide),
                name: UIApplication.didBecomeActiveNotification, object: nil)
        }

        func attach(to window: UIWindow?) {
            guard self.window !== window else { return }
            hide()
            self.window = window
            // Do not create or display UI while UIKit attaches navigation hosts.
            // RootView covers initial inactive rendering; lifecycle notifications
            // synchronously cover the whole existing window before snapshots.
        }

        @objc private func show() {
            guard let window else { return }
            if let cover {
                // A modal transition can finish between resigning and background.
                window.bringSubviewToFront(cover)
                return
            }
            let shield = UIView(frame: window.bounds)
            shield.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            shield.backgroundColor = UIColor(HomeColor.stage)
            shield.isOpaque = true
            shield.isUserInteractionEnabled = false
            shield.accessibilityViewIsModal = true
            shield.isAccessibilityElement = true
            shield.accessibilityLabel = "SleepCoach"
            shield.accessibilityIdentifier = "privacy.windowCover"
            let symbol = UIImageView(image: UIImage(systemName: "moon.stars.fill"))
            symbol.tintColor = UIColor(HomeColor.accent)
            symbol.contentMode = .scaleAspectFit
            symbol.translatesAutoresizingMaskIntoConstraints = false
            shield.addSubview(symbol)
            NSLayoutConstraint.activate([
                symbol.centerXAnchor.constraint(equalTo: shield.centerXAnchor),
                symbol.centerYAnchor.constraint(equalTo: shield.centerYAnchor),
                symbol.widthAnchor.constraint(equalToConstant: 44),
                symbol.heightAnchor.constraint(equalToConstant: 44)
            ])
            cover = shield
            window.addSubview(shield)
        }

        @objc private func hide() {
            cover?.removeFromSuperview()
            cover = nil
        }

        func stop() {
            hide()
            window = nil
            NotificationCenter.default.removeObserver(self)
        }

        deinit { NotificationCenter.default.removeObserver(self) }
    }
}

// MARK: - Welcome View (after signup)

struct WelcomeView: View {
    @SecureStorage("babyName") private var babyName: String = "Baby"
    let onContinue: () -> Void

    private var babyAge: String {
        guard let birthDate = SecureDataStore.shared.object(forKey: "babyBirthDate") as? Date else {
            return "—"
        }
        return BabyAgeFormatter.string(from: birthDate, to: Date())
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                AppArt.wake.image(size: 94)
                AppPageTitle("Welcome, \(babyName)!")
                    .multilineTextAlignment(.center)
                AppSection("BABY PROFILE", art: .nap) {
                    summaryRow(icon: "calendar", title: "Age", value: babyAge)
                    AppDivider()
                    summaryRow(icon: "slider.horizontal.3", title: "Smart Features", value: "Review your preferences in Settings")
                    AppDivider()
                    summaryRow(icon: "star", title: "First Steps", value: "Track today's naps and sleep")
                }
                Button("Start Tracking Sleep", action: onContinue)
                    .buttonStyle(HomeActionStyle(primary: true, minHeight: 52))
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 24)
        }
        .background(HomeColor.stage.ignoresSafeArea())
    }

    private func summaryRow(icon: String, title: LocalizedStringKey, value: String) -> some View {
        HStack(spacing: 9) {
            AppSymbol(name: icon)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).homeFont(15, weight: .semibold).foregroundStyle(HomeColor.heading)
                Text(value).homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

enum BabyAgeFormatter {
    static func string(from birthDate: Date, to currentDate: Date) -> String {
        let months = Calendar.current
            .dateComponents([.month], from: birthDate, to: currentDate)
            .month ?? 0

        if months < 1 {
            return "Newborn"
        }

        if months < 24 {
            return "\(months) months"
        }

        return "\(months / 12) years"
    }
}

// MARK: - Color Extension

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3:
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(.sRGB,
                  red: Double(r) / 255,
                  green: Double(g) / 255,
                  blue: Double(b) / 255,
                  opacity: Double(a) / 255)
    }
}
