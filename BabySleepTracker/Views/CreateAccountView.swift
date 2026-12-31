//
//  CreateAccountView.swift
//  BabySleepTracker
//
//  Created by MacBook on 6.06.2026.
//

import Foundation
import SwiftUI

struct CreateAccountView: View {
    @Binding var authState: AuthState

    @State private var step: Int = 1

    // Step 1
    @State private var fullName = ""

    // Step 2
    @State private var babyName = ""
    @State private var babyBirthDate = Calendar.current.date(byAdding: .month, value: -9, to: Date()) ?? Date()
    @State private var babyGender: BabyGender = .notSay

    // Step 4
    @State private var napReminders = true
    @State private var smartSuggestions = true
    @State private var napWindowTracking = true

    // Errors
    @State private var nameError: String? = nil
    @State private var babyNameError: String? = nil
    @State private var storageError: String? = nil

    enum BabyGender: String, CaseIterable {
        case girl = "Girl"
        case boy = "Boy"
        case notSay = "Prefer not to say"
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Routine values are wall-clock minutes, independent of the current day
    // or a daylight saving transition during setup.
    private static let routineZone = TimeZone(secondsFromGMT: 0)!
    @State private var wakeTime = Date(timeIntervalSinceReferenceDate: 7 * 3600)
    @State private var bedtime = Date(timeIntervalSinceReferenceDate: 19 * 3600 + 30 * 60)
    @State private var listening = false

    private var child: String {
        babyName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var title: String {
        switch step {
        case 1: return "What should I call you?"
        case 2: return "Let’s meet your baby"
        case 3: return "A typical day"
        default: return "How can I help?"
        }
    }

    private var subtitle: String {
        switch step {
        case 1: return "Your first name or a nickname is fine."
        case 2: return "I’ll use your baby’s age to suggest sleep times."
        case 3: return "When does \(child) usually wake up and go to bed?"
        default: return "Choose the support you’d like."
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            navigation
            ScrollView {
                VStack(spacing: 16) {
                    illustration
                        .accessibilityHidden(true)
                    Text(title)
                        .homeFont(26, weight: .bold, relativeTo: .title2)
                        .accessibilityAddTraits(.isHeader)
                    Text(subtitle)
                        .foregroundStyle(HomeColor.muted)
                        .homeFont(15)
                        .padding(.bottom, 14)
                    fields
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 23)
                .padding(.bottom, 20)
                .id(step)
            }
            .scrollDismissesKeyboard(.interactively)
            nextButton
        }
        .foregroundStyle(HomeColor.heading)
        .tint(HomeColor.accent)
        .background {
            ZStack(alignment: .top) {
                HomeColor.stage
                LinearGradient(colors: [step == 1 || step == 3 ? HomeColor.breakTile : HomeColor.metric,
                                        HomeColor.card, HomeColor.stage], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [HomeColor.ribbon.opacity(0.22), .clear],
                               center: .topTrailing, startRadius: 0, endRadius: 260)
                Circle().fill(HomeColor.inset).scaleEffect(1.8).offset(y: 130)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .mask(LinearGradient(colors: [.clear, HomeColor.stage], startPoint: .center, endPoint: .bottom))
            }.ignoresSafeArea()
        }
        .privacySensitive()
        .alert("Couldn't save your profile", isPresented: Binding(
            get: { storageError != nil },
            set: { if !$0 { storageError = nil } }
        )) {
            Button("OK", role: .cancel) { storageError = nil }
        } message: {
            Text(storageError ?? "Please unlock your device and try again.")
        }
    }

    private var navigation: some View {
        HStack {
            Button {
                if step == 1 { authState = .landing } else { move(to: step - 1) }
            } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
                    .background(HomeColor.card.opacity(0.82), in: Circle())
            }
            .accessibilityLabel("Back")
            Spacer()
            HStack(spacing: 6) {
                ForEach(1...4, id: \.self) { i in
                    Capsule().fill(i <= step ? HomeColor.primary : HomeColor.track)
                        .opacity(i < step ? 0.62 : 1)
                        .frame(maxWidth: 30, maxHeight: 5)
                }
            }.accessibilityHidden(true)
            Spacer()
            Text("\(step) / 4").homeFont(14, weight: .semibold)
                .accessibilityLabel("Step \(step) of 4")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    @ViewBuilder private var illustration: some View {
        if step == 3 {
            ZStack(alignment: .bottom) {
                Path { path in
                    path.move(to: CGPoint(x: 42, y: 78))
                    path.addQuadCurve(to: CGPoint(x: 198, y: 78), control: CGPoint(x: 120, y: -35))
                }
                .stroke(HomeColor.warm.opacity(0.64), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 6]))
                Circle().fill(HomeColor.warm).frame(width: 9, height: 9)
                    .background(Circle().fill(HomeColor.coach).padding(-5)).offset(y: -94)
                HStack {
                    Image("SetupWake").resizable().scaledToFit().frame(width: 86)
                    Spacer()
                    Image("SetupBedtime").resizable().scaledToFit().frame(width: 86)
                }
            }.frame(width: 240, height: 120)
        } else {
            let sun = listening ? "SetupListening" : "SetupResting"
            Image(step == 1 ? sun : (step == 2 ? "SetupMobile" : "SetupBell"))
                .resizable().scaledToFit()
                .frame(height: step == 1 ? 158 : 130)
                .shadow(color: HomeColor.ribbon.opacity(0.2), radius: 10, y: 6)
        }
    }

    @ViewBuilder private var fields: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch step {
            case 1:
                nameField("Your name", placeholder: "Your Name", icon: "person",
                          name: $fullName, error: $nameError)
                    .onChange(of: fullName) { if !$0.isEmpty { listening = true } }
            case 2:
                nameField("Baby’s name", placeholder: "Baby Name", icon: "face.smiling",
                          name: $babyName, error: $babyNameError)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Date of birth").homeFont(14, weight: .semibold)
                    HStack {
                        Image(systemName: "calendar").foregroundStyle(HomeColor.accent)
                        DatePicker("Date of birth", selection: $babyBirthDate, in: ...Date(),
                                   displayedComponents: .date).labelsHidden()
                        Spacer()
                    }.setupCard()
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Gender · Optional").homeFont(14, weight: .semibold)
                    HStack(spacing: 6) {
                        ForEach(BabyGender.allCases, id: \.self) { gender in
                            let selected = gender == babyGender
                            Button { babyGender = gender } label: {
                                Text(gender.rawValue).homeFont(13, weight: .medium)
                                    .multilineTextAlignment(.center)
                                    .foregroundStyle(selected ? HomeColor.accent : HomeColor.ink)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .padding(.horizontal, 6)
                                    .background(selected ? HomeColor.inset : HomeColor.card,
                                                in: RoundedRectangle(cornerRadius: 14))
                                    .overlay(RoundedRectangle(cornerRadius: 14)
                                        .stroke(selected ? HomeColor.accent : HomeColor.line))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            case 3:
                timeRow("Usual wake time", icon: "sunrise", date: $wakeTime, morning: true)
                timeRow("Usual bedtime", icon: "moon", date: $bedtime, morning: false)
                Text("An estimate is fine. These times help with planning and won’t be logged as sleep.")
                    .homeFont(14).foregroundStyle(HomeColor.muted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            default:
                VStack(spacing: 12) {
                    preference("Nap reminders", detail: "A heads-up before the next nap.",
                               icon: "bell", value: $napReminders)
                    Divider()
                    preference("Smart suggestions", detail: "See tips based on your baby’s sleep.",
                               icon: "sparkles", value: $smartSuggestions)
                    Divider()
                    preference("Nap window tracking", detail: "See how long your baby stays awake between naps.",
                               icon: "clock", value: $napWindowTracking)
                }.setupCard()
            }
        }
        .multilineTextAlignment(.leading)
    }

    private func timeRow(_ title: String, icon: String, date: Binding<Date>, morning: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(morning ? HomeColor.warm : HomeColor.accent)
                .frame(width: 36, height: 36)
                .background(morning ? HomeColor.breakTile : HomeColor.inset, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            DatePicker(selection: date, displayedComponents: .hourAndMinute) {
                Text(title).homeFont(15, weight: .semibold)
            }
            .environment(\.locale, Locale(identifier: "en_US"))
            .environment(\.timeZone, Self.routineZone)
            .accessibilityIdentifier(morning ? "profile.usualWake" : "profile.usualBedtime")
        }.setupCard()
    }

    private func nameField(_ title: String, placeholder: String, icon: String,
                           name: Binding<String>, error: Binding<String?>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).homeFont(14, weight: .semibold)
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(HomeColor.accent)
                TextField(placeholder, text: name)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier(placeholder)
                    .onChange(of: name.wrappedValue) { _ in error.wrappedValue = nil }
            }.setupCard()
            if let message = error.wrappedValue {
                Text(message).homeFont(14).foregroundStyle(.red)
            }
        }
    }

    private func preference(_ label: String, detail: String, icon: String, value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(icon == "bell" ? HomeColor.warm : HomeColor.accent)
                    .frame(width: 36, height: 36)
                    .background(icon == "bell" ? HomeColor.breakTile : HomeColor.inset, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(label).homeFont(15, weight: .semibold)
                    Text(detail).homeFont(13).foregroundStyle(HomeColor.muted)
                }
            }
        }.tint(HomeColor.primary)
    }

    private var nextButton: some View {
        VStack(spacing: 16) {
            if step == 1 {
                Label("Your profile stays on this device.\nNo email or password required.", systemImage: "lock")
                    .homeFont(13).foregroundStyle(HomeColor.muted).multilineTextAlignment(.center)
            }
            Button {
                switch step {
                case 1: validateStep1()
                case 2: validateStep2()
                case 3: move(to: 4)
                default: completeSignup()
                }
            } label: {
                HStack {
                    Text(step == 4 ? "Create Profile" : "Continue")
                    Image(systemName: "arrow.right").accessibilityHidden(true)
                }
                .homeFont(17, weight: .bold)
                .frame(maxWidth: .infinity, minHeight: 56)
                .foregroundStyle(HomeColor.primaryInk)
                .background(HomeColor.primary, in: RoundedRectangle(cornerRadius: 19))
                .shadow(color: HomeColor.accent.opacity(0.2), radius: 10, y: 5)
            }.buttonStyle(.plain)
        }.padding(.horizontal, 23).padding(.vertical, 12)
    }

    private func move(to target: Int) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { step = target }
    }

    // MARK: - Validation

    private func validateStep1() {
        var valid = true

        let name = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.count < 2 {
            nameError = "Please enter your name (min 2 chars)."
            valid = false
        }

        if valid {
            move(to: 2)
        }
    }

    private func validateStep2() {
        let name = babyName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count >= 2 else {
            babyNameError = "Please enter your baby's name (min 2 chars)."
            return
        }
        guard name.count <= 30 else {
            babyNameError = "Name is too long (max 30 characters)."
            return
        }
        move(to: 3)
    }

    private func completeSignup() {
        do {
            // Commit the complete profile together. No partial profile is saved
            // while the user is moving between setup steps.
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = Self.routineZone
            let wake = calendar.dateComponents([.hour, .minute], from: wakeTime)
            let bed = calendar.dateComponents([.hour, .minute], from: bedtime)
            try SecureDataStore.shared.write([
                "typicalWakeHour": Double(wake.hour ?? 7),
                "typicalWakeMinute": Double(wake.minute ?? 0),
                "typicalBedHour": Double(bed.hour ?? 19),
                "typicalBedMinute": Double(bed.minute ?? 30),
                "parentName": fullName.trimmingCharacters(in: .whitespacesAndNewlines),
                "babyName": babyName.trimmingCharacters(in: .whitespacesAndNewlines),
                "babyBirthDate": babyBirthDate,
                "babyGender": babyGender.rawValue,
                "profileSetupComplete_v1": true
            ])
        } catch {
            storageError = SecureDataStore.shared.failureMessage
                ?? "Your profile could not be saved. Please try again."
            return
        }
        HomeTourLaunch.requestForNewProfile()
        UserDefaults.standard.set(napReminders, forKey: "napReminders")
        UserDefaults.standard.set(smartSuggestions, forKey: "smartSuggestions")
        UserDefaults.standard.set(napWindowTracking, forKey: "napWindowTracking")
        UserDefaults.standard.set(true, forKey: "onboardingComplete")
        UserDefaults.standard.set(true, forKey: "authComplete")
        authState = .onboarding
    }
}

private extension View {
    func setupCard() -> some View {
        padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HomeColor.card, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(HomeColor.line))
            .shadow(color: HomeColor.shadow.opacity(0.35), radius: 8, y: 4)
    }
}
