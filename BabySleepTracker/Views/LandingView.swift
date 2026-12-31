//
//  LandingView.swift
//  BabySleepTracker
//
//  Created by MacBook on 6.06.2026.
//

import Foundation
import Combine
import SwiftUI
import UIKit

struct LandingView: View {
    @Binding var authState: AuthState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var voiceOver = UIAccessibility.isVoiceOverRunning
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var startedAt = Date()
    @State private var finished = false

    private var dark: Bool { colorScheme == .dark }
    private var skipAnimation: Bool { reduceMotion || voiceOver }

    var body: some View {
        GeometryReader { geometry in
            let still = finished || skipAnimation
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: still)) { context in
                let elapsed = still ? WelcomeMotion.duration : context.date.timeIntervalSince(startedAt)
                landing(in: geometry, motion: WelcomeMotion(seconds: elapsed))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIAccessibility.voiceOverStatusDidChangeNotification)) { _ in
            voiceOver = UIAccessibility.isVoiceOverRunning
        }
        .task(id: skipAnimation) {
            guard !skipAnimation, !finished else {
                finished = true
                return
            }
            startedAt = Date()
            do {
                try await Task.sleep(for: .seconds(WelcomeMotion.duration))
                finished = true
            } catch {
                // Navigation away cancels this view's animation clock.
            }
        }
    }

    private func landing(in geometry: GeometryProxy, motion: WelcomeMotion) -> some View {
        let insets = geometry.safeAreaInsets
        let height = geometry.size.height + insets.top + insets.bottom
        let scale = min(1.2, geometry.size.width / 390, height / 844)

        return ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                brand(motion, scale: scale)

                Text("Welcome")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .foregroundStyle(Color(hex: dark ? "FAF5FF" : "352A48"))
                    .accessibilityAddTraits(.isHeader)
                    .welcomeReveal(motion, start: 2.365, distance: 67 * scale)
                    .padding(.top, 47 * scale)

                Text("Track your baby’s sleep.\nLet’s plan the next nap or bedtime.")
                    .font(.system(.body, design: .rounded))
                    .foregroundStyle(Color(hex: dark ? "D9CFE3" : "61566C"))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .welcomeReveal(motion, start: 2.465, distance: 75 * scale)
                    .padding(.top, 13 * scale)

                Spacer(minLength: 26 * scale)

                createProfile
                    .welcomeReveal(motion, start: 2.575, distance: 173 * scale)

                privacyNote
                    .welcomeReveal(motion, start: 2.695, distance: 141 * scale)
                    .padding(.top, 18 * scale)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .padding(.top, max(14, 169 * scale - insets.top))
            .padding(.bottom, max(16, 55 * scale - insets.bottom))
            .frame(maxWidth: 480, minHeight: geometry.size.height)
            .frame(maxWidth: .infinity)
        }
        .background {
            SwaddleBackdrop(motion: motion, showFolds: !typeSize.isAccessibilitySize)
                .ignoresSafeArea()
        }
    }

    private func brand(_ motion: WelcomeMotion, scale: CGFloat) -> some View {
        let rise = CGFloat(motion.rise)
        let name = motion.progress(from: 0.16, to: 0.80)
        let sun = motion.progress(from: 0.046, to: 0.62)

        return VStack(spacing: 21 * scale) {
            Image("SleepCoachSun")
                .resizable()
                .scaledToFit()
                .frame(width: 156 * scale, height: 156 * scale)
                .shadow(color: Color(hex: dark ? "170A40" : "9151CB").opacity(dark ? 0.40 : 0.09),
                        radius: 13 * scale, y: 9 * scale)
                .background(alignment: .bottom) {
                    Ellipse()
                        .fill(Color(hex: dark ? "0D071E" : "6E3D9B").opacity(dark ? 0.36 : 0.16))
                        .frame(width: 92 * scale, height: 9 * scale)
                        .blur(radius: 6 * scale)
                }
                .scaleEffect((136 + 20 * rise) / 156)
                .offset(y: (122 * (1 - rise) + 12 * (1 - CGFloat(sun))) * scale)
                .opacity(0.8 + 0.2 * sun)

            Image("SleepCoachWordmark")
                .resizable()
                .scaledToFit()
                .frame(width: 229 * scale)
                .scaleEffect((213 + 16 * rise) / 229)
                .offset(y: (108 * (1 - rise) + 11 * (1 - CGFloat(name))) * scale)
                .opacity(name)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("SleepCoach.AI")
    }

    private var createProfile: some View {
        Button {
            authState = .creatingAccount
        } label: {
            HStack(spacing: 11) {
                Text("Create a Profile")
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "arrow.right")
                    .accessibilityHidden(true)
            }
            .font(.system(.headline, design: .rounded))
            .foregroundStyle(Color(hex: dark ? "2C1B41" : "FFFFFF"))
            .padding(.vertical, 14)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 57)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(
                        colors: dark
                            ? [Color(hex: "E0C8FF"), Color(hex: "C6ACED"), Color(hex: "B99DEB")]
                            : [Color(hex: "885AC4"), Color(hex: "794CB3"), Color(hex: "7244AA")],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                    .shadow(color: Color(hex: dark ? "080111" : "56249A").opacity(dark ? 0.35 : 0.135),
                            radius: 12, y: 7)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("profile.create")
    }

    private var privacyNote: some View {
        VStack(spacing: 3) {
            HStack(spacing: 7) {
                Image(systemName: "lock").accessibilityHidden(true)
                Text("Your profile stays on this device.")
            }
            Text("No email or password required.")
        }
        .font(.system(.footnote, design: .rounded))
        .foregroundStyle(Color(hex: dark ? "CFC3DA" : "54475F"))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

// The opening holds its completed mark through 2s, then lifts it into the welcome layout.
private struct WelcomeMotion {
    static let duration: TimeInterval = 3.42
    let seconds: TimeInterval

    func progress(from start: TimeInterval, to end: TimeInterval) -> Double {
        let fraction = min(1, max(0, (seconds - start) / (end - start)))
        return fraction * fraction * (3 - 2 * fraction)
    }

    var rise: Double {
        let t = min(1, max(0, (seconds - 2) / 0.94))
        return t * t * t * (10 + t * (-15 + 6 * t))
    }
}

private extension View {
    func welcomeReveal(_ motion: WelcomeMotion, start: TimeInterval, distance: CGFloat) -> some View {
        let fade = motion.progress(from: start, to: start + 0.49)
        let lift = CGFloat(motion.progress(from: start, to: start + 0.725))
        return self
            .offset(y: distance * (1 - lift) * (1 - lift))
            .opacity(fade)
            .allowsHitTesting(fade > 0.9)
            .accessibilityHidden(fade < 0.9)
    }
}

private struct SwaddleBackdrop: View {
    let motion: WelcomeMotion
    let showFolds: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            let scale: CGFloat = height / 844
            let rise = motion.rise
            let back = motion.progress(from: 0.015, to: 0.87)
            let front = motion.progress(from: 0.09, to: 0.97)
            ZStack(alignment: .bottom) {
                Image("SleepCoachSwaddleSky").resizable()
                Image("SleepCoachSwaddleAmber")
                    .resizable()
                    .offset(y: -122 * scale * CGFloat(rise))
                    .opacity(0.52 * back + 0.48 * front)

                if showFolds {
                    ZStack {
                        Image("SleepCoachSwaddleBack").resizable()
                            .offset(y: 79 * scale * (1 - CGFloat(back)))
                        Image("SleepCoachSwaddleMiddle").resizable()
                            .offset(y: 92 * scale * (1 - CGFloat(front)))
                        Image("SleepCoachSwaddleFront").resizable()
                            .offset(y: 68 * scale * (1 - CGFloat(front)))
                    }
                    .frame(height: 394 * scale)
                    .opacity(1 - rise)
                    Image("SleepCoachSwaddleWelcome")
                        .resizable()
                        .opacity(rise)
                } else {
                    // Keep a quiet, high-contrast backdrop behind enlarged, scrolling text.
                    let paper = Color(hex: colorScheme == .dark ? "2F2242" : "FFFBF7")
                    LinearGradient(colors: [paper.opacity(0), paper, paper],
                                   startPoint: .top, endPoint: .bottom)
                        .opacity(rise)
                }
            }
            .frame(width: proxy.size.width, height: height)
            .clipped()
        }
        .accessibilityHidden(true)
    }
}
