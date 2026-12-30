import XCTest
#if canImport(UserNotifications) && canImport(AVFoundation)
import UserNotifications
import AVFoundation
#endif
@testable import BabySleepTracker

final class QuietHoursTests: XCTestCase {
    func testLocalMinuteBoundariesAndDisabledState() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3 * 3600)!
        func includes(_ hours: QuietHours, _ hour: Int, _ minute: Int) -> Bool {
            let date = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: hour, minute: minute))!
            return hours.contains(date, calendar: calendar)
        }

        XCTAssertFalse(includes(QuietHours(), 0, 0))
        let night = QuietHours(enabled: true)
        XCTAssertFalse(includes(night, 21, 59))
        XCTAssertTrue(includes(night, 22, 0))
        XCTAssertTrue(includes(night, 0, 0))
        XCTAssertTrue(includes(night, 6, 59))
        XCTAssertFalse(includes(night, 7, 0))

        let day = QuietHours(enabled: true, start: 615, end: 705)
        XCTAssertFalse(includes(day, 10, 14))
        XCTAssertTrue(includes(day, 10, 15))
        XCTAssertFalse(includes(day, 11, 45))
    }

    func testSavedRangeRoundTripAndInvalidPreferences() {
        let saved = QuietHours(enabled: false, start: 1385, end: 390)
        XCTAssertEqual(QuietHours(rawValue: saved.rawValue), saved)
        for invalid in ["", "true:600:600", "true:-1:420", "true:0:1440", "bad:60:120"] {
            XCTAssertNil(QuietHours(rawValue: invalid))
        }
    }
}

final class SmartReminderTests: XCTestCase {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        return cal
    }

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 4) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 8, day: day, hour: hour, minute: minute))!
    }

    private func plan(now: Date, wake: Bool = false, records: [SleepRecord] = [],
                      window: Date? = nil, bedtime: Date? = nil) -> HomePlanPresentation {
        let routine = SleepRoutine(wakeHour: 7, bedHour: 20)
        let wakes = wake ? [DailyWakeRecord(day: at(0), wakeTime: at(7))] : []
        var forecast = HomePlanForecast(nextNap: window.map {
            .init(time: $0.addingTimeInterval(900), window: $0...$0.addingTimeInterval(1800), source: .recordedEstimate)
        })
        forecast.bedtime = bedtime.map { .init(time: $0, source: .ageGuidance) }
        return .init(evidence: .init(records: records, wakeRecords: wakes),
                     evaluation: .init(now: now, calendar: calendar, routine: routine),
                     selectedDay: nil, forecast: forecast)
    }

    func testBedtimeFollowsHomeRecommendationBeforeRoutineAndSkipsLateAlerts() {
        let first = ReminderSchedule(plan: plan(now: at(15), wake: true, bedtime: at(19, 15)))
        XCTAssertEqual(first.dates[.bedtime], at(18, 45))
        let revised = ReminderSchedule(plan: plan(now: at(15), wake: true, bedtime: at(19, 40)))
        XCTAssertEqual(revised.dates[.bedtime], at(19, 10))
        let missed = ReminderSchedule(plan: plan(now: at(19), wake: true, bedtime: at(19, 15)))
        XCTAssertEqual(missed.dates[.bedtime], at(19, 30, day: 5))
    }

    private final class AlarmFiles: PrivateVaultFiles {
        var ciphertext: Data?
        func read() throws -> Data? { ciphertext }
        func replace(with ciphertext: Data) throws { self.ciphertext = ciphertext }
        func delete() throws { ciphertext = nil }
    }

    private final class AlarmKeys: PrivateVaultKeys {
        var key: Data?
        func read() throws -> Data? { key }
        func create(_ proposed: Data) throws -> Data { key = proposed; return proposed }
        func delete() throws { key = nil }
    }

    func testCustomAlarmLabelIsPrivateAndCanBeCleared() throws {
        let files = AlarmFiles()
        let keys = AlarmKeys()
        let store = SecureDataStore(files: files, keys: keys)
        let draft = try XCTUnwrap(AlarmLabelDraft(store: store))
        XCTAssertEqual(draft.original, "")
        try draft.save("  Uyku\n   hazırlığı  ", to: store)
        XCTAssertNil(try XCTUnwrap(files.ciphertext).range(of: Data("Uyku hazırlığı".utf8)))
        XCTAssertThrowsError(try draft.save("Stale draft", to: store))
        let reopened = SecureDataStore(files: files, keys: keys)
        let saved = try XCTUnwrap(AlarmLabelDraft(store: reopened))
        XCTAssertEqual(saved.original, "Uyku hazırlığı")
        reopened.lock()
        XCTAssertNil(AlarmLabelDraft(store: reopened))
        reopened.reload()
        XCTAssertThrowsError(try saved.save("Stale edit", to: reopened))
        try XCTUnwrap(AlarmLabelDraft(store: reopened)).save(" \n ", to: reopened)
        XCTAssertNil(reopened.object(forKey: AlarmLabelDraft.key))
    }

    func testCustomAlarmLabelLimitsWholeCharactersAndResetsWithProfile() throws {
        let store = SecureDataStore(files: AlarmFiles(), keys: AlarmKeys())
        let draft = try XCTUnwrap(AlarmLabelDraft(store: store))
        let text = String(repeating: "🌙", count: 40)
        try draft.save(text + "A", to: store)
        XCTAssertEqual(AlarmLabelDraft(store: store)?.original, text)
        try store.eraseAll()
        XCTAssertEqual(AlarmLabelDraft(store: store)?.original, "")
        XCTAssertThrowsError(try draft.save("Old profile", to: store))
    }

    func testSoundUpgradeOnlyForExistingAuthorizedAudibleReminders() {
        func upgrade(_ kinds: Set<ReminderKind>, _ style: AlarmStyle = .sound,
                     authorized: Bool = true, registered: Bool = false) -> Bool {
            ReminderSoundRegistration.needsUpgrade(authorized: authorized, registered: registered,
                                                   enabled: kinds, alarmStyle: style)
        }
        XCTAssertTrue(upgrade([.alarm]))
        XCTAssertTrue(upgrade([.bedtime, .alarm], .silent))
        XCTAssertFalse(upgrade([.review, .alarm], .silent))
        XCTAssertFalse(upgrade([]))
        XCTAssertFalse(upgrade([.alarm], authorized: false))
        XCTAssertFalse(upgrade([.alarm], registered: true))
    }

    #if DEBUG
    func testSoundCheckCannotCrossQuietBoundaryOrDisturbSleep() {
        let quiet = QuietHours(enabled: true, start: 22 * 60, end: 7 * 60)
        let awake = ReminderSchedule()
        let now = at(22).addingTimeInterval(-10)
        XCTAssertFalse(awake.allowsSoundCheck(at: now, delivery: at(22), quiet: quiet, calendar: calendar))
        XCTAssertFalse(awake.allowsSoundCheck(at: at(7).addingTimeInterval(-1), delivery: at(7),
                                              quiet: quiet, calendar: calendar))
        XCTAssertTrue(awake.allowsSoundCheck(at: now, delivery: at(22).addingTimeInterval(-1),
                                             quiet: quiet, calendar: calendar))
        let nap = SleepRecord(date: at(10), duration: 0, isOngoing: true)
        let sleeping = ReminderSchedule(plan: plan(now: at(11), wake: true, records: [nap]))
        XCTAssertFalse(sleeping.allowsSoundCheck(at: at(11), delivery: at(11).addingTimeInterval(10),
                                                quiet: quiet, calendar: calendar))
    }
    #endif

    #if canImport(UserNotifications) && canImport(AVFoundation)
    @MainActor
    func testOnlyAudibleCustomAlarmUsesTimeSensitiveDeliveryAndLabel() async {
        let alarm = SmartReminders.content(for: .alarm, style: .sound, timeSensitive: true, label: "Nap prep")
        XCTAssertEqual(alarm.interruptionLevel, .timeSensitive)
        XCTAssertNotNil(alarm.sound)
        XCTAssertEqual(alarm.title, "Custom Alarm")
        XCTAssertEqual(alarm.body, "Nap prep")
        XCTAssertTrue(alarm.userInfo.isEmpty)
        let silent = SmartReminders.content(for: .alarm, style: .silent, timeSensitive: true, label: "Nap prep")
        XCTAssertEqual(silent.interruptionLevel, .passive)
        XCTAssertNil(silent.sound)
        XCTAssertEqual(silent.body, "Nap prep")
        let normal = SmartReminders.content(for: .alarm, style: .sound, timeSensitive: false, label: "   ")
        XCTAssertEqual(normal.interruptionLevel, .active)
        XCTAssertEqual(normal.body, ReminderKind.alarm.message)
        for kind in ReminderKind.allCases where kind != .alarm {
            let other = SmartReminders.content(for: kind, style: .sound, timeSensitive: true, label: "Nap prep")
            XCTAssertEqual(other.body, kind.message)
            XCTAssertEqual(other.interruptionLevel, kind == .review ? .passive : .active)
        }
    }

    @MainActor
    func testAudibleAlarmHasARegisteredPrivateLockScreenPreview() async throws {
        let alarm = SmartReminders.content(for: .alarm, style: .sound)
        let categories = await UNUserNotificationCenter.current().notificationCategories()
        let category = try XCTUnwrap(categories.first { $0.identifier == alarm.categoryIdentifier })
        XCTAssertEqual(category.hiddenPreviewsBodyPlaceholder, "Custom Alarm")
        XCTAssertFalse(category.options.contains(.hiddenPreviewsShowTitle))
        XCTAssertFalse(category.options.contains(.hiddenPreviewsShowSubtitle))
        XCTAssertTrue(category.actions.isEmpty)
        for kind in ReminderKind.allCases where kind != .alarm {
            XCTAssertNotEqual(SmartReminders.content(for: kind, style: .sound).categoryIdentifier,
                              category.identifier)
        }
        let silent = SmartReminders.content(for: .alarm, style: .silent)
        XCTAssertNotEqual(silent.categoryIdentifier, category.identifier)
        XCTAssertEqual(silent.interruptionLevel, .passive)
    }

    @MainActor
    func testBundledSoundAndActualNotificationContent() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "SoftPing", withExtension: "wav"))
        let file = try AVAudioFile(forReading: url)
        XCTAssertGreaterThan(file.length, 0)
        XCTAssertLessThan(Double(file.length) / file.processingFormat.sampleRate, 30)
        let audible = SmartReminders.content(for: .alarm, style: .sound)
        XCTAssertNotNil(audible.sound)
        XCTAssertEqual(audible.interruptionLevel, .active)
        XCTAssertNil(SmartReminders.content(for: .alarm, style: .silent).sound)
        XCTAssertNil(SmartReminders.content(for: .review, style: .sound).sound)
        XCTAssertNotNil(SmartReminders.content(for: .bedtime, style: .silent).sound)
    }
    #endif

    func testSoundPreferenceAndReplacementWithoutTimeChange() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(AlarmStyle.load(from: defaults), .sound)
        defaults.set(true, forKey: ReminderKind.alarm.key)
        XCTAssertEqual(AlarmStyle.load(from: defaults), .silent)
        defaults.set("sound", forKey: AlarmStyle.key)
        XCTAssertEqual(AlarmStyle.load(from: defaults), .sound)
        for kind in ReminderKind.allCases {
            XCTAssertEqual(kind.playsSound(alarmStyle: .sound), kind != .review)
            XCTAssertEqual(kind.playsSound(alarmStyle: .silent), kind != .review && kind != .alarm)
        }
        let triggers: [ReminderKind: DateComponents] = [.alarm: .init(hour: 11), .daily: .init(hour: 20)]
        let changes = ReminderChanges(previous: triggers, desired: triggers, alarmChanged: true)
        XCTAssertEqual(changes.remove, [ReminderKind.alarm.id])
        XCTAssertEqual(changes.add, [.alarm: .init(hour: 11)])
    }

    func testOnlySoundRequiresConfirmationAndQuietHoursAlwaysWin() throws {
        let nap = SleepRecord(date: at(10), duration: 0, isOngoing: true)
        var schedule = ReminderSchedule(plan: plan(now: at(11), wake: true, records: [nap]))
        func fires(_ style: AlarmStyle, quiet: Bool = false) -> Bool {
            schedule.triggers(enabled: [.alarm], quiet: QuietHours(enabled: quiet, start: 720, end: 780),
                              alarm: 720, now: at(11), calendar: calendar, alarmStyle: style)[.alarm] != nil
        }
        XCTAssertFalse(fires(.sound))
        XCTAssertTrue(fires(.silent))
        XCTAssertFalse(fires(.silent, quiet: true))
        let prompt = try XCTUnwrap(schedule.alarmPrompt)
        XCTAssertTrue(schedule.confirmAlarm(prompt))
        XCTAssertTrue(fires(.sound))
        XCTAssertFalse(fires(.sound, quiet: true))
        schedule.revokeAlarm()
        XCTAssertFalse(fires(.sound))
    }

    func testRoutineAndChangingNapWindowUseLocalTime() {
        let early = ReminderSchedule(plan: plan(now: at(6)))
        XCTAssertEqual(early.dates[.morning], at(7, 30))
        XCTAssertEqual(early.dates[.bedtime], at(19, 30))
        let morning = ReminderSchedule(plan: plan(now: at(7, 5), wake: true, window: at(10)))
        XCTAssertEqual(morning.dates[.morning], at(7, 30, day: 5))
        XCTAssertEqual(morning.dates[.nap], at(9, 45))
        let revised = ReminderSchedule(plan: plan(now: at(8), wake: true, window: at(11)))
        XCTAssertEqual(revised.dates[.nap], at(10, 45))
        XCTAssertNil(ReminderSchedule(plan: plan(now: at(8), wake: true)).dates[.nap])
    }

    func testQuietHoursSkipEveryCategoryWithoutDeferring() {
        var schedule = ReminderSchedule()
        for kind in ReminderKind.allCases { schedule.dates[kind] = at(20) }
        let all = Set(ReminderKind.allCases)
        let quiet = QuietHours(enabled: true, start: 20 * 60, end: 7 * 60)
        XCTAssertTrue(schedule.triggers(enabled: all, quiet: quiet, alarm: 6 * 60,
                                        now: at(18), calendar: calendar).isEmpty)
        let restored = schedule.triggers(enabled: all, quiet: QuietHours(), alarm: 420,
                                         now: at(18), calendar: calendar)
        XCTAssertEqual(restored.count, all.count)
        XCTAssertEqual(restored[.daily], DateComponents(hour: 20, minute: 0))
        XCTAssertEqual(restored[.alarm], DateComponents(hour: 7, minute: 0))
        XCTAssertTrue(schedule.triggers(enabled: [], quiet: QuietHours(), alarm: 420,
                                        now: at(18), calendar: calendar).isEmpty)
        XCTAssertNil(schedule.triggers(enabled: [.nap], quiet: QuietHours(), alarm: 420,
                                        now: at(20), calendar: calendar)[.nap])
    }

    func testOpenSleepSuppressesRoutineAndEndsCancelReview() {
        let nap = SleepRecord(date: at(10), duration: 0, isOngoing: true)
        let sleeping = ReminderSchedule(plan: plan(now: at(11), wake: true, records: [nap]))
        let triggers = sleeping.triggers(enabled: Set(ReminderKind.allCases), quiet: QuietHours(),
                                         alarm: 720, now: at(11), calendar: calendar)
        XCTAssertEqual(Set(triggers.keys), [.review])
        XCTAssertEqual(sleeping.dates[.review], at(14))
        let ended = SleepRecord(id: nap.id, date: at(10), duration: 50, endDate: at(10, 50))
        XCTAssertNil(ReminderSchedule(plan: plan(now: at(11), wake: true, records: [ended])).dates[.review])
        let night = SleepRecord(date: at(20), duration: 0, kind: .nightSleep, isOngoing: true)
        let overnight = ReminderSchedule(plan: plan(now: at(21), wake: true, records: [night]))
        XCTAssertEqual(overnight.dates[.review], at(7, 30, day: 5))
    }

    func testAlarmConsentAppliesOnlyToCurrentSleepAndRespectsQuietHours() throws {
        let store = TestPrivateDataStore()
        store.set(true, forKey: "profileSetupComplete_v1")
        let nap = SleepRecord(date: at(10), duration: 0, isOngoing: true)
        let current = plan(now: at(11), wake: true, records: [nap])
        var schedule = ReminderSchedule(plan: current)
        func alarms(_ value: ReminderSchedule, quiet: QuietHours = QuietHours()) -> Set<ReminderKind> {
            Set(value.triggers(enabled: [.alarm, .daily], quiet: quiet, alarm: 720,
                               now: at(11), calendar: calendar).keys)
        }
        let prompt = try XCTUnwrap(schedule.alarmPrompt)
        XCTAssertTrue(alarms(schedule).isEmpty)
        XCTAssertTrue(schedule.confirmAlarm(prompt))
        XCTAssertEqual(alarms(schedule), [.alarm])
        XCTAssertTrue(alarms(schedule, quiet: QuietHours(enabled: true, start: 720, end: 800)).isEmpty)
        let refreshed = try XCTUnwrap(ReminderSchedule.refreshed(schedule, plan: current, store: store))
        XCTAssertEqual(alarms(refreshed), [.alarm])
        let another = SleepRecord(date: at(10), duration: 0, isOngoing: true)
        var next = try XCTUnwrap(ReminderSchedule.refreshed(refreshed,
            plan: plan(now: at(11), wake: true, records: [another]), store: store))
        XCTAssertFalse(next.confirmAlarm(prompt))
        XCTAssertTrue(alarms(next).isEmpty)
        schedule.revokeAlarm()
        XCTAssertFalse(schedule.confirmAlarm(prompt))
        XCTAssertTrue(alarms(schedule).isEmpty)
        let awake = try XCTUnwrap(ReminderSchedule.refreshed(schedule, plan: plan(now: at(11)), store: store))
        XCTAssertEqual(alarms(awake), [.alarm, .daily])
    }

    func testLockPreservesAlarmUntilAccessibleProfileIsRemoved() throws {
        let store = TestPrivateDataStore()
        store.set(true, forKey: "profileSetupComplete_v1")
        let current = plan(now: at(12))
        let active = try XCTUnwrap(ReminderSchedule.refreshed(nil, plan: current, store: store))
        store.isAvailable = false
        let locked = try XCTUnwrap(ReminderSchedule.refreshed(active, plan: current, store: store))
        let alarm = locked.triggers(enabled: [.alarm], quiet: QuietHours(), alarm: 723,
                                    now: at(12), calendar: calendar)
        XCTAssertEqual(alarm[.alarm], DateComponents(hour: 12, minute: 3))
        XCTAssertTrue(locked.triggers(enabled: [.alarm], quiet: QuietHours(enabled: true, start: 720, end: 730),
                                      alarm: 723, now: at(12), calendar: calendar).isEmpty)
        store.isAvailable = true
        store.removeObject(forKey: "profileSetupComplete_v1")
        XCTAssertNil(ReminderSchedule.refreshed(locked, plan: current, store: store))
    }

    func testChangingQuietHoursCancelsOnlyAffectedPendingRequests() {
        var schedule = ReminderSchedule()
        schedule.dates[.nap] = at(10)
        schedule.dates[.bedtime] = at(19, 30)
        let enabled: Set<ReminderKind> = [.nap, .bedtime, .daily, .alarm]
        let original = schedule.triggers(enabled: enabled, quiet: QuietHours(), alarm: 600,
                                         now: at(8), calendar: calendar)
        let quiet = QuietHours(enabled: true, start: 600, end: 660)
        let revised = schedule.triggers(enabled: enabled, quiet: quiet, alarm: 600,
                                        now: at(8), calendar: calendar)
        let change = ReminderChanges(previous: original, desired: revised)
        XCTAssertEqual(Set(change.remove), [ReminderKind.nap.id, ReminderKind.alarm.id])
        XCTAssertTrue(change.add.isEmpty)
        let restored = ReminderChanges(previous: revised, desired: original)
        XCTAssertEqual(Set(restored.add.keys), [.nap, .alarm])
        let coldStart = ReminderChanges(previous: nil, desired: revised)
        XCTAssertEqual(coldStart.remove.count, ReminderKind.allCases.count)
        XCTAssertEqual(coldStart.add, revised)
    }

    func testRevisedEstimateReplacesOnlyOneIdentifier() {
        let original: [ReminderKind: DateComponents] = [.nap: DateComponents(hour: 10, minute: 0)]
        let revised: [ReminderKind: DateComponents] = [.nap: DateComponents(hour: 11, minute: 0)]
        let change = ReminderChanges(previous: original, desired: revised)
        XCTAssertEqual(change.remove, [ReminderKind.nap.id])
        XCTAssertEqual(change.add, revised)
        let repeated = ReminderChanges(previous: revised, desired: revised)
        XCTAssertTrue(repeated.remove.isEmpty)
        XCTAssertTrue(repeated.add.isEmpty)
    }
}
