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

    func testAddOptionsOnlyOfferMissingWakeAndNightButAlwaysAllowAnotherNap() {
        let nap = SleepRecord(date: at(16, 11), duration: 50)
        let night = SleepRecord(date: at(16, 20), duration: 0, kind: .nightSleep, isOngoing: true)
        XCTAssertEqual(project([nap]).recordOptions, [.nap, .night])
        XCTAssertEqual(project([nap, night]).recordOptions, [.nap])
        XCTAssertTrue(project([], readable: false).recordOptions.isEmpty)

        func options(_ wakes: [DailyWakeRecord]) -> [HistoryDay.RecordOption] {
            HistoryDay(day: at(16), snapshot: .init(records: [nap], wakeRecords: wakes),
                       accounting: .init(records: [nap], now: at(16, 15), calendar: calendar),
                       activeID: nil).recordOptions
        }
        XCTAssertEqual(options([]), [.wake, .nap, .night])
        XCTAssertEqual(options([.init(day: at(16), wakeTime: at(16, 7)),
                                .init(day: at(16), wakeTime: at(16, 8))]), [.nap, .night])
    }

    private func liveDay(_ records: [SleepRecord], now: Date, day: Date? = nil,
                         confirmation: StillSleepingConfirmation? = nil) -> HistoryDay {
        let wake = DailyWakeRecord(day: at(23), wakeTime: at(23, 8, 32))
        let snapshot = LearningEvidenceSnapshot(records: records, wakeRecords: [wake])
        let evaluation = SleepEvaluation(now: now, calendar: calendar, confirmation: confirmation)
        let assessment = SleepStateCalculator.assess(records: records, wakes: [wake], evaluation: evaluation)
        let active = assessment.active.flatMap { $0.elapsed == nil ? nil : $0.record.id }
        return HistoryDay(day: day ?? at(23), snapshot: snapshot,
                          accounting: .init(records: records, now: now, calendar: calendar), activeID: active)
    }

    func testOvernightProgressUsesLocalMidnightWithoutMovingTheNight() throws {
        let night = SleepRecord(date: at(23, 20, 8), duration: 0, kind: .nightSleep, isOngoing: true)
        let now = at(24, 0, 43)
        let today = liveDay([night], now: now, day: at(24))
        XCTAssertEqual(today.status, .overnight)
        XCTAssertTrue(today.showsLiveProgress)
        XCTAssertEqual(today.overnight?.record.id, night.id)
        XCTAssertEqual(today.overnight?.minutes, 43)
        XCTAssertEqual(liveDay([night], now: at(24), day: at(24)).overnight?.minutes, 0)
        XCTAssertEqual(liveDay([night], now: at(24, 0, 44), day: at(24)).overnight?.minutes, 44)
        XCTAssertTrue(today.sleeps.isEmpty)
        XCTAssertNil(today.total)
        XCTAssertNil(today.bedtime)
        XCTAssertNil(today.sample)
        XCTAssertEqual(liveDay([night], now: now).night, 275)
        XCTAssertNil(liveDay([night], now: at(26), day: at(26)).overnight)
    }

    func testCompletedOvernightClipsBreakAndKeepsNewNapsSeparate() {
        let night = SleepRecord(date: at(23, 20), duration: 660, kind: .nightSleep)
        let pause = SleepRecord(date: at(23, 23, 50), duration: 25, kind: .break, parentNapID: night.id)
        let nap = SleepRecord(date: at(24, 12), duration: 40)
        let today = liveDay([night, pause, nap], now: at(24, 14), day: at(24))
        XCTAssertEqual(today.overnight?.minutes, 405)
        XCTAssertFalse(today.showsLiveProgress)
        XCTAssertEqual(today.total, 40)
        XCTAssertEqual(today.sleeps.map(\.id), [nap.id])
        let ended = SleepRecord(date: at(23, 20), duration: 240, kind: .nightSleep)
        XCTAssertEqual(liveDay([ended], now: at(24, 9), day: at(24)).status, .empty)
    }

    func testLiveNapProgressIgnoresArchivedOpenSessionWithoutClosingIt() {
        let archived = SleepRecord(date: at(17, 20), duration: 0, kind: .nightSleep, isOngoing: true)
        let nap = SleepRecord(date: at(23, 12, 18), duration: 0, isOngoing: true)
        let records = [archived, nap]
        let now = at(23, 14, 21)
        let day = liveDay(records, now: now)
        XCTAssertEqual(day.status, .inProgress)
        XCTAssertEqual(day.active?.id, nap.id)
        XCTAssertEqual(day.activeNapMinutes, 123)
        XCTAssertEqual(day.total, 123)
        XCTAssertEqual(day.daytime, 123)
        XCTAssertNil(day.sample)
        XCTAssertNil(day.night)
        XCTAssertEqual(liveDay(records, now: at(23, 14, 22)).total, 124)
        let old = liveDay(records, now: now, day: at(17))
        XCTAssertEqual(old.status, .nightEnd)
        XCTAssertNil(old.total)
        XCTAssertNil(old.active)
        let home = HomePlanPresentation(evidence: .init(records: records,
            wakeRecords: [.init(day: at(23), wakeTime: at(23, 8, 32))]),
            evaluation: .init(now: now, calendar: calendar), selectedDay: at(23))
        XCTAssertEqual(home.overview.recordedMinutes, 123)
        XCTAssertEqual(home.overview.recordedMinutes, day.total)
        let segments = day.napSegments(accounting: .init(records: records, now: now, calendar: calendar))
        XCTAssertEqual(segments.map(\.minutes), [123])
        XCTAssertEqual(segments.first?.range, HomePlanArcLayout(plan: home).markers.first?.segment)
        XCTAssertNil(segments.first?.record.observedEnd)
    }

    func testLiveNapWithBreakAndEarlierNapStopsAdvancingOnFinish() {
        let first = SleepRecord(date: at(23, 10), duration: 35)
        let nap = SleepRecord(date: at(23, 12, 18), duration: 0, isOngoing: true)
        let pause = SleepRecord(date: at(23, 13), duration: 10, kind: .break, parentNapID: nap.id)
        let day = liveDay([first, nap, pause], now: at(23, 14, 21))
        XCTAssertEqual(day.activeNapMinutes, 113)
        XCTAssertEqual(day.awake, 10)
        XCTAssertEqual(day.total, 148)
        XCTAssertEqual(day.daytime, 148)
        let ended = SleepRecord(id: nap.id, date: nap.date, duration: 123)
        let finished = liveDay([first, ended, pause], now: at(23, 14, 40))
        XCTAssertNil(finished.active)
        XCTAssertNil(finished.activeNapMinutes)
        XCTAssertEqual(finished.daytime, 148)
        XCTAssertEqual(finished.total, 148)
        let engine = SleepAccounting(records: [first, ended, pause], now: at(23, 14, 40), calendar: calendar)
        XCTAssertEqual(finished.napSegments(accounting: engine).map(\.minutes), [35, 113])
    }

    func testLiveNapDoesNotHideActualOverlapOrCountUnconfirmedElapsedTime() {
        let nap = SleepRecord(date: at(23, 12, 18), duration: 0, isOngoing: true)
        let now = at(23, 14, 21)
        let overlapping = SleepRecord(date: at(23, 12), duration: 45)
        let sameDay = liveDay([overlapping, nap], now: now)
        XCTAssertEqual(sameDay.status, .conflict)
        XCTAssertNil(sameDay.total)
        let previous = SleepRecord(date: at(22, 22), duration: 900, kind: .nightSleep)
        let crossDay = liveDay([previous, nap], now: now)
        // A later observed night end disqualifies the nap as a live candidate.
        XCTAssertNil(crossDay.active)
        let accounting = SleepAccounting(records: [previous, nap], now: now, calendar: calendar)
        XCTAssertEqual(accounting.recordedProgress(on: at(23), active: nap).unavailableReason, .conflict)
        XCTAssertNil(crossDay.daytime)
        let overdue = at(23, 16, 18)
        let review = liveDay([nap], now: overdue, confirmation: .init(record: nap, date: overdue))
        XCTAssertNil(review.active)
        XCTAssertNil(review.total)
        XCTAssertEqual(review.status, .napEnd)
    }

    func testHomeAndHistoryPlaceTheSameNapOnTheOrbit() throws {
        let wake = DailyWakeRecord(day: at(16), wakeTime: at(16, 8, 28))
        let nap = SleepRecord(date: at(16, 12, 20), duration: 116)
        let night = SleepRecord(date: at(16, 20, 13), duration: 630, kind: .nightSleep)
        let plan = HomePlanPresentation(evidence: .init(records: [nap, night], wakeRecords: [wake]),
                                        evaluation: .init(now: at(17, 12), calendar: calendar), selectedDay: at(16))
        let range = try XCTUnwrap(HomePlanArcLayout(plan: plan).markers.first?.segment)
        let geometry = SleepOrbitGeometry(width: 342, labelWidth: 58, stacked: false)
        let engine = SleepAccounting(records: [nap, night], now: at(17, 12), calendar: calendar)
        let day = HistoryDay(day: at(16), snapshot: .init(records: [nap, night], wakeRecords: [wake]),
                             accounting: engine, activeID: nil)
        XCTAssertEqual(day.napSegments(accounting: engine).first?.range, range)
        XCTAssertEqual(range.lowerBound, 232.0 / 705, accuracy: 0.0001)
        XCTAssertEqual(range.upperBound, 348.0 / 705, accuracy: 0.0001)
        XCTAssertEqual(geometry.point(0.5).y, 21, accuracy: 0.01)
        XCTAssertEqual(geometry.labelPosition(for: range).x, 135.8, accuracy: 0.2)
        XCTAssertTrue(geometry.canPlaceLabels([range]))
        XCTAssertFalse(geometry.canPlaceLabels([range, 0.50...0.55]))
        XCTAssertFalse(geometry.canPlaceLabels([0.04...0.11]))
        XCTAssertFalse(SleepOrbitGeometry(width: 342, labelWidth: 58, stacked: true).canPlaceLabels([range]))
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

    func testHistoryTimelineUsesTheObservedEndAndKeepsTheBreakWithItsNight() throws {
        let nap = SleepRecord(date: at(16, 12), duration: 60)
        let night = SleepRecord(date: at(16, 20), duration: 660, kind: .nightSleep)
        let pause = SleepRecord(date: at(17, 2), duration: 15, kind: .break, parentNapID: night.id)
        let day = project([nap, night, pause])
        let now = at(17, 12, 41)
        let band = try XCTUnwrap(HistoryDayTimeline(day: day, now: now))
        XCTAssertEqual(band.start, at(16, 7))
        XCTAssertEqual(band.end, at(17, 7))
        XCTAssertEqual(band.fraction(nap.date), 5.0 / 24, accuracy: 0.0001)
        let segments = HistoryStripSegment.segments(day: day, calendar: calendar, now: now)
        XCTAssertEqual(segments.map(\.id), [nap.id, night.id, pause.id])
        guard segments.count == 3 else { return }
        XCTAssertEqual(segments[0].start, 6.0 / 26, accuracy: 0.0001)
        XCTAssertEqual(segments[1].end, 25.0 / 26, accuracy: 0.0001)
        XCTAssertEqual(segments[2].owner, .nightSleep)
        XCTAssertEqual(segments[2].start, 20.0 / 26, accuracy: 0.0001)
        XCTAssertEqual(day.sample?.total, 705)
        XCTAssertEqual(day.sample?.night, 645)
    }

    func testWeekClippingDoesNotChangeDailyDurationOrCompleteMissingRecords() throws {
        let nap = SleepRecord(date: at(16, 12), duration: 60)
        let longNight = SleepRecord(date: at(16, 21), duration: 720, kind: .nightSleep)
        let day = project([nap, longNight])
        let now = at(17, 12, 41)
        let strips = HistoryStripSegment.segments(day: day, calendar: calendar, now: now)
        XCTAssertEqual(strips.last?.end, 1)
        XCTAssertEqual(try XCTUnwrap(HistoryDayTimeline(day: day, now: now)).end, at(17, 9))
        XCTAssertEqual(day.sample?.total, 780)

        let open = SleepRecord(date: at(16, 21), duration: 0, kind: .nightSleep, isOngoing: true)
        let missing = project([nap, open])
        XCTAssertNil(HistoryDayTimeline(day: missing, now: now))
        XCTAssertNil(missing.sample)
        XCTAssertEqual(HistoryStripSegment.segments(day: missing, calendar: calendar, now: now).map(\.id), [nap.id])
        let live = project([nap, open], active: open.id)
        XCTAssertNil(live.sample)
        XCTAssertEqual(try XCTUnwrap(HistoryDayTimeline(day: live, now: now)).end, now)
    }

    func testNearbyBreaksHaveSeparateTargetsOverTheSameNight() throws {
        let night = SleepRecord(date: at(16, 20), duration: 660, kind: .nightSleep)
        let pauses = [1, 2].map {
            SleepRecord(date: at(17, $0), duration: 5, kind: .break, parentNapID: night.id)
        }
        let day = project([night] + pauses)
        let band = try XCTUnwrap(HistoryDayTimeline(day: day, now: at(17, 12, 41)))
        let marks = band.marks(for: day.breaks, width: 300)
        XCTAssertEqual(marks.map(\.id), pauses.map(\.id))
        guard marks.count == 2 else { return }
        XCTAssertLessThanOrEqual(marks[0].target.maxX, marks[1].target.minX)
        for mark in marks {
            XCTAssertTrue(mark.target.contains(mark.bar))
            XCTAssertEqual(mark.target.height, 44)
            XCTAssertEqual(mark.bar.midX, 300 * CGFloat(band.fraction(mark.record.date.addingTimeInterval(150))),
                           accuracy: 0.001)
        }
    }

    func testMonthMapUsesSeparateBandsForTotalNightAndNaps() {
        func sample(night: Int, naps: Int) -> HistorySample {
            HistorySample(total: night + naps, naps: naps, night: night, wake: at(16, 7), bedtime: at(16, 20))
        }
        let first = sample(night: 690, naps: 90)
        let second = sample(night: 720, naps: 110)
        for metric in HistoryMapMetric.allCases {
            XCTAssertEqual(metric.tone(for: sample(night: 689, naps: 89)), .light)
            XCTAssertEqual(metric.tone(for: first), .middle)
        }
        XCTAssertEqual(HistoryMapMetric.total.tone(for: second), .middle)
        XCTAssertEqual(HistoryMapMetric.night.tone(for: second), .deep)
        XCTAssertEqual(HistoryMapMetric.naps.tone(for: second), .deep)
        XCTAssertEqual(HistoryMapMetric.total.tone(for: sample(night: 720, naps: 120)), .deep)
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
        XCTAssertEqual(revised.nightEndTitle, "Morning wake")
        // The same clock time without the night link is still an independent observation.
        XCTAssertEqual(project([night]).nightEndTitle, "Night end")
    }

    func testDayIDsStayAtLocalDayStartAcrossAMidnightClockChange() throws {
        var cal = calendar
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Havana"))
        let noon = try XCTUnwrap(cal.date(from: DateComponents(year: 2024, month: 3, day: 10, hour: 12)))
        let period = HistoryPeriod(now: noon, calendar: cal)
        let week = period.seven(ending: period.today)
        XCTAssertEqual(week.map { cal.component(.day, from: $0) }, Array(4...10))
        XCTAssertEqual(week, week.map { cal.startOfDay(for: $0) })
        XCTAssertEqual(period.shift(period.today, 1), period.month(noon)[10])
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

extension HistoryPresentationTests {
    private func comparison(_ kind: HistoryComparison.Kind, recent: Int, earlier: Int,
                            readable: Bool = true, birth: Date? = nil) -> HistoryComparison? {
        let now = at(17, 12)
        let period = HistoryPeriod(now: now, calendar: calendar)
        let dates = kind == .week ? period.seven(ending: at(16)) : period.month(now).filter { $0 <= period.today }
        let previous = kind.previousDates(for: dates.filter { $0 < period.today }, period: period)
        var evidence = LearningEvidenceSnapshot(sleeps: [], wakes: [], storageIsReadable: readable)
        for date in Array(previous.prefix(earlier)) + Array(dates.prefix(recent)) {
            let isCurrent = date >= dates[0]
            let minutes = isCurrent ? 30 : 60
            let bedtime = isCurrent && calendar.component(.day, from: date).isMultiple(of: 2) ? 21 : 20
            func hour(_ h: Int) -> Date { calendar.date(byAdding: .hour, value: h, to: date)! }
            evidence.wakes.append(.init(record: .init(day: date, wakeTime: hour(7)), source: .verifiedObservation))
            evidence.sleeps.append(.init(record: .init(date: hour(10), duration: minutes), source: .verifiedObservation))
            evidence.sleeps.append(.init(record: .init(date: hour(bedtime), duration: 600, kind: .nightSleep),
                                         source: .verifiedObservation))
        }
        let accounting = SleepAccounting(records: evidence.sleeps.map(\.record), now: now, calendar: calendar)
        let days = dates.map { HistoryDay(day: $0, snapshot: evidence, accounting: accounting, activeID: nil) }
        return HistoryComparison(kind: kind, days: days, evidence: evidence, accounting: accounting, birthDate: birth)
    }

    func testWeeklyComparisonUsesRecordedDaysAndAgeAtSelection() throws {
        let birth = calendar.date(byAdding: .month, value: -8, to: at(16))!
        let result = try XCTUnwrap(comparison(.week, recent: 4, earlier: 5, birth: birth))
        XCTAssertEqual(result.previousDates, at(3)...at(9))
        XCTAssertEqual(result.dates, at(10)...at(16))
        XCTAssertEqual(result.current.count, 4)
        XCTAssertEqual(result.previous?.count, 5)
        XCTAssertEqual(result.current.total, 630)
        XCTAssertEqual(result.previous?.total, 660)
        XCTAssertEqual(result.current.bedtimeSpread, 30)
        XCTAssertEqual(result.previous?.bedtimeSpread, 0)
        XCTAssertTrue(result.interpretation.contains("30m less"))
        XCTAssertTrue(result.interpretation.contains("more variable"))
        XCTAssertEqual(result.ageMonths, 8)
        XCTAssertEqual(result.ageWeeks, 34)
        XCTAssertTrue(result.nextStep.contains("34 weeks"))
        XCTAssertTrue(result.nextStep.contains("8 months"))
        XCTAssertTrue(result.nextStep.contains("can’t identify a growth spurt"))
    }

    func testNoComparisonFromSparseOrUnavailableRecords() throws {
        XCTAssertNil(comparison(.week, recent: 3, earlier: 7))
        XCTAssertNil(comparison(.month, recent: 13, earlier: 16))
        XCTAssertNil(comparison(.week, recent: 7, earlier: 7, readable: false))
        XCTAssertNil(comparison(.week, recent: 7, earlier: 7, birth: at(15)))
        let result = try XCTUnwrap(comparison(.week, recent: 4, earlier: 3))
        XCTAssertNil(result.previous)
        XCTAssertFalse(result.interpretation.contains("less"))
        XCTAssertFalse(result.nextStep.contains("growth spurt"))
    }

    func testMonthToDateExcludesTodayAndMatchesPreviousMonth() throws {
        let result = try XCTUnwrap(comparison(.month, recent: 16, earlier: 14))
        XCTAssertEqual(result.dates, at(1)...at(16))
        XCTAssertEqual(result.previousDates.lowerBound, calendar.date(byAdding: .month, value: -1, to: at(1)))
        XCTAssertEqual(calendar.component(.day, from: result.previousDates.upperBound), 16)
        XCTAssertEqual(result.previous?.count, 14)
        XCTAssertEqual(result.current.total, 630)
        XCTAssertNil(result.ageMonths)
        XCTAssertFalse(result.nextStep.contains("growth spurt"))
        let period = HistoryPeriod(now: at(17), calendar: calendar)
        let feb = calendar.date(from: DateComponents(year: 2024, month: 2, day: 1))!
        XCTAssertEqual(HistoryComparison.Kind.month.previousDates(for: period.month(feb), period: period).count, 31)
    }

    func testBedtimeSpreadUsesCircularDistance() {
        let samples = [at(10,23,50), at(11,0,10), at(12,23,50), at(13,0,10)].map {
            HistorySample(total: 660, naps: 60, night: 600, wake: at(10,7), bedtime: $0)
        }
        XCTAssertEqual(HistoryComparison.Metrics(samples, kind: .week, calendar: calendar)?.bedtimeSpread, 10)
    }
}
