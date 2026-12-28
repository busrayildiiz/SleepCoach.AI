//
//  SettingView.swift
//  BabySleepTracker
//
//  Created by MacBook on 6.06.2026.
//

import Foundation
import SwiftUI
import UIKit
import UserNotifications

enum AppAppearance: String {
    case system, light, dark, custom
}

struct AppearanceSchedule {
    // Store local wall-clock minutes so a saved time follows the device when traveling.
    var darkStart: Int
    var lightStart: Int

    var darkInterval: String {
        String(format: "%02d:%02d – %02d:%02d", darkStart / 60, darkStart % 60, lightStart / 60, lightStart % 60)
    }

    var isValid: Bool {
        (0..<1440).contains(darkStart) && (0..<1440).contains(lightStart) && darkStart != lightStart
    }

    static func minutes(at date: Date, calendar: Calendar) -> Int {
        calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }

    func scheme(at date: Date, calendar: Calendar) -> ColorScheme? {
        guard isValid else { return nil }
        let minute = Self.minutes(at: date, calendar: calendar)
        let dark = darkStart < lightStart
            ? minute >= darkStart && minute < lightStart
            : minute >= darkStart || minute < lightStart
        return dark ? .dark : .light
    }
}

private struct AppearancePreferences: DynamicProperty {
    @AppStorage("appAppearance") var mode: AppAppearance = .system
    @AppStorage("appearanceDarkStartMinutes") var darkStart = 20 * 60
    @AppStorage("appearanceLightStartMinutes") var lightStart = 7 * 60

    var schedule: AppearanceSchedule {
        AppearanceSchedule(darkStart: darkStart, lightStart: lightStart)
    }
}

struct AppAppearanceModifier: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @State private var now = Date()
    private var preferences = AppearancePreferences()

    private var scheme: ColorScheme? {
        switch preferences.mode {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        case .custom: return preferences.schedule.scheme(at: now, calendar: .current)
        }
    }

    func body(content: Content) -> some View {
        let active = phase == .active && preferences.mode == .custom
        return content
            .background {
                WindowAppearance(style: scheme.map { $0 == .dark ? .dark : .light } ?? .unspecified)
                    .frame(width: 0, height: 0)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                now = Date()
            }
            .task(id: active) {
                guard active else { return }
                // Align to the next whole minute. No timer runs for other modes or in the background.
                while !Task.isCancelled {
                    let current = Date()
                    now = current
                    let delay = 60 - current.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60)
                    do { try await Task.sleep(for: .seconds(delay)) }
                    catch { return }
                }
            }
    }
}

@MainActor
struct SettingsView: View {
    @Environment(\.isTabActive) private var isTabActive
    @Environment(\.dynamicTypeSize) private var type

    #if DEBUG
    @State private var familyDemo = FamilyDemo()
    @State private var showFamilyDemo = false
    #endif
    @State private var records: [SleepRecord] = []
    @ObservedObject private var reminders = SmartReminders.shared
    @AppStorage("smartSuggestions") private var smartSuggestionsOn = true
    @AppStorage("quietHours") private var quietHours = QuietHours()
    @State private var showQuietHours = false
    @State private var showReminders = false
    @Environment(\.colorScheme) private var effectiveScheme
    @State private var importingPhoto = false
    @State private var avatarImage: UIImage? = nil
    @State private var showProfileEdit = false
    @State private var profileSaveID: UUID?
    @State private var showDarkInterval = false
    @State private var showDataHandling = false
    @State private var showCloudSettings = false
    @State private var showDeleteConfirmation = false
    @State private var showCloudAIConsent = false
    @State private var cloudAIEnabled = CloudAIPrivacy.shared.hasConsent
    @State private var storageError: String? = nil
    @SecureStorage("babyName") private var babyName: String = "Baby"
    private var appearance = AppearancePreferences()

    private func loadRecords() {
        guard SecureDataStore.shared.isAvailable else {
            records = []
            avatarImage = nil
            return
        }
        records = SleepRecordPersistence().load() ?? []
        avatarImage = SecureDataStore.shared.data(forKey: "avatarImageData").flatMap { UIImage(data: $0) }
        cloudAIEnabled = CloudAIPrivacy.shared.hasConsent
    }

    // MARK: - Computed

    private var napsOnly: [SleepRecord] {
        records.filter { $0.kind != .break }
    }

    private func avgDailyNap(_ accounting: SleepAccounting) -> (minutes: Int, days: Int)? {
        let minutes = (0..<7).compactMap { offset -> Int? in
            guard let day = accounting.calendar.date(byAdding: .day, value: -offset, to: accounting.now) else { return nil }
            let subtotal = accounting.completedSubtotal(on: day, kind: .dayNap)
            if case .incomplete(let minutes, reason: .incomplete) = subtotal { return minutes }
            return subtotal.comparableMinutes
        }
        guard !minutes.isEmpty else { return nil }
        return (minutes.reduce(0, +) / minutes.count, minutes.count)
    }

    private func recordingFrequency(_ accounting: SleepAccounting) -> String {
        let days = (0..<7).compactMap {
            accounting.calendar.date(byAdding: .day, value: -$0, to: accounting.now)
        }
        let active = days.filter { day in
            napsOnly.contains { $0.date <= accounting.now && accounting.calendar.isDate($0.date, inSameDayAs: day) }
        }.count
        return "\(active) of 7 days"
    }

    private func weekVsLastWeek(_ accounting: SleepAccounting) -> Int? {
        func total(_ offsets: Range<Int>) -> Int? {
            let subtotals = offsets.compactMap { offset -> Int? in
                guard let day = accounting.calendar.date(byAdding: .day, value: -offset, to: accounting.now) else { return nil }
                return accounting.completedSubtotal(on: day).comparableMinutes
            }
            return subtotals.count == offsets.count ? subtotals.reduce(0, +) : nil
        }
        guard let recent = total(1..<8), let previous = total(8..<15), previous > 0 else { return nil }
        return Int(Double(recent - previous) / Double(previous) * 100)
    }

    // MARK: - Body

    var body: some View {
        ScrollView(showsIndicators: false) {
            if isTabActive {
                settingsContent
            }
        }
        .accessibilityIdentifier("settings.scroll")
        .accessibilityHidden(!isTabActive)
        .background(HomeColor.stage.ignoresSafeArea())
        .foregroundStyle(HomeColor.ink)
        .buttonStyle(.plain)
        .tint(HomeColor.primary)
        .onAppear { if isTabActive { loadRecords() } }
        .onChange(of: isTabActive) { if $0 { loadRecords() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            reminders.refreshPermission()
        }
        .onReceive(NotificationCenter.default.publisher(for: .sleepRecordsDidChange)
            .receive(on: RunLoop.main)) { _ in
            loadRecords()
        }
        .onReceive(NotificationCenter.default.publisher(for: .secureDataStoreDidChange)
            .receive(on: RunLoop.main)) { _ in
            loadRecords()
        }
        #if DEBUG
        .sheet(isPresented: $showFamilyDemo) { FamilyDemoView(demo: $familyDemo) }
        #endif
        .sheet(isPresented: $showProfileEdit) {
            ProfileEditSheet { profileSaveID = UUID() }
        }
        .overlay(alignment: .bottom) {
            if let profileSaveID, !showProfileEdit, isTabActive {
                Label("Profile saved", systemImage: "checkmark.circle.fill")
                    .homeFont(14, weight: .semibold)
                    .foregroundStyle(HomeColor.live)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(HomeColor.liveBackground, in: Capsule())
                    .shadow(color: HomeColor.shadow, radius: 8, y: 3)
                    .padding(.bottom, 12)
                    .allowsHitTesting(false)
                    .task(id: profileSaveID) {
                        do { try await Task.sleep(for: .seconds(1.8)) } catch { return }
                        self.profileSaveID = nil
                    }
                    .onDisappear { self.profileSaveID = nil }
            }
        }
        .sheet(isPresented: $showQuietHours) {
            QuietHoursEditor(draft: quietHours) {
                quietHours = $0
                #if DEBUG
                CaregiverPush.shared.refresh()
                #endif
                reminders.reconcile()
            }
        }
        .sheet(isPresented: $showReminders) {
            ReminderSettings(reminders: reminders)
        }
        .sheet(isPresented: $showDarkInterval) {
            DarkIntervalEditor(draft: appearance.schedule) { interval in
                appearance.darkStart = interval.darkStart
                appearance.lightStart = interval.lightStart
                appearance.mode = .custom
            }
        }
        .sheet(isPresented: $showDataHandling) {
            DataHandlingSheet()
        }
        .sheet(isPresented: $showCloudSettings) {
            CloudSettingsView()
        }
        .confirmationDialog("Delete all data on this device?", isPresented: $showDeleteConfirmation,
                            titleVisibility: .visible) {
            Button("Delete All Local Data", role: .destructive) { deleteLocalData() }
                .accessibilityIdentifier("privacy.delete.confirm")
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This permanently deletes this app's profile, photo, sleep records, and saved coaching on this device. This action cannot be undone.")
        }
        .confirmationDialog(CloudAIPrivacy.disclosureTitle, isPresented: $showCloudAIConsent,
                            titleVisibility: .visible) {
            Button("Allow Google Gemini") { updateCloudAIConsent(allowed: true) }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text(CloudAIPrivacy.disclosureMessage)
        }
        .alert("Couldn't complete this change", isPresented: Binding(
            get: { storageError != nil },
            set: { if !$0 { storageError = nil } }
        )) {
            Button("OK", role: .cancel) { storageError = nil }
        } message: {
            Text(storageError ?? "Please unlock your device and try again.")
        }
        .privacySensitive()
    }

    private var settingsContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Settings")
                    .homeFont(28, weight: .bold)
                    .foregroundStyle(HomeColor.heading)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Image(decorative: "SettingsGear")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 44, height: 44)
            }
            .padding(.horizontal, 6)
            profileCard
            remindersCard
            summaryCard(SleepAccounting(records: records, now: Date(), calendar: .current))
            appearanceCard
            privacySection
            footer
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 16)
        .multilineTextAlignment(.leading)
    }

    // MARK: - Profile and usual routine

    private var profileCard: some View {
        let routine = SleepRoutine.load(defaults: SecureDataStore.shared)
        let age = babyAgeText
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                              : AnyLayout(HStackLayout(spacing: 14))
        return HistoryCard(hero: true) {
            layout {
                ProfilePhotoButton(image: avatarImage, identifier: "settings.photo", importing: $importingPhoto) { data, generation in
                    try SecureDataStore.shared.write(["avatarImageData": data], ifGeneration: generation)
                    avatarImage = UIImage(data: data)
                }

                Button { showProfileEdit = true } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(babyName)
                                .homeFont(22, weight: .bold, relativeTo: .title2)
                                .foregroundStyle(HomeColor.heading)
                            Text(age)
                                .homeFont(14, relativeTo: .subheadline)
                                .foregroundStyle(HomeColor.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "pencil")
                            .homeFont(16, weight: .semibold)
                            .foregroundStyle(HomeColor.accent)
                            .frame(width: 36, height: 36)
                            .background(HomeColor.inset, in: Circle())
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Edit profile, \(babyName), \(age)")
                .disabled(importingPhoto)
                .accessibilityIdentifier("settings.editProfile")
            }

            Button { showProfileEdit = true } label: {
                let layout = stackDetails ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                          : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    routineTime("Usual wake", art: .morningWake, hour: routine?.wakeHour, minute: routine?.wakeMinute)
                    if !stackDetails {
                        HomeColor.line.frame(width: 1, height: 30)
                    }
                    routineTime("Usual bedtime", art: .bedtime, hour: routine?.bedHour, minute: routine?.bedMinute)
                }
                .padding(10)
                .background(HomeColor.metric.opacity(0.75), in: RoundedRectangle(cornerRadius: 16))
                .contentShape(Rectangle())
            }
            .accessibilityHint("Edit usual times in your profile")
            .disabled(importingPhoto)
            .accessibilityIdentifier("settings.routine")
        }
    }

    private func routineTime(_ label: LocalizedStringKey, art: HomeArt, hour: Int?, minute: Int?) -> some View {
        HStack(spacing: 6) {
            art.image(size: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(label).homeFont(12, relativeTo: .caption).foregroundStyle(HomeColor.muted)
                Text(hour.map { String(format: "%02d:%02d", $0, minute ?? 0) } ?? "Not set")
                    .homeFont(17, weight: .semibold).monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Appearance

    private var appearanceCard: some View {
        HistoryCard {
            SettingsHeading("Appearance")
            let layout = stackDetails ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                ForEach([AppAppearance.system, .light, .dark], id: \.self) { choice in
                    let selected = appearance.mode == choice
                    Button { appearance.mode = choice } label: {
                        appearanceOption(choice, selected: selected)
                    }
                    .accessibilityLabel(Text(choice.rawValue.capitalized))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("settings.appearance." + choice.rawValue)
                    .accessibilityValue(selected ? (effectiveScheme == .dark ? "Dark" : "Light") : "")
                }
            }
            let custom = appearance.mode == .custom
            Button { showDarkInterval = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "clock")
                        .foregroundStyle(HomeColor.accent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Custom schedule")
                            .homeFont(15, weight: custom ? .semibold : .medium, relativeTo: .subheadline)
                        if appearance.schedule.isValid {
                            Text("Dark mode · \(appearance.schedule.darkInterval)")
                                .monospacedDigit()
                                .homeFont(14, relativeTo: .subheadline)
                                .foregroundStyle(custom ? HomeColor.accent : HomeColor.muted)
                        } else {
                            Text("Set dark mode hours").homeFont(14, relativeTo: .subheadline)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: custom ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(custom ? HomeColor.primary : HomeColor.muted)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .frame(minHeight: 48)
                .background(custom ? HomeColor.inset : HomeColor.stage, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(
                    custom ? HomeColor.accent : HomeColor.line, lineWidth: custom ? 1.6 : 1))
                .contentShape(Rectangle())
            }
            .accessibilityAddTraits(custom ? .isSelected : [])
            .accessibilityHint("Set the daily time range for dark mode.")
            .accessibilityIdentifier("settings.appearance.custom")
        }
    }

    private func appearanceOption(_ choice: AppAppearance, selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16)
        let layout = stackDetails ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 4))
        return layout {
            ZStack {
                if choice != .dark {
                    HomeArt.morningWake.image(size: choice == .system ? 40 : 48)
                        .offset(x: choice == .system ? -10 : 0, y: choice == .system ? 3 : 0)
                }
                if choice != .light {
                    HomeArt.bedtime.image(size: choice == .system ? 42 : 48)
                        .offset(x: choice == .system ? 10 : 0, y: choice == .system ? -2 : 0)
                }
            }
            .frame(width: 62, height: 48)
            Text(choice.rawValue.capitalized)
                .homeFont(14, weight: selected ? .semibold : .medium, relativeTo: .subheadline)
                .foregroundStyle(selected ? HomeColor.accent : HomeColor.ink)
            if stackDetails { Spacer(minLength: 24) }
        }
        .padding(.horizontal, 6).padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(selected ? HomeColor.inset : HomeColor.stage, in: shape)
        .overlay(shape.strokeBorder(selected ? HomeColor.accent : HomeColor.line, lineWidth: selected ? 1.6 : 1))
        .overlay(alignment: stackDetails ? .trailing : .topTrailing) {
            if selected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(HomeColor.primaryInk, HomeColor.primary)
                    .padding(6)
            }
        }
        .contentShape(shape)
    }

    // MARK: - Reminders

    private var remindersCard: some View {
        HistoryCard {
            SettingsHeading("Reminders")
            Toggle(isOn: Binding(
                get: { reminders.enabled.contains(.nap) },
                set: { reminders.set(.nap, enabled: $0) }
            )) {
                reminderLabel("Nap reminders") {
                    HomeArt.nap.image(size: 36)
                }
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("settings.napReminders")
            SettingsDivider()
            Toggle(isOn: $smartSuggestionsOn) {
                reminderLabel("Smart suggestions") {
                    Image(decorative: "SettingsSuggestion")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 36, height: 36)
                }
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("settings.smartSuggestions")
            .accessibilityHint("Show coach suggestions on today’s plan.")
            SettingsDivider()
            disclosureRow("Smart Reminders", icon: "bell") { showReminders = true }
                .accessibilityIdentifier("settings.reminders")
            SettingsDivider()
            disclosureRow("Quiet Hours", icon: "moon.zzz", detail: quietHours.summary) { showQuietHours = true }
                .accessibilityIdentifier("settings.quietHours")
                .accessibilityLabel("Quiet Hours")
                .accessibilityValue(quietHours.summary)
            note("Routine reminders use a soft chime. Quiet Hours skip all reminders, including custom alarms.")
        }
    }

    private func reminderLabel(_ title: LocalizedStringKey, @ViewBuilder icon: () -> some View) -> some View {
        HStack(spacing: 10) {
            icon()
            Text(title).homeFont(15, weight: .medium, relativeTo: .subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Privacy

    private var privacySection: some View {
        HistoryCard {
            SettingsHeading("Privacy & data")
            if CloudAIPrivacy.isCloudAIAvailable {
                Toggle(isOn: Binding(
                    get: { cloudAIEnabled },
                    set: { allowed in
                        if allowed { showCloudAIConsent = true }
                        else { updateCloudAIConsent(allowed: false) }
                    }
                )) {
                    rowLabel("Cloud AI coaching", icon: "sparkles")
                }
                .accessibilityIdentifier("settings.cloudAI")
                note("Optional sleep summaries are shared with Google Gemini only after you allow it. You can turn this off at any time.")
            } else {
                rowLabel("On-device guidance", icon: "iphone")
                note("Cloud AI coaching is off in this version. Sleep tracking and guidance work on this device.")
            }
            SettingsDivider()
            disclosureRow("Cloud & Family", icon: "cloud") {
                showCloudSettings = true
            }
            .accessibilityHint("Review records on this device and check sharing availability.")
            .accessibilityIdentifier("settings.cloud")
            SettingsDivider()
            disclosureRow("How Your Data Is Used", icon: "checkmark.shield") {
                showDataHandling = true
            }
            .accessibilityIdentifier("privacy.dataHandling")
            #if DEBUG
            SettingsDivider()
            Button { showFamilyDemo = true } label: {
                HStack {
                    rowLabel("Family sharing", icon: "person.2")
                    Text("Demo").homeFont(12, relativeTo: .caption)
                        .foregroundStyle(HomeColor.muted)
                    Image(systemName: "chevron.right")
                        .homeFont(12, weight: .semibold)
                        .foregroundStyle(HomeColor.accent)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityHint("Try with sample accounts")
            .accessibilityIdentifier("settings.familyDemo")
            #endif
        }
    }

    // MARK: - Recording summary

    private func summaryCard(_ accounting: SleepAccounting) -> some View {
        let average = avgDailyNap(accounting)
        let change = weekVsLastWeek(accounting)
        return HistoryCard {
            SettingsHeading("Last 7 days")
            summaryLine("Days with records", value: recordingFrequency(accounting))
            summaryLine("Daily nap average", value: average.map {
                "\(TimeFormat.minutes($0.minutes)) · \($0.days) \($0.days == 1 ? "day" : "days")"
            } ?? "Unknown")
            HStack(spacing: 10) {
                HomeArt.coach.image(size: 38)
                Text(change.map { change in
                    if change == 0 { return "Recorded sleep was the same across the last two weeks." }
                    return "Recorded sleep was \(abs(change))% \(change > 0 ? "longer" : "shorter") over the last seven days than the previous seven."
                } ?? "Weekly comparisons need confirmed recording coverage.")
                .homeFont(13, relativeTo: .footnote)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .background(HomeColor.coach, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(HomeColor.coachLine))
        }
    }

    private func summaryLine(_ title: LocalizedStringKey, value: String) -> some View {
        let layout = stackDetails ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
        return layout {
            Text(title).foregroundStyle(HomeColor.muted)
            if !stackDetails { Spacer() }
            Text(value).homeFont(14, weight: .semibold, relativeTo: .subheadline).monospacedDigit()
        }
        .homeFont(14, relativeTo: .subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        VStack(spacing: 10) {
            Button(role: .destructive) { showDeleteConfirmation = true } label: {
                Label("Delete All Local Data", systemImage: "trash")
                    .homeFont(14, weight: .medium, relativeTo: .subheadline)
                    .foregroundStyle(Color(uiColor: .systemRed))
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(HomeColor.card, in: RoundedRectangle(cornerRadius: 18))
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("deleteAllLocalData")
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            Text(["SleepCoach.AI", version, "English"].compactMap { $0 }.joined(separator: "  ·  "))
                .homeFont(12, relativeTo: .caption)
                .foregroundStyle(HomeColor.muted)
        }
    }

    // MARK: - Shared styling

    private var stackDetails: Bool { type >= .xxLarge }

    private func disclosureRow(_ title: LocalizedStringKey, icon: String, detail: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    rowLabel(title, icon: icon)
                    if let detail {
                        Text(detail).homeFont(13, relativeTo: .footnote)
                            .foregroundStyle(HomeColor.muted).padding(.leading, 48)
                    }
                }
                Image(systemName: "chevron.right")
                    .homeFont(12, weight: .semibold)
                    .foregroundStyle(HomeColor.accent)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
    }

    private func rowLabel(_ title: LocalizedStringKey, icon: String) -> some View {
        HStack(spacing: 12) {
            SettingsSymbol(name: icon)
            Text(title).homeFont(15, weight: .medium, relativeTo: .subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .homeFont(13, relativeTo: .footnote)
            .foregroundStyle(HomeColor.muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func updateCloudAIConsent(allowed: Bool) {
        do {
            if allowed {
                try CloudAIPrivacy.shared.grantConsent()
            } else {
                try CloudAIPrivacy.shared.revokeConsent()
                SleepCoachOrchestrator.shared.clearCloudAIState()
            }
            cloudAIEnabled = CloudAIPrivacy.shared.hasConsent
        } catch {
            cloudAIEnabled = CloudAIPrivacy.shared.hasConsent
            storageError = SecureDataStore.shared.failureMessage
                ?? "Your privacy preference could not be saved. Please try again."
        }
    }

    private func deleteLocalData() {
        // Permission is withdrawn immediately, even if secure deletion needs retry.
        UserDefaults.standard.set(false, forKey: "cloudAISharingEnabled")
        SleepCoachOrchestrator.shared.clearPrivateState()
        do {
            try SecureDataStore.shared.eraseAll()
            reminders.reset()
            #if DEBUG
            FamilySharing.shared.eraseSession()
            #endif
            records = []
            avatarImage = nil
            cloudAIEnabled = false
            UserDefaults.standard.set(false, forKey: "onboardingComplete")
            UserDefaults.standard.set(false, forKey: "authComplete")
        } catch {
            storageError = SecureDataStore.shared.failureMessage
                ?? "Your data could not be deleted. Please try again."
        }
    }

    private var babyAgeText: String {
        let raw = SecureDataStore.shared.object(forKey: "babyBirthDate")
        let birth = (raw as? Date) ?? (raw as? Double).map { Date(timeIntervalSince1970: $0) }
        let now = Date()
        guard let birth, birth.timeIntervalSince1970.isFinite, birth <= now,
              let months = Calendar.current.dateComponents([.month], from: birth, to: now).month else {
            return "Edit profile"
        }
        if months < 1 { return "Newborn" }
        if months == 1 { return "1 month" }
        if months < 24 { return "\(months) months" }
        return "\(months / 12) years"
    }
}

struct SettingsHeading: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .homeFont(17, weight: .semibold, relativeTo: .headline)
            .foregroundStyle(HomeColor.heading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

struct SettingsDivider: View {
    var body: some View {
        HomeColor.line.frame(height: 1).padding(.leading, 46)
    }
}

struct SettingsSymbol: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(HomeColor.accent)
            .frame(minWidth: 34, minHeight: 34)
            .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityHidden(true)
    }
}

private struct DarkIntervalEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State var draft: AppearanceSchedule
    let save: (AppearanceSchedule) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Text("Dark mode")
                    .homeFont(21, weight: .bold, relativeTo: .title2)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 0) {
                    Text("From").frame(maxWidth: .infinity)
                    Text("Until").frame(maxWidth: .infinity)
                }
                .homeFont(14, weight: .medium)
                .foregroundStyle(HomeColor.muted)
                HStack(spacing: 0) {
                    clock($draft.darkStart, hour: "Start hour", minute: "Start minute")
                    Text("–").frame(width: 24).accessibilityHidden(true)
                    clock($draft.lightStart, hour: "End hour", minute: "End minute")
                }
                .frame(height: 150)
                .background(HomeColor.card, in: RoundedRectangle(cornerRadius: 18))
                Group {
                    if !draft.isValid {
                        Text("Choose different start and end times.")
                    } else if draft.lightStart < draft.darkStart {
                        Text("Ends the next day. Light mode applies outside this range.")
                    } else {
                        Text("Light mode applies outside this range.")
                    }
                }
                .homeFont(13, relativeTo: .footnote)
                .foregroundStyle(HomeColor.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("Cancel") { dismiss() }.buttonStyle(HomeActionStyle())
                    Button("Save") {
                        save(draft)
                        dismiss()
                    }
                    .buttonStyle(HomeActionStyle(primary: true))
                    .disabled(!draft.isValid)
                    .opacity(draft.isValid ? 1 : 0.5)
                    .accessibilityIdentifier("settings.appearance.saveInterval")
                }
            }
            .foregroundStyle(HomeColor.ink)
            .padding(18)
            .padding(.top, 8)
        }
        .background(HomeColor.stage.ignoresSafeArea())
        .presentationDetents(type.isAccessibilitySize ? [.large] : [.height(410), .large])
        .presentationDragIndicator(.visible)
    }

    private func clock(_ time: Binding<Int>, hour: LocalizedStringKey, minute: LocalizedStringKey) -> some View {
        HStack(spacing: 0) {
            wheel(hour, count: 24, selection: Binding(
                get: { time.wrappedValue / 60 },
                set: { time.wrappedValue = $0 * 60 + time.wrappedValue % 60 }
            ))
            Text(":").accessibilityHidden(true)
            wheel(minute, count: 60, selection: Binding(
                get: { time.wrappedValue % 60 },
                set: { time.wrappedValue = time.wrappedValue / 60 * 60 + $0 }
            ))
        }
    }

    private func wheel(_ label: LocalizedStringKey, count: Int, selection: Binding<Int>) -> some View {
        GeometryReader { size in
            Picker(label, selection: selection) {
                ForEach(0..<count, id: \.self) { value in
                    Text(String(format: "%02d", value)).monospacedDigit().tag(value)
                }
            }
            .pickerStyle(.wheel)
            .labelsHidden()
            .frame(width: size.size.width, height: size.size.height)
            .compositingGroup()
            .clipped()
            .contentShape(Rectangle())
        }
    }
}

private struct DataHandlingSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    section("On this device", text: "Your profile, photo, sleep and wake records, and saved coaching are stored in encrypted files. The encryption key is kept in the device's Keychain. Photo location and camera metadata are removed before the photo is saved.")

                    section("App preferences", text: "Appearance and general feature preferences are saved as ordinary app settings. These settings do not contain your profile, photo, or sleep history.")

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Cloud AI")
                            .font(.headline)
                        if CloudAIPrivacy.isCloudAIAvailable {
                            Text("This development build can use cloud AI only after you allow sharing in Settings.")
                            Text(CloudAIPrivacy.disclosureMessage)
                        } else {
                            Text("Cloud AI coaching is disabled in this version. Sleep tracking and on-device guidance remain available without sending summaries to an AI provider.")
                        }
                    }
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)

                    section("Cloud & Family", text: "Reviewing records counts them on this device and creates a private profile ID if needed. It does not upload records, invite anyone or enable sync. Cloud AI coaching has a separate permission.")

                    #if DEBUG
                    section("Caregiver Update", text: "Use only synthetic data. Shared test profiles and sleep logs sync with the development server. With alerts on, it also receives your device token, time zone and Quiet Hours. Deleting local data does not erase shared server records.")
                    #endif

                    section("Deleting local data", text: "Delete All Local Data removes this app's profile, photo, sleep records, private caches, and saved coaching from this device. It also stops future cloud AI requests. It cannot recall information previously sent to Google.")

                    section("Device backups", text: "Your device's backup settings may include the app's encrypted files and Keychain items. Earlier backups can retain copies after local deletion.")
                }
                .padding(20)
            }
            .navigationTitle("How Your Data Is Used")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("privacy.dataHandling.done")
                }
            }
        }
        .accessibilityIdentifier("privacy.dataHandling.sheet")
    }

    private func section(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Text(text).font(.subheadline)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct QuietHoursEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: QuietHours
    let save: (QuietHours) -> Void

    private func time(_ key: WritableKeyPath<QuietHours, Int>) -> Binding<Date> {
        Binding(get: { QuietHours.clock(draft[keyPath: key]) }, set: { date in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            draft[keyPath: key] = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Quiet Hours", isOn: $draft.enabled)
                        .accessibilityIdentifier("quietHours.enabled")
                    DatePicker("Starts", selection: time(\.start), displayedComponents: .hourAndMinute)
                    DatePicker("Ends", selection: time(\.end), displayedComponents: .hourAndMinute)
                } footer: {
                    if draft.start == draft.end {
                        Text("Choose different start and end times.").foregroundStyle(.red)
                    } else {
                        Text("All reminders, including custom alarms, are skipped during these local hours. They won’t arrive later.")
                    }
                }
            }
            .environment(\.timeZone, .gmt)
            .scrollContentBackground(.hidden)
            .background(HomeColor.stage.ignoresSafeArea())
            .tint(HomeColor.accent)
            .navigationTitle("Quiet Hours")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save(draft)
                        dismiss()
                    }
                    .disabled(draft.start == draft.end)
                }
            }
        }
    }
}

@MainActor
private struct AlarmLabelEditor: View {
    let draft: AlarmLabelDraft
    let save: (String, AlarmLabelDraft) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var text: String
    @State private var saveError: String?
    @FocusState private var editing: Bool

    init(draft: AlarmLabelDraft, save: @escaping (String, AlarmLabelDraft) throws -> Void) {
        self.draft = draft
        self.save = save
        _text = State(initialValue: draft.original)
    }

    private func suggestion(_ title: String, icon: String) -> some View {
        let selected = text == title
        return Button {
            text = title
            editing = false
        } label: {
            Label(title, systemImage: selected ? "checkmark" : icon)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(selected ? HomeColor.primaryInk : HomeColor.accent)
                .background(selected ? HomeColor.primary : HomeColor.inset, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func commit() {
        do {
            try save(text, draft)
            dismiss()
        } catch {
            saveError = (error as? SecureStorageFailure)?.message ?? "Couldn’t save the label."
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: "tag.fill").foregroundStyle(HomeColor.accent).accessibilityHidden(true)
                        TextField("e.g. Get pajamas ready", text: Binding(
                            get: { text }, set: { text = String($0.prefix(AlarmLabelDraft.limit)) }
                        ))
                        .focused($editing)
                        .submitLabel(.done)
                        .onSubmit(commit)
                        .accessibilityLabel("Alarm label")
                        .accessibilityIdentifier("reminders.label.text")
                        if !text.isEmpty {
                            Button { text = "" } label: {
                                Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                            }
                            .foregroundStyle(HomeColor.muted)
                            .accessibilityLabel("Clear label")
                        }
                    }
                    .padding(.leading, 14).padding(.trailing, 6)
                    .frame(minHeight: 56)
                    .background(HomeColor.card, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(editing ? HomeColor.accent : HomeColor.line))
                    HStack(alignment: .top) {
                        Text("Shown in your daily alarm when previews are visible.")
                        Spacer()
                        Text("\(text.count)/\(AlarmLabelDraft.limit)").monospacedDigit()
                    }
                    .font(.footnote).foregroundStyle(HomeColor.muted)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: type >= .xxLarge ? 1 : 2),
                              spacing: 10) {
                        suggestion("Nap prep", icon: "cloud.fill")
                        suggestion("Bath time", icon: "drop.fill")
                        suggestion("Bedtime", icon: "moon.stars.fill")
                        suggestion("Sleep log", icon: "square.and.pencil")
                    }
                    if let saveError { Text(saveError).font(.footnote).foregroundStyle(.red) }
                }
                .padding(20)
            }
            .background(HomeColor.stage.ignoresSafeArea())
            .navigationTitle("Alarm label")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: commit).accessibilityIdentifier("reminders.label.save")
                }
            }
        }
        .tint(HomeColor.accent)
        .presentationDetents(type >= .xxLarge ? [.large] : [.height(340), .large])
        .presentationDragIndicator(.visible)
    }
}

@MainActor
private struct ReminderSettings: View {
    @ObservedObject var reminders: SmartReminders
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage("reminderAlarmMinute") private var alarm = 9 * 60
    @AppStorage("quietHours") private var quiet = QuietHours()

    @State private var pendingAlarm: ReminderSchedule.AlarmPrompt?
    @State private var editingLabel: AlarmLabelDraft?

    @ViewBuilder private var labelRow: some View {
        if let label = reminders.alarmLabel {
            Button { editingLabel = label } label: {
                HStack {
                    Text("Label").foregroundStyle(HomeColor.ink)
                    Spacer()
                    Label(label.original.isEmpty ? "Add label" : label.original,
                          systemImage: label.original.isEmpty ? "plus" : "tag.fill")
                        .font(.subheadline.weight(.medium)).lineLimit(1)
                        .foregroundStyle(HomeColor.accent)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(HomeColor.inset, in: Capsule())
                }
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("reminders.alarmLabel")
        }
    }

    private func chooseAlarm(_ style: AlarmStyle) {
        if style == .sound, let prompt = reminders.alarmPrompt {
            pendingAlarm = prompt
        } else {
            reminders.configureAlarm(style)
        }
    }

    private func option(_ kind: ReminderKind, _ description: String) -> some View {
        Toggle(isOn: Binding(
            get: { reminders.enabled.contains(kind) },
            set: { enabled in
                if kind == .alarm, enabled {
                    chooseAlarm(reminders.alarmStyle)
                } else {
                    reminders.set(kind, enabled: enabled)
                }
            }
        )) {
            VStack(alignment: .leading, spacing: 4) {
                Text(kind.title)
                Text(description).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier(kind.id)
    }

    @ViewBuilder private var soundAccess: some View {
        if reminders.canPlaySounds {
            LabeledContent("iOS notification sounds", value: "Allowed")
                .accessibilityIdentifier("reminders.sound.allowed")
        } else if reminders.authorization == .provisional {
            Button("Allow audible notifications") { reminders.refreshPermission(request: true) }
        } else if reminders.authorization == .authorized || reminders.authorization == .ephemeral {
            VStack(alignment: .leading, spacing: 6) {
                Text("iOS hasn’t enabled sounds for this app. Notifications may arrive silently.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Open Notification Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
            }
            .accessibilityIdentifier("reminders.sound.blocked")
        }
    }

    @ViewBuilder private var alarmLockScreen: some View {
        if let settings = reminders.notificationSettings,
           settings.authorizationStatus == .authorized || settings.authorizationStatus == .ephemeral {
            if settings.lockScreenSetting == .disabled {
                Button("Lock Screen alerts are off. Open iOS Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
                .accessibilityIdentifier("reminders.lockScreen.blocked")
            } else if settings.lockScreenSetting == .enabled {
                DisclosureGroup {
                    if settings.timeSensitiveSetting == .enabled {
                        LabeledContent("Time Sensitive", value: reminders.canUseTimeSensitiveAlarm ? "Allowed" : "Off")
                        Text("A time-sensitive alarm can sound during Focus if you allow it. Quiet Hours still apply.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if settings.timeSensitiveSetting == .disabled {
                        Button("Time Sensitive is off. Open iOS Settings") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                        }
                    } else {
                        LabeledContent("Time Sensitive", value: "Unavailable")
                    }
                    switch settings.showPreviewsSetting {
                    case .always: LabeledContent("Show Previews", value: "Always")
                    case .whenAuthenticated: LabeledContent("Show Previews", value: "When Unlocked")
                    case .never: LabeledContent("Show Previews", value: "Never")
                    @unknown default: EmptyView()
                    }
                    if settings.scheduledDeliverySetting == .enabled {
                        Text("Scheduled Summary may delay notifications from this app.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("If you see only a count, tap it to expand notifications. Settings → Notifications → Display As controls the layout for all apps.")
                        .font(.footnote).foregroundStyle(.secondary)
                } label: {
                    LabeledContent("iOS Lock Screen", value: "Allowed")
                }
                .accessibilityIdentifier("reminders.lockScreen.allowed")
            }
        }
    }

    #if DEBUG
    @ViewBuilder private var soundCheck: some View {
        if let delivery = reminders.soundCheckDate {
            Text("Lock your iPhone now. Test scheduled for \(delivery.formatted(date: .omitted, time: .standard)).")
                .font(.footnote)
            Button("Cancel sound test") { reminders.cancelSoundCheck() }
        } else {
            Menu("Test sound in 10 seconds") {
                Button("SoftPing") { reminders.testSound(system: false) }
                Button("iPhone Default") { reminders.testSound(system: true) }
            }
            .accessibilityIdentifier("reminders.testSound")
            if let message = reminders.soundCheckMessage {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
    #endif

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if reminders.authorization == .denied {
                        Button("Allow Notifications in Settings") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                        }
                    } else if reminders.authorization == .notDetermined && !reminders.enabled.isEmpty {
                        Button("Allow Notifications") { reminders.refreshPermission(request: true) }
                    }
                    if reminders.failed {
                        Button("Couldn’t schedule reminders. Retry") { reminders.refreshPermission() }
                    }
                    if reminders.notificationCenterDisabled && reminders.authorization != .denied {
                        Button("Enable Notification Center in Settings") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                        }
                    }
                    if !reminders.enabled.contains(.alarm) || reminders.alarmStyle == .silent {
                        soundAccess
                    }
                    LabeledContent("Quiet Hours", value: quiet.summary)
                } footer: {
                    Text("Routine reminders use a soft chime and pause during sleep. Sleep log checks stay silent. Quiet Hours skip all reminders. Silent mode and Focus may mute sounds.")
                }
                Section("Sleep routine") {
                    option(.morning, "30 minutes after your usual wake time if no wake is logged.")
                    option(.nap, "15 minutes before the next estimated nap window.")
                    option(.bedtime, "30 minutes before the bedtime suggested on Home, or your usual bedtime if no estimate is available.")
                    option(.review, "Check a long open sleep log without waking your baby.")
                    Text("Set usual wake and bedtime in your baby’s profile. Nap reminders use today’s plan.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Check-ins") {
                    option(.daily, "Once each evening at 8 PM.")
                    option(.weekly, "When a new weekly review is ready. Requires cloud coaching.")
                        .disabled(!CloudAIPrivacy.isCloudAIAvailable && !reminders.enabled.contains(.weekly))
                    #if DEBUG
                    NavigationLink("Caregiver Update") { FamilySharingView() }
                    Text("Development only · Use synthetic accounts and sleep records.").font(.footnote).foregroundStyle(.secondary)
                    #endif
                }
                Section {
                    option(.alarm, reminders.alarmStyle == .sound ? "Daily · Soft chime" : "Daily · Silent")
                    if reminders.enabled.contains(.alarm) {
                        Picker("Notification style", selection: Binding(
                            get: { reminders.alarmStyle }, set: { chooseAlarm($0) }
                        )) {
                            Text("Sound").tag(AlarmStyle.sound)
                            Text("Silent").tag(AlarmStyle.silent)
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("reminders.alarmStyle")
                        DatePicker("Time", selection: Binding(
                            get: { QuietHours.clock(alarm) },
                            set: { date in
                                var calendar = Calendar(identifier: .gregorian)
                                calendar.timeZone = .gmt
                                alarm = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
                                reminders.reconcile()
                            }), displayedComponents: .hourAndMinute)
                            .environment(\.timeZone, .gmt)
                        labelRow
                        VStack(alignment: .leading, spacing: 4) {
                            if quiet.contains(minute: alarm) {
                                Text("This time falls within Quiet Hours. Choose another time to receive the reminder.")
                            } else if reminders.alarmStyle == .sound && reminders.alarmPrompt != nil {
                                Text("Paused to keep your baby’s sleep undisturbed.")
                            } else if let next = reminders.nextAlarm {
                                Text("Scheduled by iOS · \(next.formatted(date: .abbreviated, time: .shortened))")
                                if reminders.confirmedAlarmLevel == .timeSensitive {
                                    Label("Time Sensitive", systemImage: "bell.badge")
                                        .accessibilityIdentifier("reminders.alarm.timeSensitive")
                                }
                            } else {
                                Text("No alarm confirmed by iOS yet.")
                            }
                        }
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("reminders.alarmStatus")
                        if reminders.alarmStyle == .sound {
                            soundAccess
                            alarmLockScreen
                            #if DEBUG
                            if reminders.canPlaySounds { soundCheck }
                            #endif
                        }
                        if reminders.alarmStyle == .sound, let prompt = reminders.alarmPrompt, !quiet.contains(minute: alarm) {
                            Button("Allow during this sleep") { pendingAlarm = prompt }
                                .accessibilityIdentifier("reminders.allowDuringSleep")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(HomeColor.stage.ignoresSafeArea())
            .tint(HomeColor.accent)
            .onAppear { reminders.refreshPermission() }
            .sheet(item: $editingLabel) { draft in
                AlarmLabelEditor(draft: draft, save: reminders.saveAlarmLabel)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                editingLabel = nil
            }
            .alert("Your baby is sleeping", isPresented: Binding(
                get: { pendingAlarm != nil }, set: { if !$0 { pendingAlarm = nil } }
            ), presenting: pendingAlarm) { prompt in
                Button("Use Silent Reminder") { reminders.configureAlarm(.silent, confirming: prompt) }
                Button("Keep Sound On") { reminders.configureAlarm(.sound, confirming: prompt) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("The chime might wake your baby. Would you prefer a silent reminder? Sound needs your approval for each sleep. Quiet Hours always apply.")
            }
            .navigationTitle("Smart Reminders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
