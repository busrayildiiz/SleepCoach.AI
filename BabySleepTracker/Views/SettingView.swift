//
//  SettingView.swift
//  BabySleepTracker
//
//  Created by MacBook on 6.06.2026.
//

import Foundation
import SwiftUI
import PhotosUI

@MainActor
struct SettingsView: View {
    @Environment(\.isTabActive) private var isTabActive
    @Environment(\.dynamicTypeSize) private var typeSize

    #if DEBUG
    @State private var familyDemo = FamilyDemo()
    @State private var showFamilyDemo = false
    #endif
    @State private var records: [SleepRecord] = []
    @AppStorage("napReminders") private var napRemindersOn = true
    @AppStorage("smartSuggestions") private var smartSuggestionsOn = true
    @State private var selectedPhoto: PhotosPickerItem? = nil
    @State private var avatarImage: UIImage? = nil
    @State private var showAppearanceSheet = false
    @State private var showProfileEdit = false
    @State private var showDataHandling = false
    @State private var showCloudSettings = false
    @State private var showDeleteConfirmation = false
    @State private var showCloudAIConsent = false
    @State private var cloudAIEnabled = CloudAIPrivacy.shared.hasConsent
    @State private var storageError: String? = nil
    @State private var avatarImportTask: Task<Void, Never>? = nil
    @SecureStorage("babyName") private var babyName: String = "Baby"
    @AppStorage("appAppearance") private var appAppearance: String = "system"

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

    private var appearanceLabel: String {
        switch appAppearance {
        case "light": return "Light"
        case "dark":  return "Dark"
        default:      return "System"
        }
    }

    // MARK: - Body

    var body: some View {
        let accounting = SleepAccounting(records: records, now: Date(), calendar: .current)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Settings")
                    .homeFont(28, weight: .bold, relativeTo: .title)
                    .foregroundStyle(HomeColor.heading)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 6)
                profileCard
                sleepInsightCard(change: weekVsLastWeek(accounting))
                atAGlanceCard(averageNap: avgDailyNap(accounting), frequency: recordingFrequency(accounting))
                napRemindersSection
                babyProfileSection
                cloudSection
                preferencesAndQuickActions
                privacySection
                supportSection
            }
            .padding(.horizontal, 13)
            .padding(.top, 18)
            .padding(.bottom, 32)
            .accessibilityElement(children: .contain)
            .accessibilityHidden(!isTabActive)
        }
        .accessibilityIdentifier("settings.scroll")
        .background(HomeColor.stage.ignoresSafeArea())
        .foregroundStyle(HomeColor.ink)
        .fontDesign(.rounded)
        .tint(HomeColor.accent)
        .onAppear { loadRecords() }
        .onReceive(NotificationCenter.default.publisher(for: .sleepRecordsDidChange)
            .receive(on: RunLoop.main)) { _ in
            loadRecords()
        }
        .onReceive(NotificationCenter.default.publisher(for: .secureDataStoreDidChange)
            .receive(on: RunLoop.main)) { _ in
            loadRecords()
        }
        .onDisappear { avatarImportTask?.cancel() }
        .confirmationDialog("Appearance", isPresented: $showAppearanceSheet, titleVisibility: .visible) {
            Button("System") { appAppearance = "system" }
            Button("Light")  { appAppearance = "light" }
            Button("Dark")   { appAppearance = "dark" }
            Button("Cancel", role: .cancel) { }
        }
        .sheet(isPresented: $showProfileEdit) {
            ProfileEditSheet(avatarImage: avatarImage)
        }
        .sheet(isPresented: $showCloudSettings) {
            CloudSettingsView()
        }
        #if DEBUG
        .sheet(isPresented: $showFamilyDemo) { FamilyDemoView(demo: $familyDemo) }
        #endif
        .sheet(isPresented: $showDataHandling) {
            DataHandlingSheet()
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

    // MARK: - Profile and sleep summary

    private var profileCard: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 14))

        return layout {
            PhotosPicker(selection: $selectedPhoto, matching: .images, photoLibrary: .shared()) {
                SettingsAvatar(image: avatarImage)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(HomeColor.primaryInk)
                            .frame(width: 25, height: 25)
                            .background(HomeColor.primary, in: Circle())
                            .overlay { Circle().strokeBorder(HomeColor.card, lineWidth: 2) }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Change profile photo")
            .accessibilityIdentifier("settings.photo")
            .onChange(of: selectedPhoto) { importAvatar($0) }

            Button { showProfileEdit = true } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(babyName) & You")
                            .homeFont(19, weight: .bold, relativeTo: .headline)
                            .foregroundStyle(HomeColor.heading)
                        Text("Keep tracking, keep growing")
                            .homeFont(13, relativeTo: .footnote)
                            .foregroundStyle(HomeColor.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    chevron
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Edit profile")
            .accessibilityIdentifier("settings.editProfile")
        }
        .padding(16)
        .modifier(HomeCardSurface())
    }

    private func sleepInsightCard(change: Int?) -> some View {
        let message = change.map { change in
            if change == 0 { return "Recorded sleep was the same across the last two weeks." }
            return "Recorded sleep was \(abs(change))% \(change > 0 ? "longer" : "shorter") over the last seven days than the previous seven."
        } ?? "Weekly comparisons need confirmed recording coverage."
        return SettingsTip(title: "Sleep Insight", message: message)
    }

    private func atAGlanceCard(averageNap: (minutes: Int, days: Int)?, frequency: String) -> some View {
        let layout = typeSize >= .xLarge
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                SettingsArt.overview.image(size: 30)
                Text("\(babyName) at a Glance")
                    .homeFont(16, weight: .semibold, relativeTo: .headline)
                    .foregroundStyle(HomeColor.heading)
                    .accessibilityAddTraits(.isHeader)
            }
            layout {
                glanceCell("Age", value: babyAgeText)
                glanceCell("Avg recorded naps", value: averageNap.map {
                    "\(TimeFormat.minutes($0.minutes)) · \($0.days) d"
                } ?? "Unknown", warm: true)
                glanceCell("Recording frequency", value: frequency)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(15)
        .modifier(HomeCardSurface(overview: true))
    }

    private func glanceCell(_ label: LocalizedStringKey, value: String, warm: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .homeFont(12, weight: .medium, relativeTo: .caption)
                .foregroundStyle(warm ? HomeColor.warm : HomeColor.muted)
            if typeSize < .xLarge { Spacer(minLength: 0) }
            Text(value)
                .homeFont(15, weight: .semibold, relativeTo: .subheadline)
                .monospacedDigit()
                .foregroundStyle(HomeColor.value)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(warm ? HomeColor.breakTile : HomeColor.metric, in: RoundedRectangle(cornerRadius: 13))
        .accessibilityElement(children: .combine)
    }

    // MARK: - Settings

    private var napRemindersSection: some View {
        SettingsSection("NAP & REMINDERS", art: .plan) {
            reminder("Nap Reminders", "Schedule and alerts", icon: "bell", isOn: $napRemindersOn)
                .accessibilityIdentifier("settings.napReminders")
            SettingsDivider()
            reminder("Smart Suggestions", "Get personalized nap tips", icon: "sparkles", isOn: $smartSuggestionsOn)
                .accessibilityIdentifier("settings.smartSuggestions")
            SettingsDivider()
            row("Nap Window", "Set daily nap windows", icon: "calendar")
        }
    }

    private var babyProfileSection: some View {
        SettingsSection("BABY PROFILE") {
            actionRow("\(babyName)'s Profile", "Age, sleep needs, and more", icon: "person.crop.circle") {
                showProfileEdit = true
            }
            SettingsDivider()
            row("Development Info", "Milestones & insights", icon: "list.clipboard")
        }
    }

    private var cloudSection: some View {
        SettingsSection("CLOUD & FAMILY") {
            actionRow("Cloud sync", "This device only · Review records", icon: "cloud") {
                showCloudSettings = true
            }
            .accessibilityIdentifier("settings.cloud")
            #if DEBUG
            SettingsDivider()
            actionRow("Family sharing demo", "Sample accounts only", icon: "person.2") {
                showFamilyDemo = true
            }
            .accessibilityIdentifier("settings.familyDemo")
            #endif
        }
    }

    private var preferencesAndQuickActions: some View {
        let column = typeSize > .large ? GridItem(.flexible()) : GridItem(.adaptive(minimum: 171), spacing: 12)
        return LazyVGrid(columns: [column], alignment: .leading, spacing: 12) {
            SettingsSection("PREFERENCES") {
                actionRow("Appearance", appearanceLabel, icon: "circle.lefthalf.filled") {
                    showAppearanceSheet = true
                }
                .accessibilityIdentifier("settings.appearance")
                SettingsDivider()
                row("Language", "English", icon: "globe")
                SettingsDivider()
                row("Quiet Hours", "10 PM – 7 AM · Off", icon: "bell.slash")
            }

            SettingsSection("QUICK ACTIONS") {
                row("Export Sleep", "PDF / CSV", icon: "square.and.arrow.up")
                SettingsDivider()
                row("Widget Settings", "Lock & Home Screen", icon: "square.grid.2x2")
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private var privacySection: some View {
        SettingsSection("PRIVACY & DATA") {
            VStack(alignment: .leading, spacing: 6) {
                if CloudAIPrivacy.isCloudAIAvailable {
                    Toggle("Cloud AI coaching", isOn: Binding(
                        get: { cloudAIEnabled },
                        set: { allowed in
                            if allowed { showCloudAIConsent = true }
                            else { updateCloudAIConsent(allowed: false) }
                        }
                    ))
                    .homeFont(15, weight: .semibold)
                    .foregroundStyle(HomeColor.heading)
                    Text("Optional sleep summaries are shared with Google Gemini only after you allow it. You can turn this off at any time.")
                } else {
                    Text("On-device guidance")
                        .homeFont(15, weight: .semibold)
                        .foregroundStyle(HomeColor.heading)
                    Text("Cloud AI coaching is not enabled in this version. Sleep tracking and on-device guidance remain available.")
                }
            }
            .homeFont(13, relativeTo: .footnote)
            .foregroundStyle(HomeColor.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)

            Divider()
            Button(role: .destructive) {
                showDeleteConfirmation = true
            } label: {
                Label("Delete All Local Data", systemImage: "trash")
                    .homeFont(15, weight: .medium)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("deleteAllLocalData")
        }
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

    private func importAvatar(_ item: PhotosPickerItem?) {
        avatarImportTask?.cancel()
        guard let item else { return }
        let generation = SecureDataStore.shared.generation
        avatarImportTask = Task { @MainActor in
            do {
                guard let data = try await item.loadTransferable(type: Data.self),
                      !Task.isCancelled,
                      let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return }
                // Render a bounded copy: imported location/camera metadata never
                // enters the private store or an outbound AI request.
                let scale = min(1, 512 / max(image.size.width, image.size.height))
                let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                    image.draw(in: CGRect(origin: .zero, size: size))
                }
                guard let sanitized = rendered.pngData(), !Task.isCancelled else { return }
                try SecureDataStore.shared.write(["avatarImageData": sanitized], ifGeneration: generation)
                avatarImage = rendered
            } catch {
                guard !Task.isCancelled else { return }
                storageError = SecureDataStore.shared.failureMessage
                    ?? "Your photo could not be saved. Please try again."
            }
        }
    }

    private func deleteLocalData() {
        avatarImportTask?.cancel()
        // Permission is withdrawn immediately, even if secure deletion needs retry.
        UserDefaults.standard.set(false, forKey: "cloudAISharingEnabled")
        SleepCoachOrchestrator.shared.clearPrivateState()
        do {
            try SecureDataStore.shared.eraseAll()
            records = []
            avatarImage = nil
            selectedPhoto = nil
            cloudAIEnabled = false
            UserDefaults.standard.set(false, forKey: "onboardingComplete")
            UserDefaults.standard.set(false, forKey: "authComplete")
        } catch {
            storageError = SecureDataStore.shared.failureMessage
                ?? "Your data could not be deleted. Please try again."
        }
    }

    // MARK: - Support

    private var supportSection: some View {
        SettingsSection("SUPPORT") {
            row("Help Center", "Articles and guides", icon: "questionmark.circle")
            SettingsDivider()
            row("Contact Us", "We're here to help", icon: "message")
            SettingsDivider()
            actionRow("How Your Data Is Used", "Storage, sharing, and deletion", icon: "checkmark.shield") {
                showDataHandling = true
            }
            .accessibilityIdentifier("privacy.dataHandling")
            SettingsDivider()
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            row("About", version.map { "Version \($0)" } ?? "SleepCoach.AI", icon: "info.circle")
        }
    }

    // MARK: - Rows

    private var chevron: some View {
        Image(systemName: "chevron.forward")
            .font(.caption.weight(.semibold))
            .foregroundStyle(HomeColor.accent)
            .accessibilityHidden(true)
    }

    private func actionRow(_ title: String, _ subtitle: String, icon: String,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                row(title, subtitle, icon: icon)
                chevron
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func row(_ title: String, _ subtitle: String, icon: String) -> some View {
        HStack(spacing: 9) {
            SettingsSymbol(name: icon)
            rowText(title, subtitle)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func rowText(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .homeFont(15, weight: .semibold, relativeTo: .subheadline)
                .foregroundStyle(HomeColor.heading)
            Text(subtitle)
                .homeFont(12, relativeTo: .footnote)
                .foregroundStyle(HomeColor.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func reminder(_ title: String, _ subtitle: String, icon: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 9) {
                if !typeSize.isAccessibilitySize { SettingsSymbol(name: icon) }
                rowText(title, subtitle)
            }
        }
        .frame(minHeight: 44)
        .padding(.vertical, 8)
        .accessibilityLabel(Text(title))
        .accessibilityHint(Text(subtitle))
    }

    private var babyAgeText: String {
           let birthDate: Date?
           if let saved = SecureDataStore.shared.object(forKey: "babyBirthDate") as? Date {
               birthDate = saved
           } else if let seconds = SecureDataStore.shared.object(forKey: "babyBirthDate") as? Double {
               birthDate = Date(timeIntervalSince1970: seconds)
           } else {
               birthDate = nil
           }
           guard let birth = birthDate else { return "—" }
           let months = Calendar.current.dateComponents([.month], from: birth, to: Date()).month ?? 0
           if months < 1 { return "Newborn" }
           if months < 24 { return "\(months) months" }
           return "\(months / 12) years"
       }
}

// MARK: - Shared settings and profile styling

enum SettingsArt: String {
    case nap = "SettingsNap"
    case coach = "SettingsCoach"
    case overview = "SettingsOverview"
    case plan = "SettingsPlan"
    case wake = "SettingsWake"
    case night = "SettingsNight"

    func image(size: CGFloat) -> some View {
        Image(rawValue)
            .renderingMode(.original)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct SettingsTip: View {
    let title: LocalizedStringKey
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            SettingsArt.coach.image(size: 34)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .homeFont(15, weight: .semibold, relativeTo: .headline)
                    .foregroundStyle(HomeColor.heading)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .homeFont(13, relativeTo: .subheadline)
                    .foregroundStyle(HomeColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(15)
        .background(HomeColor.coach, in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(HomeColor.coachLine) }
    }
}

struct SettingsAvatar: View {
    let image: UIImage?

    var body: some View {
        ZStack {
            Circle().fill(HomeColor.inset)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                SettingsArt.nap.image(size: 46)
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

struct SettingsSection<Content: View>: View {
    let title: LocalizedStringKey
    let art: SettingsArt?
    let content: Content

    init(_ title: LocalizedStringKey, art: SettingsArt? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.art = art
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let art { art.image(size: 28) }
                Text(title)
                    .tracking(1)
                    .homeFont(11.5, weight: .bold, relativeTo: .caption)
                    .foregroundStyle(HomeColor.accent)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.bottom, 4)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 15)
        .padding(.top, 15)
        .padding(.bottom, 6)
        .modifier(HomeCardSurface())
    }
}

struct SettingsSymbol: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(HomeColor.accent)
            .frame(width: 32, height: 32)
            .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 11))
            .accessibilityHidden(true)
    }
}

struct SettingsDivider: View {
    var body: some View {
        Divider().padding(.leading, 41)
    }
}

private struct DataHandlingSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    section("On this device", text: "Your profile, photo, sleep and wake records, and saved coaching are stored in encrypted files. The encryption key is kept in the device's Keychain. Photo location and camera metadata are removed before the photo is saved.")

                    section("App preferences", text: "Appearance and general feature preferences are saved as ordinary app settings. These settings do not contain your profile, photo, or sleep history.")

                    if CloudAIPrivacy.isCloudAIAvailable {
                        section("Cloud AI", text: "This development build can use cloud AI only after you allow sharing in Settings.\n\n" + CloudAIPrivacy.disclosureMessage)
                    } else {
                        section("Cloud AI", text: "Cloud AI coaching is disabled in this version. Sleep tracking and on-device guidance remain available without sending summaries to an AI provider.")
                    }

                    section("Cloud sync and family sharing", text: "Reviewing records counts them on this device and creates a private profile ID if needed. It does not upload records or invite anyone. Cloud sync requires its own permission, separate from Cloud AI coaching.")

                    section("Deleting local data", text: "Delete All Local Data removes this app's profile, photo, sleep records, private caches, and saved coaching from this device. It also stops future cloud AI requests. It does not delete a cloud account, remove shared records from other devices or recall information previously sent to Google.")

                    section("Device backups", text: "Your device's backup settings may include the app's encrypted files and Keychain items. Earlier backups can retain copies after local deletion. Device backups are separate from SleepCoach cloud sync.")
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 16)
            }
            .background(HomeColor.stage.ignoresSafeArea())
            .toolbarBackground(HomeColor.stage, for: .navigationBar)
            .navigationTitle("How Your Data Is Used")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("privacy.dataHandling.done")
                }
            }
        }
        .tint(HomeColor.accent)
        .accessibilityIdentifier("privacy.dataHandling.sheet")
    }

    private func section(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .homeFont(17, weight: .semibold, relativeTo: .headline)
                .foregroundStyle(HomeColor.heading)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .homeFont(15, relativeTo: .subheadline)
                .foregroundStyle(HomeColor.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .modifier(HomeCardSurface())
    }
}
