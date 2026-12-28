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

    // Step 3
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

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    if step == 1 { authState = .landing }
                    else { step -= 1 }
                } label: {
                    AppSymbol(name: "chevron.backward").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Back")
                ProgressView(value: Double(step), total: 3).accessibilityHidden(true)
                Text("Step \(step) of 3")
                    .homeFont(13, weight: .semibold, relativeTo: .footnote)
                    .foregroundStyle(HomeColor.accent)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 13)
            ScrollView {
                VStack(spacing: 16) {
                    switch step {
                    case 1:
                        AppArt.night.image(size: 80)
                        AppPageTitle("Create Your Profile")
                        AppSection("YOUR INFORMATION") {
                            nameField("Your Name", icon: "person", text: $fullName, error: $nameError)
                        }
                        AppTip(title: "Local profile", message: "No email or password is needed for your local profile.")
                        nextButton("Continue", action: validateStep1)
                    case 2:
                        AppArt.nap.image(size: 68)
                        AppPageTitle("Tell us about your baby")
                        AppSection("BABY PROFILE") {
                            nameField("Baby Name", icon: "face.smiling", text: $babyName, error: $babyNameError)
                            AppDivider()
                            DatePicker(selection: $babyBirthDate, in: ...Date(), displayedComponents: .date) {
                                Text("Date of Birth").homeFont(15, weight: .medium)
                            }
                            .padding(.vertical, 10)
                            AppDivider()
                            LabeledContent("Gender (Optional)") {
                                Picker("Gender (Optional)", selection: $babyGender) {
                                    ForEach(BabyGender.allCases, id: \.self) { gender in
                                        Text(gender.rawValue).tag(gender)
                                    }
                                }
                                .pickerStyle(.menu)
                                .labelsHidden()
                            }
                            .homeFont(15, weight: .medium)
                            .frame(minHeight: 44)
                        }
                        AppTip(title: "Sleep guidance", message: "Your baby's age helps us suggest suitable sleep windows.")
                        nextButton("Continue", action: validateStep2)
                    default:
                        AppArt.plan.image(size: 68)
                        AppPageTitle("Enable Smart Features")
                        AppSection("PREFERENCES") {
                            AppPreference("Nap Reminders", "Preference only · Alerts aren’t available yet", icon: "bell", isOn: $napReminders)
                            AppDivider()
                            AppPreference("Smart Suggestions", "Get personalized nap tips", icon: "sparkles", isOn: $smartSuggestions)
                            AppDivider()
                            AppPreference("Nap Window Tracking", "Track wake windows.", icon: "clock", isOn: $napWindowTracking)
                        }
                        nextButton("Create Profile", action: completeSignup)
                    }
                }
                .id(step)
                .padding(.horizontal, 13)
                .padding(.vertical, 18)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(HomeColor.stage.ignoresSafeArea())
        .foregroundStyle(HomeColor.ink)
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

    private func nameField(_ title: LocalizedStringKey, icon: String, text: Binding<String>,
                           error: Binding<String?>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                AppSymbol(name: icon)
                TextField(title, text: text)
                    .homeFont(16)
                    .onChange(of: text.wrappedValue) { _ in error.wrappedValue = nil }
            }
            .frame(minHeight: 48)
            if let message = error.wrappedValue {
                Label(message, systemImage: "exclamationmark.circle")
                    .homeFont(13, relativeTo: .footnote)
                    .messageSurface(.error)
            }
        }
        .padding(.vertical, 8)
    }

    private func nextButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(HomeActionStyle(primary: true, minHeight: 52))
    }

    // MARK: - Validation

    private func validateStep1() {
        var valid = true

        let name = fullName.trimmingCharacters(in: .whitespaces)
        if name.count < 2 {
            nameError = "Please enter your name (min 2 chars)."
            valid = false
        }

        if valid {
            withAnimation { step = 2 }
        }
    }

    private func validateStep2() {
        let name = babyName.trimmingCharacters(in: .whitespaces)
        guard name.count >= 2 else {
            babyNameError = "Please enter your baby's name (min 2 chars)."
            return
        }
        guard name.count <= 30 else {
            babyNameError = "Name is too long (max 30 characters)."
            return
        }
        withAnimation { step = 3 }
    }

    private func completeSignup() {
        do {
            // Commit the complete profile together. No partial profile is saved
            // while the user is moving between setup steps.
            try SecureDataStore.shared.write([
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
        UserDefaults.standard.set(napReminders, forKey: "napReminders")
        UserDefaults.standard.set(smartSuggestions, forKey: "smartSuggestions")
        UserDefaults.standard.set(napWindowTracking, forKey: "napWindowTracking")
        UserDefaults.standard.set(true, forKey: "onboardingComplete")
        UserDefaults.standard.set(true, forKey: "authComplete")
        authState = .loggedIn
    }
}
