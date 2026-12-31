import XCTest
@testable import BabySleepTracker

final class HomeNightSessionTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func time(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func testNightAcrossMidnightCountsOnlySleepAndKeepsTimerLocalUntilSubmission() throws {
        let persistence = SleepRecordPersistence(defaults: TestPrivateDataStore())
        let night = SleepRecord(date: time(29, 19), duration: 0, kind: .nightSleep, isOngoing: true)
        let previous = SleepRecord(date: time(29, 23, 58), duration: 5, kind: .break, parentNapID: night.id)
        XCTAssertTrue(persistence.save([night, previous]))
        let records = try XCTUnwrap(persistence.load())
        let parent = try XCTUnwrap(records.first)
        let now = time(30, 2, 27)
        let plan = HomePlanPresentation(evidence: .init(records: records, wakeRecords: []),
            evaluation: .init(now: now, calendar: calendar, routine: .init(wakeHour: 7)), selectedDay: nil)
        var timer = HomeWakeTimer(parent: parent, start: time(30, 2, 15))
        let session = try XCTUnwrap(HomeNightSession(plan: plan, records: records, timer: timer,
                                                     undo: nil, babyName: "Ada"))
        XCTAssertEqual(session.morning, time(30, 7))
        XCTAssertEqual(session.breaks.map(\.id), [previous.id])
        XCTAssertEqual(session.netMinutes, 430)
        XCTAssertEqual(persistence.load()?.count, 2)
        let saved = try timer.finish(at: now, using: persistence).get()
        XCTAssertEqual(saved.parentNapID, night.id)
        XCTAssertEqual(saved.duration, 12)
        let after = try XCTUnwrap(persistence.load())
        XCTAssertEqual(after.count, 3)
        XCTAssertTrue(after.contains { $0.id == parent.id && $0.isOngoing })
        let totals = SleepAccounting(records: after, now: now, calendar: calendar)
        XCTAssertEqual(totals.recordedProgress(on: time(29, 0), active: parent).minutes, session.netMinutes)
    }

    func testClockRollbackKeepsWakeEditableWithoutCountingFutureSleep() throws {
        let night = SleepRecord(date: time(29, 19), duration: 0, kind: .nightSleep, isOngoing: true)
        let now = time(29, 22)
        let plan = HomePlanPresentation(evidence: .init(records: [night], wakeRecords: []),
            evaluation: .init(now: now, calendar: calendar), selectedDay: nil)
        var timer = HomeWakeTimer(parent: night, start: time(29, 22, 5))
        let session = try XCTUnwrap(HomeNightSession(plan: plan, records: [night], timer: timer,
                                                    undo: nil, babyName: "Ada"))
        XCTAssertEqual(session.wakeStart, time(29, 22, 5))
        XCTAssertEqual(session.netMinutes, 180)
        XCTAssertTrue(timer.move(to: time(29, 21, 55), records: [night], now: now))
        XCTAssertEqual(timer.start, time(29, 21, 55))
    }

    func testRejectsShortOrOverlappingWakesAndConcurrentNightClosure() throws {
        let persistence = SleepRecordPersistence(defaults: TestPrivateDataStore())
        let night = SleepRecord(date: time(29, 19), duration: 0, kind: .nightSleep, isOngoing: true)
        let previous = SleepRecord(date: time(29, 21), duration: 5, kind: .break, parentNapID: night.id)
        XCTAssertTrue(persistence.save([night, previous]))
        let records = try XCTUnwrap(persistence.load())
        let parent = try XCTUnwrap(records.first)
        let now = time(29, 22)
        var timer = HomeWakeTimer(parent: parent, start: now)
        XCTAssertFalse(timer.move(to: time(29, 21, 2), records: records, now: now))
        XCTAssertFalse(timer.move(to: time(29, 22, 5), records: records, now: now))
        XCTAssertThrowsError(try timer.finish(at: now.addingTimeInterval(59), using: persistence).get())
        XCTAssertTrue(timer.move(to: time(29, 21, 45), records: records, now: now))
        let closed = SleepRecord(id: night.id, date: night.date, duration: 175, kind: .nightSleep)
        XCTAssertTrue(persistence.save([closed, previous]))
        XCTAssertThrowsError(try timer.finish(at: now, using: persistence).get())
        XCTAssertEqual(persistence.load()?.map(\.id), [night.id, previous.id])
    }

    func testTimerSurvivesUnlockAndRetriesTheOriginalBreakAfterPartialSave() throws {
        let store = TestPrivateDataStore()
        let persistence = SleepRecordPersistence(defaults: store)
        let night = SleepRecord(date: time(29, 19), duration: 0, kind: .nightSleep, isOngoing: true)
        XCTAssertTrue(persistence.save([night]))
        var timer = HomeWakeTimer(parent: try XCTUnwrap(persistence.load()?.first), start: time(30, 2, 10))
        store.generationToken = UUID()
        var interrupted = false
        let fault = SleepRecordPersistence(defaults: store) { data, key in
            if key == ObservationCreationLedger.key, !interrupted,
               persistence.load()?.contains(where: { $0.kind == .break }) == true {
                interrupted = true
                return false
            }
            store.set(data, forKey: key)
            return true
        }
        let end = time(30, 2, 22)
        XCTAssertThrowsError(try timer.finish(at: end, using: fault).get())
        XCTAssertTrue(interrupted)
        XCTAssertTrue(timer.awaitingRetry)
        XCTAssertFalse(timer.discard(using: persistence))
        let saved = try timer.finish(at: time(30, 2, 25), using: persistence).get()
        let breaks = try XCTUnwrap(persistence.load()).filter { $0.kind == .break }
        XCTAssertEqual(breaks.map(\.id), [saved.id])
        XCTAssertEqual(breaks.first?.observedEnd, end)
        XCTAssertEqual(breaks.first?.duration, 12)
    }

    func testBedtimeWindowDoesNotRecordTheMoonOrStartDarkMode() {
        let morning = DailyWakeRecord(day: time(29, 0), wakeTime: time(29, 7))
        let nap = SleepRecord(date: time(29, 14), duration: 55)
        let estimate = HomePlanForecast.Estimate(time: time(29, 18, 25), window: time(29, 18, 25)...time(29, 18, 55),
                                                  source: .recordedEstimate)
        func plan(_ now: Date) -> HomePlanPresentation {
            HomePlanPresentation(evidence: .init(records: [nap], wakeRecords: [morning]),
                                 evaluation: .init(now: now, calendar: calendar), selectedDay: nil,
                                 forecast: .init(bedtime: estimate, nextIsBedtime: true))
        }
        let earlier = plan(time(29, 15, 30))
        XCTAssertFalse(earlier.isBedtimeWindow(earlier.defaultSelection))
        let window = plan(time(29, 18, 35))
        XCTAssertTrue(window.isBedtimeWindow(window.defaultSelection))
        XCTAssertEqual(window.dashboardActions(for: window.defaultSelection), [.addNap, .recordNight])
        XCTAssertNil(window.bedtime.recordID)
        XCTAssertEqual(window.usesNightAppearance, false)
        XCTAssertEqual(window.recordingAction(forEndpoint: window.bedtime), .recordNight)
        XCTAssertTrue(HomePlanArcLayout(plan: window).usesEventOrder)
    }
}
