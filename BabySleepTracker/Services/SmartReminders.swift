import SwiftUI
import UserNotifications

struct QuietHours: RawRepresentable, Equatable {
    var enabled: Bool
    var start: Int
    var end: Int

    init(enabled: Bool = false, start: Int = 22 * 60, end: Int = 7 * 60) {
        self.enabled = enabled
        self.start = start
        self.end = end
    }

    // Store local wall-clock minutes together so a save cannot leave a partial range.
    var rawValue: String { "\(enabled):\(start):\(end)" }

    init?(rawValue: String) {
        let parts = rawValue.components(separatedBy: ":")
        guard parts.count == 3, let enabled = Bool(parts[0]),
              let start = Int(parts[1]), let end = Int(parts[2]),
              (0..<1440).contains(start), (0..<1440).contains(end), start != end else { return nil }
        self.init(enabled: enabled, start: start, end: end)
    }

    func contains(_ date: Date, calendar: Calendar) -> Bool {
        let minute = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        return contains(minute: minute)
    }

    func contains(minute: Int) -> Bool {
        guard enabled else { return false }
        return start < end ? (start..<end).contains(minute) : minute >= start || minute < end
    }

    // A fixed reference day in GMT keeps every clock minute selectable, even on DST changes.
    static func clock(_ minute: Int) -> Date {
        Date(timeIntervalSinceReferenceDate: TimeInterval(minute * 60))
    }

    var summary: String {
        guard enabled else { return "Off" }
        let formatter = DateFormatter()
        formatter.timeZone = .gmt
        formatter.timeStyle = .short
        return "\(formatter.string(from: Self.clock(start))) – \(formatter.string(from: Self.clock(end)))"
    }
}

enum AlarmStyle: String {
    case sound, silent
    static let key = "reminderAlarmStyle"

    static func load(from defaults: UserDefaults) -> Self {
        if let raw = defaults.string(forKey: key), let style = Self(rawValue: raw) { return style }
        // Keep a previously enabled silent alarm quiet across the upgrade.
        return defaults.bool(forKey: ReminderKind.alarm.key) ? .silent : .sound
    }
}

// A parent can put private information here. Keep it out of UserDefaults and
// never let a draft from before a lock or profile reset overwrite new data.
struct AlarmLabelDraft: Identifiable {
    static let key = "customAlarmLabel_v1"
    static let limit = 40
    let id: UUID
    let original: String

    init?(store: SecureDataStore) {
        let generation = store.generation
        let value = store.string(forKey: Self.key) ?? ""
        guard store.isAvailable, store.generation == generation else { return nil }
        id = generation
        original = value
    }

    static func clean(_ text: String) -> String {
        let words = text.split(whereSeparator: \.isWhitespace)
        return String(words.joined(separator: " ").prefix(limit)).trimmingCharacters(in: .whitespaces)
    }

    func save(_ text: String, to store: SecureDataStore) throws {
        guard store.isAvailable, store.generation == id,
              (store.string(forKey: Self.key) ?? "") == original else { throw SecureStorageFailure.staleOperation }
        let value = Self.clean(text)
        guard value != original else { return }
        if value.isEmpty {
            try store.write([:], removing: [Self.key], ifGeneration: id)
        } else {
            try store.write([Self.key: value], ifGeneration: id)
        }
    }
}

enum ReminderKind: String, CaseIterable, Identifiable {
    case morning, nap, bedtime, review, daily, weekly, alarm
    var id: String { "sleepcoach.reminder." + rawValue }
    var key: String { self == .nap ? "napReminders" : id + ".enabled" }

    var title: String {
        switch self {
        case .morning: return "Morning Wake"
        case .nap: return "Nap Approaching"
        case .bedtime: return "Bedtime Approaching"
        case .review: return "Still Sleeping?"
        case .daily: return "Daily Check-in"
        case .weekly: return "Weekly Insight"
        case .alarm: return "Custom Alarm"
        }
    }

    func playsSound(alarmStyle: AlarmStyle) -> Bool {
        switch self {
        case .review: return false
        case .alarm: return alarmStyle == .sound
        case .morning, .nap, .bedtime, .daily, .weekly: return true
        }
    }

    var message: String {
        switch self {
        case .morning: return "If your baby is awake, you can add the wake time whenever it suits you."
        case .nap: return "A nap window may be coming up. Let your baby’s cues guide you."
        case .bedtime: return "Bedtime is about 30 minutes away. You can start winding down when your baby seems ready."
        case .review: return "A sleep log is still open. You can check it later without waking your baby."
        case .daily: return "If you have a moment, you can look back at today’s sleep."
        case .weekly: return "Your weekly review is ready whenever you are."
        case .alarm: return "Here’s the reminder you set."
        }
    }
}

// Older builds requested .alert alone. An existing authorization does not
// establish that this installation has ever registered the .sound option.
enum ReminderSoundRegistration {
    static let key = "reminderSoundRequested_v1"

    static func needsUpgrade(authorized: Bool, registered: Bool, enabled: Set<ReminderKind>,
                             alarmStyle: AlarmStyle) -> Bool {
        authorized && !registered && enabled.contains { $0.playsSound(alarmStyle: alarmStyle) }
    }
}

struct ReminderSchedule {
    var dates: [ReminderKind: Date] = [:]
    private var openSleeps: Set<UUID> = []
    var sleeping: Bool { !openSleeps.isEmpty }

    // A confirmation belongs to the current open logs, never to a future sleep.
    struct AlarmPrompt: Identifiable, Equatable {
        let id = UUID()
    }
    private(set) var alarmPrompt: AlarmPrompt?

    mutating func confirmAlarm(_ prompt: AlarmPrompt) -> Bool {
        guard sleeping, alarmPrompt == prompt else { return false }
        alarmPrompt = nil
        return true
    }

    mutating func revokeAlarm() {
        if sleeping { alarmPrompt = AlarmPrompt() }
    }

    init() {}

    // Backgrounding clears private data and can publish one last plan update.
    // Only an accessible store can tell us the profile is actually gone.
    static func refreshed(_ previous: Self?, plan: HomePlanPresentation, store: any PrivateDataStore) -> Self? {
        guard store.isAvailable else { return previous }
        guard plan.readable, store.bool(forKey: "profileSetupComplete_v1") else { return nil }
        var next = Self(plan: plan)
        if let previous, next.openSleeps == previous.openSleeps {
            next.alarmPrompt = previous.alarmPrompt
        }
        return next
    }

    init(plan: HomePlanPresentation) {
        let calendar = plan.calendar
        let routine = plan.evaluation.routine
        if let active = plan.assessment.active {
            openSleeps = [active.record.id]
            revokeAlarm()
            dates[.review] = SleepStateCalculator.reviewDeadline(active.record, routine: routine, calendar: calendar)
            return
        }
        switch plan.assessment.state {
        case .conflicting, .unconfirmed:
            openSleeps = Set(plan.assessment.unresolvedRecords.filter(\.isOngoing).map(\.id))
            revokeAlarm()
            return
        default: break
        }
        if !plan.hasWakeConflict, let estimate = plan.nextNap?.estimate {
            dates[.nap] = (estimate.window?.lowerBound ?? estimate.time).addingTimeInterval(-15 * 60)
        }
        // Use the same recommendation shown on Home, even without a saved routine.
        let recommended = plan.bedtime.estimate?.time
        if let recommended {
            let time = recommended.addingTimeInterval(-30 * 60)
            if time > plan.now { dates[.bedtime] = time }
        }
        if let routine {
            for offset in 0...1 {
                guard let day = calendar.date(byAdding: .day, value: offset, to: plan.now) else { continue }
                if dates[.morning] == nil,
                   offset == 1 || (!plan.hasWakeConflict && plan.assessment.latestWake == nil),
                   let wake = routine.wake(on: day, calendar: calendar),
                   let time = routine.graceBoundary(for: wake), time > plan.now {
                    dates[.morning] = time
                }
                if dates[.bedtime] == nil, offset == 1 || (recommended == nil && plan.bedtime.recordID == nil),
                   let bed = routine.bedtime(on: day, calendar: calendar) {
                    let time = bed.addingTimeInterval(-30 * 60)
                    if time > plan.now { dates[.bedtime] = time }
                }
            }
        }
    }

    #if DEBUG
    func allowsSoundCheck(at now: Date, delivery: Date, quiet: QuietHours, calendar: Calendar) -> Bool {
        !sleeping && !quiet.contains(now, calendar: calendar) && !quiet.contains(delivery, calendar: calendar)
    }
    #endif

    // Match local wall time in the system scheduler. Never postpone a skipped reminder.
    func triggers(enabled: Set<ReminderKind>, quiet: QuietHours, alarm: Int,
                  now: Date, calendar: Calendar, alarmStyle: AlarmStyle = .sound) -> [ReminderKind: DateComponents] {
        var result: [ReminderKind: DateComponents] = [:]
        for (kind, date) in dates where enabled.contains(kind) {
            guard !sleeping || kind == .review, date > now, !quiet.contains(date, calendar: calendar) else { continue }
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            guard let fire = calendar.date(from: parts), fire > now else { continue }
            result[kind] = parts
        }
        for (kind, minute) in [(ReminderKind.daily, 20 * 60), (.alarm, alarm)] {
            guard !sleeping || (kind == .alarm && (alarmStyle == .silent || alarmPrompt == nil)),
                  enabled.contains(kind), (0..<1440).contains(minute),
                  !quiet.contains(minute: minute) else { continue }
            result[kind] = DateComponents(hour: minute / 60, minute: minute % 60)
        }
        return result
    }
}

struct ReminderChanges {
    let remove: [String]
    let add: [ReminderKind: DateComponents]

    init(previous: [ReminderKind: DateComponents]?, desired: [ReminderKind: DateComponents],
         alarmChanged: Bool = false) {
        // On cold launch old system requests can outlive our in-memory schedule.
        func changed(_ kind: ReminderKind) -> Bool {
            previous == nil || previous?[kind] != desired[kind] || (alarmChanged && kind == .alarm)
        }
        remove = ReminderKind.allCases.filter(changed).map(\.id)
        add = desired.filter { changed($0.key) }
    }
}

@MainActor
final class SmartReminders: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = SmartReminders()
    private let center = UNUserNotificationCenter.current()
    private let defaults = UserDefaults.standard
    // Use one iOS snapshot. Permission to play sound says nothing about Lock Screen access.
    @Published private(set) var notificationSettings: UNNotificationSettings?
    var authorization: UNAuthorizationStatus { notificationSettings?.authorizationStatus ?? .notDetermined }
    @Published private(set) var enabled = Set(ReminderKind.allCases.filter { UserDefaults.standard.bool(forKey: $0.key) })
    @Published private(set) var failed = false
    @Published private(set) var nextAlarm: Date?
    var notificationCenterDisabled: Bool { notificationSettings?.notificationCenterSetting == .disabled }
    @Published private var schedule: ReminderSchedule?
    @Published private(set) var alarmStyle = AlarmStyle.load(from: .standard)
    var canPlaySounds: Bool {
        (authorization == .authorized || authorization == .ephemeral) && notificationSettings?.soundSetting == .enabled
    }
    var canUseTimeSensitiveAlarm: Bool {
        alarmStyle == .sound && authorization == .authorized && canPlaySounds &&
            notificationSettings?.lockScreenSetting == .enabled && notificationSettings?.timeSensitiveSetting == .enabled
    }

    // Compare the scheduled content without holding a private label across a lock.
    private struct AlarmRequestKey: Equatable {
        let level: UNNotificationInterruptionLevel
        let labelRevision: Int
    }
    private var scheduledAlarm: AlarmRequestKey?
    @Published private(set) var confirmedAlarmLevel: UNNotificationInterruptionLevel?
    @Published private var labelRevision = 0
    var alarmLabel: AlarmLabelDraft? { AlarmLabelDraft(store: .shared) }

    func saveAlarmLabel(_ text: String, draft: AlarmLabelDraft) throws {
        try draft.save(text, to: .shared)
        guard AlarmLabelDraft.clean(text) != draft.original else { return }
        labelRevision += 1
        #if DEBUG
        cancelSoundCheck()
        center.removeDeliveredNotifications(withIdentifiers: [Self.soundCheckID])
        #endif
        center.removeDeliveredNotifications(withIdentifiers: [ReminderKind.alarm.id])
        reconcile()
    }

    var alarmPrompt: ReminderSchedule.AlarmPrompt? { schedule?.alarmPrompt }

    func configureAlarm(_ style: AlarmStyle, confirming prompt: ReminderSchedule.AlarmPrompt? = nil) {
        if let prompt {
            guard schedule?.alarmPrompt == prompt else { return }
            if style == .sound, schedule?.confirmAlarm(prompt) != true { return }
        }
        guard style == .silent || alarmPrompt == nil else { return }
        if style == .silent { schedule?.revokeAlarm() }
        defaults.set(style.rawValue, forKey: AlarmStyle.key)
        alarmStyle = style
        set(.alarm, enabled: true)
    }

    private var lastTriggers: [ReminderKind: DateComponents]?
    private var permissionCheck: Task<Void, Never>?
    private var requestingPermission = false
    private var weeklyDate: Date?

    // When iOS shows a redacted card, identify the alarm without revealing
    // the original notification text. The Lock Screen layout stays with iOS.
    private static let alarmCategory = UNNotificationCategory(
        identifier: "sleepcoach.alarm", actions: [], intentIdentifiers: [],
        hiddenPreviewsBodyPlaceholder: "Custom Alarm", options: [])

    func install() {
        center.delegate = self
        center.setNotificationCategories([Self.alarmCategory])
        refreshPermission()
    }

    func refreshPermission(request: Bool = false) {
        // Becoming active after an iOS prompt must not cancel its result.
        guard !requestingPermission else { return }
        permissionCheck?.cancel()
        requestingPermission = request
        permissionCheck = Task {
            var settings = await center.notificationSettings()
            guard !Task.isCancelled else { return }
            defer { requestingPermission = false }
            let upgrade = ReminderSoundRegistration.needsUpgrade(
                authorized: settings.authorizationStatus == .authorized,
                registered: defaults.bool(forKey: ReminderSoundRegistration.key),
                enabled: enabled, alarmStyle: alarmStyle)
            if upgrade || (request && settings.authorizationStatus != .denied) {
                requestingPermission = true
                do {
                    let granted = try await center.requestAuthorization(options: [.alert, .sound])
                    if granted { defaults.set(true, forKey: ReminderSoundRegistration.key) }
                } catch { failed = true }
                // iOS can grant alerts while still blocking sounds. Only the
                // settings read after registration can tell the UI which applies.
                settings = await center.notificationSettings()
            }
            let previouslyAudible = canPlaySounds
            notificationSettings = settings
            if canPlaySounds && (!previouslyAudible || upgrade) {
                // Replace requests scheduled before sound was available, even
                // when the time and the user's selected style stayed the same.
                lastTriggers = nil
            }
            #if DEBUG
            CaregiverPush.shared.refresh()
            #endif
            reconcile(verifyExisting: true)
        }
    }

    func set(_ kind: ReminderKind, enabled value: Bool) {
        if kind == .alarm {
            if value && alarmStyle == .sound && alarmPrompt != nil { return }
            if !value {
                schedule?.revokeAlarm()
                // Only a deliberately chosen style carries over to a new alarm.
                if defaults.object(forKey: AlarmStyle.key) == nil { alarmStyle = .sound }
            }
        }
        defaults.set(value, forKey: kind.key)
        if value {
            enabled.insert(kind)
            if kind == .weekly, defaults.object(forKey: "lastWeeklyReview") == nil {
                defaults.set(Date(), forKey: "lastWeeklyReview")
            }
            if authorization == .notDetermined {
                refreshPermission(request: true)
            } else if kind.playsSound(alarmStyle: alarmStyle) {
                refreshPermission()
            }
        } else {
            enabled.remove(kind)
            if kind == .weekly { weeklyDate = nil }
        }
        reconcile()
    }

    func update(_ plan: HomePlanPresentation) {
        schedule = ReminderSchedule.refreshed(schedule, plan: plan, store: SecureDataStore.shared)
        guard schedule != nil else {
            cancelAll()
            return
        }
        reconcile()
    }

    func weeklyReviewDue(at now: Date, calendar: Calendar) -> Bool {
        guard enabled.contains(.weekly), let last = defaults.object(forKey: "lastWeeklyReview") as? Date,
              let next = calendar.date(byAdding: .day, value: 7, to: calendar.startOfDay(for: last)) else { return false }
        return now >= next
    }

    func weeklyReady() {
        defaults.set(Date(), forKey: "lastWeeklyReview")
        guard enabled.contains(.weekly), schedule?.sleeping == false else { return }
        weeklyDate = Date().addingTimeInterval(2)
        reconcile()
    }

    private static let softPingURL = Bundle.main.url(forResource: "SoftPing", withExtension: "wav")

    private static func level(for kind: ReminderKind, style: AlarmStyle,
                              timeSensitive: Bool) -> UNNotificationInterruptionLevel {
        guard kind.playsSound(alarmStyle: style) else { return .passive }
        return kind == .alarm && timeSensitive ? .timeSensitive : .active
    }

    static func content(for kind: ReminderKind, style: AlarmStyle, timeSensitive: Bool = false,
                        label: String = "") -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = kind.title
        let custom = kind == .alarm ? AlarmLabelDraft.clean(label) : ""
        content.body = custom.isEmpty ? kind.message : custom
        content.interruptionLevel = level(for: kind, style: style, timeSensitive: timeSensitive)
        if kind.playsSound(alarmStyle: style) {
            if kind == .alarm { content.categoryIdentifier = alarmCategory.identifier }
            if let file = softPingURL {
                content.sound = UNNotificationSound(named: UNNotificationSoundName(rawValue: file.lastPathComponent))
            } else {
                content.sound = .default
            }
        }
        return content
    }

    func reconcile(verifyExisting: Bool = false) {
        guard var schedule else { return }
        guard [.authorized, .provisional, .ephemeral].contains(authorization) else {
            cancelAll()
            return
        }
        schedule.dates[.weekly] = weeklyDate
        let quiet = QuietHours(rawValue: defaults.string(forKey: "quietHours") ?? "") ?? QuietHours()
        #if DEBUG
        if let delivery = soundCheckDate,
           !canPlaySounds || !enabled.contains(.alarm) || alarmStyle != .sound ||
           !schedule.allowsSoundCheck(at: Date(), delivery: delivery, quiet: quiet, calendar: .current) {
            cancelSoundCheck()
        }
        #endif
        let alarm = defaults.object(forKey: "reminderAlarmMinute") as? Int ?? 9 * 60
        let triggers = schedule.triggers(enabled: enabled, quiet: quiet, alarm: alarm,
                                         now: Date(), calendar: .current, alarmStyle: alarmStyle)
        let style = alarmStyle
        let timeSensitive = canUseTimeSensitiveAlarm
        let alarmKey = triggers[.alarm].map { _ in
            AlarmRequestKey(level: Self.level(for: .alarm, style: style, timeSensitive: timeSensitive),
                            labelRevision: labelRevision)
        }
        guard triggers != lastTriggers || scheduledAlarm != alarmKey || failed else {
            if verifyExisting, let alarm = triggers[.alarm] { verifyAlarm(alarm) }
            return
        }
        let changes = ReminderChanges(previous: failed ? nil : lastTriggers, desired: triggers,
                                      alarmChanged: scheduledAlarm != alarmKey)
        scheduledAlarm = alarmKey
        failed = false
        if changes.remove.contains(ReminderKind.alarm.id) {
            nextAlarm = nil
            confirmedAlarmLevel = nil
        }
        lastTriggers = triggers
        center.removePendingNotificationRequests(withIdentifiers: changes.remove)
        for (kind, parts) in changes.add {
            let content = Self.content(for: kind, style: style, timeSensitive: timeSensitive,
                                       label: kind == .alarm ? (alarmLabel?.original ?? "") : "")
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: parts.day == nil)
            let request = UNNotificationRequest(identifier: kind.id, content: content, trigger: trigger)
            center.add(request) { error in
                let rejected = error != nil
                Task { @MainActor in
                    guard self.lastTriggers?[kind] == parts, kind != .alarm || self.scheduledAlarm == alarmKey else { return }
                    if rejected { self.failed = true }
                    else if kind == .alarm { self.verifyAlarm(parts) }
                }
            }
        }
        if verifyExisting, changes.add[.alarm] == nil, let alarm = triggers[.alarm] {
            verifyAlarm(alarm)
        }
    }

    // Show the actual system queue, never a date inferred from the picker.
    private func verifyAlarm(_ expected: DateComponents) {
        guard let key = scheduledAlarm else { return }
        center.getPendingNotificationRequests { requests in
            let request = requests.first { $0.identifier == ReminderKind.alarm.id }
            let trigger = request?.trigger as? UNCalendarNotificationTrigger
            let level = request?.content.interruptionLevel
            // iOS can retain a regular alert when Time Sensitive is unavailable.
            let matchesLevel = level == key.level || (key.level == .timeSensitive && level == .active)
            let matches = trigger?.dateComponents.hour == expected.hour &&
                trigger?.dateComponents.minute == expected.minute && trigger?.repeats == true &&
                (request?.content.sound != nil) == (key.level != .passive) && matchesLevel
            let date = matches ? trigger?.nextTriggerDate() : nil
            Task { @MainActor in
                guard self.lastTriggers?[.alarm] == expected, self.scheduledAlarm == key else { return }
                self.nextAlarm = date
                self.confirmedAlarmLevel = date == nil ? nil : level
                if date == nil { self.failed = true }
            }
        }
    }

    private func cancelAll() {
        #if DEBUG
        cancelSoundCheck()
        #endif
        nextAlarm = nil
        lastTriggers = nil
        scheduledAlarm = nil
        confirmedAlarmLevel = nil
        weeklyDate = nil
        let ids = ReminderKind.allCases.map(\.id)
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    #if DEBUG
    // An opt-in device check uses the same delivery path as a real alarm.
    // It never changes the daily alarm or plays audio outside the iOS notification system.
    private static let soundCheckID = "sleepcoach.debug.soundCheck"
    @Published private(set) var soundCheckDate: Date?
    @Published private(set) var soundCheckMessage: String?

    func cancelSoundCheck() {
        center.removePendingNotificationRequests(withIdentifiers: [Self.soundCheckID])
        soundCheckDate = nil
        soundCheckMessage = nil
    }

    func testSound(system: Bool) {
        guard soundCheckDate == nil, canPlaySounds, enabled.contains(.alarm), alarmStyle == .sound else { return }
        guard let schedule else {
            soundCheckMessage = "Open Home to refresh your sleep plan, then try again."
            return
        }
        let now = Date()
        let calendar = Calendar.current
        let delivery = Date(timeIntervalSinceReferenceDate: ceil(now.timeIntervalSinceReferenceDate) + 10)
        let quiet = QuietHours(rawValue: defaults.string(forKey: "quietHours") ?? "") ?? QuietHours()
        guard schedule.allowsSoundCheck(at: now, delivery: delivery, quiet: quiet, calendar: calendar) else {
            soundCheckMessage = "Try again outside Quiet Hours and after the current sleep ends."
            return
        }
        guard system || Self.softPingURL != nil else {
            soundCheckMessage = "SoftPing.wav is missing from this build. Try iPhone Default."
            return
        }
        let label = alarmLabel?.original ?? ""
        let content = Self.content(for: .alarm, style: .sound, timeSensitive: canUseTimeSensitiveAlarm, label: label)
        if system { content.sound = .default }
        content.title = system ? "iPhone sound test" : "SoftPing test"
        if label.isEmpty { content.body = "This is a test. Your daily alarm hasn’t changed." }
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: delivery)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        let request = UNNotificationRequest(identifier: Self.soundCheckID, content: content, trigger: trigger)
        soundCheckMessage = nil
        soundCheckDate = delivery
        center.add(request) { error in
            let failed = error != nil
            Task { @MainActor in
                guard self.soundCheckDate == delivery else { return }
                if failed {
                    self.soundCheckDate = nil
                    self.soundCheckMessage = "iOS couldn’t schedule the test. Try again."
                    return
                }
                try? await Task.sleep(for: .seconds(12))
                if self.soundCheckDate == delivery { self.soundCheckDate = nil }
            }
        }
    }

    func caregiverUpdate(started: Bool) {
        guard defaults.bool(forKey: "familyDevAlerts"), authorization == .authorized,
              !inQuietHours else { return }
        let content = UNMutableNotificationContent()
        content.title = "Caregiver Update"
        content.body = started ? "A caregiver started a sleep log." : "A caregiver finished a sleep log."
        content.interruptionLevel = .passive
        content.sound = nil
        center.add(UNNotificationRequest(identifier: "familyDevUpdate", content: content, trigger: nil)) { error in
            if error != nil { Task { @MainActor in self.failed = true } }
        }
    }

    func clearFamilyAlerts() {
        defaults.removeObject(forKey: "familyDevAlerts")
        CaregiverPush.shared.disable()
        center.removeDeliveredNotifications(withIdentifiers: ["familyDevUpdate"])
        center.removePendingNotificationRequests(withIdentifiers: ["familyDevUpdate"])
    }
    #endif

    private var inQuietHours: Bool {
        let quiet = QuietHours(rawValue: defaults.string(forKey: "quietHours") ?? "") ?? QuietHours()
        return quiet.contains(Date(), calendar: .current)
    }

    func reset() {
        #if DEBUG
        clearFamilyAlerts()
        center.removeDeliveredNotifications(withIdentifiers: [Self.soundCheckID])
        #endif
        schedule = nil
        center.removeDeliveredNotifications(withIdentifiers: ReminderKind.allCases.map(\.id))
        enabled.removeAll()
        for kind in ReminderKind.allCases { defaults.removeObject(forKey: kind.key) }
        alarmStyle = .sound
        defaults.removeObject(forKey: AlarmStyle.key)
        defaults.removeObject(forKey: "reminderAlarmMinute")
        defaults.removeObject(forKey: "lastWeeklyReview")
        cancelAll()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                           withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let id = notification.request.identifier
        let requestedSound = notification.request.content.sound != nil
        #if DEBUG
        let caregiver = notification.request.trigger is UNPushNotificationTrigger &&
            notification.request.content.userInfo["caregiver"] as? Bool == true
        #endif
        Task { @MainActor in
            var allowed = lastTriggers?.keys.contains { $0.id == id } == true
            #if DEBUG
            if id == Self.soundCheckID {
                let allowed = soundCheckDate != nil && !inQuietHours && canPlaySounds &&
                    schedule?.sleeping == false && enabled.contains(.alarm) && alarmStyle == .sound
                completionHandler(allowed ? [.list, .banner, .sound] : [])
                return
            }
            if caregiver || id == "familyDevUpdate" { allowed = defaults.bool(forKey: "familyDevAlerts") }
            #endif
            guard allowed, !inQuietHours else { completionHandler([]); return }
            let audible = requestedSound && ReminderKind.allCases.first(where: { $0.id == id })?
                .playsSound(alarmStyle: alarmStyle) == true
            completionHandler(audible ? [.list, .banner, .sound] : [.list])
        }
    }
}
