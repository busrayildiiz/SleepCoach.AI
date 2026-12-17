import XCTest
@testable import BabySleepTracker

final class HistoryPresentationTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        return calendar
    }

    private func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func project(_ records: [SleepRecord], verified: Bool = true, readable: Bool = true,
                         confirmedZero: Bool = false, active: UUID? = nil) -> HistoryDay {
        let source: LearningEvidenceSource = verified ? .verifiedObservation : .recordedUnverified
        let wakes = [16, 17].map { LearningWakeEvidence(record: .init(day: at($0), wakeTime: at($0, 7)), source: source) }
        let snapshot = LearningEvidenceSnapshot(sleeps: records.map { .init(record: $0, source: source) },
            wakes: wakes, daytime: confirmedZero ? [.init(morning: wakes[0], following: wakes[1],
                coverage: .confirmedComplete, source: source, naps: [])] : [], storageIsReadable: readable)
        return HistoryDay(day: at(16), snapshot: snapshot,
            accounting: .init(records: records, now: at(17, 12, 41), calendar: calendar), activeID: active)
    }

    func testNightKeepsNextDayBreakAndNapEditChangesNet() {
        let night = SleepRecord(date: at(16, 20, 15), duration: 655, kind: .nightSleep)
        let pause = SleepRecord(date: at(17, 2, 10), duration: 15, kind: .break, parentNapID: night.id)
        let first = SleepRecord(date: at(16, 10, 5), duration: 65)
        let second = SleepRecord(date: at(16, 14, 40), duration: 50)
        let original = project([first, second, night, pause])
        XCTAssertEqual(original.breaks.map(\.id), [pause.id])
        XCTAssertEqual(original.awake, 15)
        XCTAssertEqual(original.night, 640)
        XCTAssertEqual(original.sample?.total, 755)
        XCTAssertEqual(original.daytime, 115)
        let edited = SleepRecord(id: second.id, date: second.date, duration: 65)
        XCTAssertEqual(project([first, edited, night, pause]).total, 770)
        XCTAssertEqual(original.total, 755)
        XCTAssertNil(project([first, first, night]).sample)
        XCTAssertNil(project([first, night], verified: false).sample)
        XCTAssertEqual(project([], readable: false).status, .unavailable)
        XCTAssertEqual(project([]).status, .night)
        let open = SleepRecord(date: pause.date, duration: 0, kind: .break, parentNapID: night.id, isOngoing: true)
        XCTAssertEqual(project([first, night, open]).status, .awake)
    }

    func testNoInferredEndOrZero() {
        let nap = SleepRecord(date: at(16, 10), duration: 103)
        let open = SleepRecord(date: at(16, 20), duration: 0, kind: .nightSleep, isOngoing: true)
        let missing = project([nap, open])
        XCTAssertEqual(missing.total, 103)
        XCTAssertEqual(missing.status, .nightEnd)
        XCTAssertNil(missing.sample)
        XCTAssertEqual(project([nap, open], active: open.id).status, .inProgress)
        let night = SleepRecord(date: open.date, duration: 660, kind: .nightSleep)
        XCTAssertNil(project([night]).sample)
        XCTAssertEqual(project([night], confirmedZero: true).sample?.naps, 0)
    }

    func testRecordedDenominatorAndClockMeans() {
        let data = [(779,109,426,1205), (744,112,435,1220), (765,126,416,1197),
                    (765,118,423,1205), (755,115,420,1215)]
        let samples = data.map { row in
            HistorySample(total: row.0, naps: row.1, night: row.0 - row.1,
                          wake: at(16, row.2 / 60, row.2 % 60), bedtime: at(16, row.3 / 60, row.3 % 60))
        }
        let week = HistoryWeek(samples: samples, calendar: calendar)
        XCTAssertEqual(week.average(\.total), 762)
        XCTAssertEqual(week.average(\.naps), 116)
        XCTAssertEqual(week.clock(\.wake), 424)
        XCTAssertEqual(week.clock(\.bedtime), 1208)
        XCTAssertNil(HistoryWeek(samples: [], calendar: calendar).average(\.total))
        XCTAssertEqual(HistoryWeek(samples: [samples[0]], calendar: calendar).average(\.total), 779)
        let midnight = [at(15,23,50), at(16,0,10)].map { HistorySample(total: 1, naps: 0, night: 1, wake: $0, bedtime: $0) }
        XCTAssertEqual(HistoryWeek(samples: midnight, calendar: calendar).clock(\.bedtime), 0)
    }

    func testEditRejectsOverlapAndCannotLeaveBreakOutsideParent() {
        let nap = SleepRecord(date: at(16, 10), duration: 60)
        let pause = SleepRecord(date: at(16, 10, 40), duration: 10, kind: .break, parentNapID: nap.id)
        let next = SleepRecord(date: at(16, 12), duration: 50)
        func accepts(_ duration: Int) -> Bool {
            HistoryEdit.fits(SleepRecord(id: nap.id, date: nap.date, duration: duration),
                             records: [nap, pause, next], now: at(17))
        }
        XCTAssertFalse(accepts(45))
        XCTAssertTrue(accepts(50))
        XCTAssertTrue(accepts(120))
        XCTAssertFalse(accepts(121))
        let conflict = SleepRecord(date: at(16, 10, 45), duration: 60)
        XCTAssertEqual(project([nap, conflict]).status, .conflict)
        XCTAssertNil(project([nap, conflict]).total)
    }

    func testEmptyDayAndRevokedCoverage() {
        let night = SleepRecord(date: at(16, 20), duration: 660, kind: .nightSleep)
        let empty = HistoryDay(day: at(16), snapshot: .init(sleeps: [], wakes: []),
                               accounting: .init(records: [], now: at(17), calendar: calendar), activeID: nil)
        XCTAssertEqual(empty.status, .empty)
        XCTAssertNil(empty.total)
        let first = LearningWakeEvidence(record: .init(day: at(16), wakeTime: at(16, 7)), source: .verifiedObservation)
        let next = LearningWakeEvidence(record: .init(day: at(17), wakeTime: at(17, 7)), source: .verifiedObservation,
                                        completedNightID: night.id)
        let review = LearningDaytimeEvidence(morning: first, following: next, coverage: .confirmedComplete,
                                             source: .verifiedObservation, naps: [])
        let changed = LearningWakeEvidence(record: .init(id: first.record.id, day: at(16), wakeTime: at(16, 8)),
                                           source: .verifiedObservation)
        let snapshot = LearningEvidenceSnapshot(sleeps: [.init(record: night, source: .verifiedObservation)],
                                                wakes: [changed, next], daytime: [review])
        let revised = HistoryDay(day: at(16), snapshot: snapshot,
            accounting: .init(records: [night], now: at(17, 12), calendar: calendar), activeID: nil)
        XCTAssertNil(revised.sample)
        XCTAssertNil(revised.daytime)
        XCTAssertEqual(revised.linkedWake?.id, next.record.id)
    }

    func testCalendarWindows() {
        var cal = calendar
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        cal.firstWeekday = 2
        let period = HistoryPeriod(now: at(17), calendar: cal)
        let march = cal.date(from: DateComponents(year: 2026, month: 3, day: 10))!
        let week = period.seven(ending: march)
        XCTAssertEqual(week.map { cal.component(.day, from: $0) }, Array(4...10))
        XCTAssertEqual(week.last!.timeIntervalSince(week.first!), 143 * 3600)
        let feb = cal.date(from: DateComponents(year: 2024, month: 2, day: 1))!
        XCTAssertEqual(period.month(feb).count, 29)
        XCTAssertEqual(period.leadingSpaces(feb), 3)
    }
}
