//
//  SettingView.swift
//  BabySleepTracker
//
//  Created by MacBook on 6.06.2026.
//

import Foundation
import SwiftUI
import PhotosUI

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
            .preferredColorScheme(scheme)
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
    // Session-only preview controls. No notification scheduling is connected.
    @State private var napRemindersOn = true
    @State private var smartSuggestionsOn = true
    @State private var selectedPhoto: PhotosPickerItem? = nil
    @State private var avatarImage: UIImage? = nil
    @State private var showProfileEdit = false
    @State private var showDarkInterval = false
    @State private var showDataHandling = false
    @State private var showDeleteConfirmation = false
    @State private var showCloudAIConsent = false
    @State private var cloudAIEnabled = CloudAIPrivacy.shared.hasConsent
    @State private var storageError: String? = nil
    @State private var avatarImportTask: Task<Void, Never>? = nil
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
        .onReceive(NotificationCenter.default.publisher(for: .sleepRecordsDidChange)
            .receive(on: RunLoop.main)) { _ in
            loadRecords()
        }
        .onReceive(NotificationCenter.default.publisher(for: .secureDataStoreDidChange)
            .receive(on: RunLoop.main)) { _ in
            loadRecords()
        }
        .onDisappear { avatarImportTask?.cancel() }
        #if DEBUG
        .sheet(isPresented: $showFamilyDemo) { FamilyDemoView(demo: $familyDemo) }
        #endif
        .sheet(isPresented: $showProfileEdit) {
            ProfileEditSheet()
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
                HomeArt.plan.image(size: 44)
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
        let photo = avatar
        let age = babyAgeText
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                              : AnyLayout(HStackLayout(spacing: 14))
        return HistoryCard(hero: true) {
            layout {
                PhotosPicker(selection: $selectedPhoto, matching: .images, photoLibrary: .shared()) {
                    photo
                }
                .accessibilityLabel("Change profile photo")
                .accessibilityIdentifier("settings.photo")
                .onChange(of: selectedPhoto) { importAvatar($0) }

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
            .accessibilityIdentifier("settings.routine")
        }
    }

    private var avatar: some View {
        ZStack {
            Circle().fill(HomeColor.inset)
            if let avatarImage {
                Image(uiImage: avatarImage)
                    .resizable().scaledToFill()
                    .frame(width: 68, height: 68)
                    .clipShape(Circle())
            } else {
                HomeArt.sleepCloud.image(size: 60)
            }
        }
        .frame(width: 68, height: 68)
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "camera.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(HomeColor.primaryInk)
                .frame(width: 24, height: 24)
                .background(HomeColor.primary, in: Circle())
                .overlay(Circle().strokeBorder(HomeColor.card, lineWidth: 2))
        }
        .contentShape(Circle())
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
            heading("Appearance")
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
            heading("Reminders")
            Toggle(isOn: $napRemindersOn) {
                HStack(spacing: 10) {
                    HomeArt.nap.image(size: 36)
                    Text("Nap reminders").homeFont(15, weight: .medium, relativeTo: .subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("settings.napReminders")
            divider
            Toggle(isOn: $smartSuggestionsOn) {
                rowLabel("Smart suggestions", icon: "sparkles")
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("settings.smartSuggestions")
            note("Preview only. No notifications are sent, and these choices reset when the app restarts.")
        }
    }

    // MARK: - Privacy

    private var privacySection: some View {
        HistoryCard {
            heading("Privacy & data")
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
            divider
            Button { showDataHandling = true } label: {
                HStack {
                    rowLabel("How Your Data Is Used", icon: "checkmark.shield")
                    Image(systemName: "chevron.right")
                        .homeFont(12, weight: .semibold)
                        .foregroundStyle(HomeColor.accent)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("privacy.dataHandling")
            #if DEBUG
            divider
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
            heading("Last 7 days")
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

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .homeFont(17, weight: .semibold, relativeTo: .headline)
            .foregroundStyle(HomeColor.heading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    private var divider: some View {
        HomeColor.line.frame(height: 1).padding(.leading, 46)
    }

    private func rowLabel(_ title: LocalizedStringKey, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(HomeColor.accent)
                .frame(minWidth: 34, minHeight: 34)
                .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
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

                    section("Deleting local data", text: "Delete All Local Data removes this app's profile, photo, sleep records, private caches, and saved coaching from this device. It also stops future cloud AI requests. It cannot recall information previously sent to Google.")

                    section("Device backups", text: "Your device's backup settings may include the app's encrypted files and Keychain items. Earlier backups can retain copies after local deletion. Cloud sync and shared caregiver accounts are not available in this version.")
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
