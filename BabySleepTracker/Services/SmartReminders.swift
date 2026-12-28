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

    var message: String {
        switch self {
        case .morning: return "If your baby is awake, you can add the wake time whenever it suits you."
        case .nap: return "A nap window may be coming up. Let your baby’s cues guide you."
        case .bedtime: return "There’s time for a gentle wind-down if your baby seems ready."
        case .review: return "A sleep log is still open. You can check it later without waking your baby."
        case .daily: return "If you have a moment, you can look back at today’s sleep."
        case .weekly: return "Your weekly review is ready whenever you are."
        case .alarm: return "Here’s the reminder you set."
        }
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
        if let routine {
            for offset in 0...1 {
                guard let day = calendar.date(byAdding: .day, value: offset, to: plan.now) else { continue }
                if dates[.morning] == nil,
                   offset == 1 || (!plan.hasWakeConflict && plan.assessment.latestWake == nil),
                   let wake = routine.wake(on: day, calendar: calendar),
                   let time = routine.graceBoundary(for: wake), time > plan.now {
                    dates[.morning] = time
                }
                if dates[.bedtime] == nil, offset == 1 || plan.bedtime.recordID == nil,
                   let bed = routine.bedtime(on: day, calendar: calendar) {
                    let time = bed.addingTimeInterval(-30 * 60)
                    if time > plan.now { dates[.bedtime] = time }
                }
            }
        }
    }

    // Match local wall time in the system scheduler. Never postpone a skipped reminder.
    func triggers(enabled: Set<ReminderKind>, quiet: QuietHours, alarm: Int,
                  now: Date, calendar: Calendar) -> [ReminderKind: DateComponents] {
        var result: [ReminderKind: DateComponents] = [:]
        for (kind, date) in dates where enabled.contains(kind) {
            guard !sleeping || kind == .review, date > now, !quiet.contains(date, calendar: calendar) else { continue }
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            guard let fire = calendar.date(from: parts), fire > now else { continue }
            result[kind] = parts
        }
        for (kind, minute) in [(ReminderKind.daily, 20 * 60), (.alarm, alarm)] {
            guard !sleeping || (kind == .alarm && alarmPrompt == nil),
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

    init(previous: [ReminderKind: DateComponents]?, desired: [ReminderKind: DateComponents]) {
        // On cold launch old system requests can outlive our in-memory schedule.
        remove = ReminderKind.allCases.filter { previous == nil || previous?[$0] != desired[$0] }.map(\.id)
        add = desired.filter { previous?[$0.key] != $0.value }
    }
}

@MainActor
final class SmartReminders: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = SmartReminders()
    private let center = UNUserNotificationCenter.current()
    private let defaults = UserDefaults.standard
    @Published private(set) var authorization: UNAuthorizationStatus = .notDetermined
    @Published private(set) var enabled = Set(ReminderKind.allCases.filter { UserDefaults.standard.bool(forKey: $0.key) })
    @Published private(set) var failed = false
    @Published private(set) var nextAlarm: Date?
    @Published private(set) var notificationCenterDisabled = false
    @Published private var schedule: ReminderSchedule?
    var alarmPrompt: ReminderSchedule.AlarmPrompt? { schedule?.alarmPrompt }

    func confirmAlarm(_ prompt: ReminderSchedule.AlarmPrompt) {
        guard schedule?.confirmAlarm(prompt) == true else { return }
        set(.alarm, enabled: true)
    }
    private var lastTriggers: [ReminderKind: DateComponents]?
    private var permissionCheck: Task<Void, Never>?
    private var weeklyDate: Date?

    func install() {
        center.delegate = self
        refreshPermission()
    }

    func refreshPermission(request: Bool = false) {
        permissionCheck?.cancel()
        permissionCheck = Task {
            if request {
                do { _ = try await center.requestAuthorization(options: [.alert]) }
                catch { failed = true }
            }
            let settings = await center.notificationSettings()
            guard !Task.isCancelled else { return }
            authorization = settings.authorizationStatus
            notificationCenterDisabled = settings.notificationCenterSetting == .disabled
            #if DEBUG
            CaregiverPush.shared.refresh()
            #endif
            reconcile(verifyExisting: true)
        }
    }

    func set(_ kind: ReminderKind, enabled value: Bool) {
        if kind == .alarm {
            if value && alarmPrompt != nil { return }
            if !value { schedule?.revokeAlarm() }
        }
        defaults.set(value, forKey: kind.key)
        if value {
            enabled.insert(kind)
            if kind == .weekly, defaults.object(forKey: "lastWeeklyReview") == nil {
                defaults.set(Date(), forKey: "lastWeeklyReview")
            }
            if authorization == .notDetermined { refreshPermission(request: true) }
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

    func reconcile(verifyExisting: Bool = false) {
        guard var schedule else { return }
        guard [.authorized, .provisional, .ephemeral].contains(authorization) else {
            cancelAll()
            return
        }
        schedule.dates[.weekly] = weeklyDate
        let quiet = QuietHours(rawValue: defaults.string(forKey: "quietHours") ?? "") ?? QuietHours()
        let alarm = defaults.object(forKey: "reminderAlarmMinute") as? Int ?? 9 * 60
        let triggers = schedule.triggers(enabled: enabled, quiet: quiet, alarm: alarm,
                                         now: Date(), calendar: .current)
        guard triggers != lastTriggers || failed else {
            if verifyExisting, let alarm = triggers[.alarm] { verifyAlarm(alarm) }
            return
        }
        let changes = ReminderChanges(previous: failed ? nil : lastTriggers, desired: triggers)
        failed = false
        if changes.remove.contains(ReminderKind.alarm.id) { nextAlarm = nil }
        lastTriggers = triggers
        center.removePendingNotificationRequests(withIdentifiers: changes.remove)
        for (kind, parts) in changes.add {
            let content = UNMutableNotificationContent()
            content.title = kind.title
            content.body = kind.message
            content.interruptionLevel = .passive
            content.sound = nil
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: parts.day == nil)
            let request = UNNotificationRequest(identifier: kind.id, content: content, trigger: trigger)
            center.add(request) { error in
                let rejected = error != nil
                Task { @MainActor in
                    guard self.lastTriggers?[kind] == parts else { return }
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
        center.getPendingNotificationRequests { requests in
            let request = requests.first { $0.identifier == ReminderKind.alarm.id }
            let trigger = request?.trigger as? UNCalendarNotificationTrigger
            let matches = trigger?.dateComponents.hour == expected.hour &&
                trigger?.dateComponents.minute == expected.minute && trigger?.repeats == true
            let date = matches ? trigger?.nextTriggerDate() : nil
            Task { @MainActor in
                guard self.lastTriggers?[.alarm] == expected else { return }
                self.nextAlarm = date
                if date == nil { self.failed = true }
            }
        }
    }

    private func cancelAll() {
        nextAlarm = nil
        lastTriggers = nil
        weeklyDate = nil
        let ids = ReminderKind.allCases.map(\.id)
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    #if DEBUG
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
        #endif
        schedule = nil
        center.removeDeliveredNotifications(withIdentifiers: ReminderKind.allCases.map(\.id))
        enabled.removeAll()
        for kind in ReminderKind.allCases { defaults.removeObject(forKey: kind.key) }
        defaults.removeObject(forKey: "reminderAlarmMinute")
        defaults.removeObject(forKey: "lastWeeklyReview")
        cancelAll()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                           withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let id = notification.request.identifier
        #if DEBUG
        let caregiver = notification.request.trigger is UNPushNotificationTrigger &&
            notification.request.content.userInfo["caregiver"] as? Bool == true
        #endif
        Task { @MainActor in
            var allowed = lastTriggers?.keys.contains { $0.id == id } == true
            #if DEBUG
            if caregiver || id == "familyDevUpdate" { allowed = defaults.bool(forKey: "familyDevAlerts") }
            #endif
            completionHandler(allowed && !inQuietHours ? [.list] : [])
        }
    }
}
