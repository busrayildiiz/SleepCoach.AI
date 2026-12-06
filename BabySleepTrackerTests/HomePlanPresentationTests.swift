import XCTest
@testable import BabySleepTracker

final class HomePlanPresentationTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
    }

    private func wake(on day: Int, hour: Int = 7) -> DailyWakeRecord {
        DailyWakeRecord(day: at(day, 0), wakeTime: at(day, hour))
    }

    private func plan(at now: Date, records: [SleepRecord], wakes: [DailyWakeRecord], day: Date? = nil,
                      forecast: HomePlanForecast = .init()) -> HomePlanPresentation {
        .init(evidence: .init(records: records, wakeRecords: wakes), evaluation: .init(now: now, calendar: calendar),
              selectedDay: day, forecast: forecast)
    }

    func testSelectingCompletedNapOrRecordedWakeDoesNotTargetOngoingNap() {
        let morning = wake(on: 8)
        let completed = SleepRecord(date: at(8, 9), duration: 65)
        let active = SleepRecord(date: at(8, 12), duration: 0, isOngoing: true)
        let plan = plan(at: at(8, 12, 41), records: [completed, active], wakes: [morning])

        XCTAssertEqual(plan.liveNapNumber, 2)
        XCTAssertEqual(plan.actions(for: plan.defaultSelection), [.finishNap(active.id), .addBreak(active.id)])
        let completedSelection = HomePlanPresentation.Selection.event("record:\(completed.id.uuidString)")
        XCTAssertEqual(plan.actions(for: completedSelection), [.editNap(completed.id), .details(at(8, 0))])
        XCTAssertEqual(plan.coachEvent(for: completedSelection)?.recordID, completed.id)
        XCTAssertEqual(plan.actions(for: .event(plan.wake.id)), [.editWake(morning.id)])
    }

    func testSelectedRecordedWakeKeepsEditActionNearBedtime() {
        let morning = wake(on: 8)
        let bedtime = HomePlanForecast.Estimate(time: at(8, 19), window: at(8, 19)...at(8, 20), source: .recordedEstimate)
        let plan = plan(at: at(8, 18, 45), records: [SleepRecord(date: at(8, 13), duration: 90)], wakes: [morning],
                        forecast: .init(bedtime: bedtime, nextIsBedtime: true))

        XCTAssertEqual(plan.defaultSelection, .event(plan.bedtime.id))
        XCTAssertEqual(plan.domain, morning.wakeTime...bedtime.time)
        XCTAssertEqual(plan.actions(for: plan.defaultSelection), [.recordNight])
        XCTAssertEqual(plan.actions(for: .event(plan.wake.id)), [.editWake(morning.id)])
        XCTAssertEqual(plan.bedtime.state, .expected)
    }

    func testHistoryUsesItsOwnObservationsAndNeverInheritsTodaysForecast() {
        let historical = SleepRecord(date: at(7, 11), duration: 50)
        let active = SleepRecord(date: at(8, 11, 30), duration: 0, isOngoing: true)
        let liveForecast = HomePlanForecast.Estimate(time: at(8, 17), source: .ageGuidance)
        let plan = plan(at: at(8, 12), records: [historical, active], wakes: [wake(on: 7), wake(on: 8)],
                        day: at(7, 0), forecast: .init(nextNap: liveForecast, bedtime: liveForecast))

        XCTAssertTrue(plan.isHistorical)
        XCTAssertEqual(plan.assessment.active?.record.id, active.id)
        XCTAssertEqual(plan.defaultSelection, .summary)
        XCTAssertEqual(plan.overview.recordedMinutes, 50)
        XCTAssertNil(plan.nextNap)
        XCTAssertNil(plan.domain)
        XCTAssertEqual(plan.actions(for: .event(plan.naps[0].id)), [.editNap(historical.id), .details(at(7, 0))])
        XCTAssertNil(plan.coachEvent(for: .summary))
    }

    func testOvernightOwnsItsStartDayAcrossDaylightSavingAndKeepsItsWakeBoundaries() {
        let night = SleepRecord(date: at(7, 19), duration: 0, kind: .nightSleep, isOngoing: true)
        let nap = SleepRecord(date: at(7, 10), duration: 45)
        let active = plan(at: at(8, 4), records: [night, nap], wakes: [wake(on: 7)])
        XCTAssertFalse(active.isHistorical)
        XCTAssertEqual(active.day, at(7, 0))
        XCTAssertEqual(active.bedtime.elapsed, 8 * 60)
        XCTAssertEqual(active.actions(for: active.defaultSelection), [.endNight(night.id, review: false), .details(at(7, 0))])

        let observedNight = SleepRecord(id: night.id, date: night.date, duration: 0, kind: .nightSleep, endDate: at(8, 6))
        let archive = plan(at: at(8, 10), records: [observedNight, nap], wakes: [wake(on: 7), wake(on: 8, hour: 6)],
                           day: at(7, 0))
        XCTAssertEqual(archive.overview.nightMinutes, 10 * 60)
        XCTAssertEqual(archive.overview.followingWake, at(8, 6))
        XCTAssertEqual(archive.actions(for: .event(archive.bedtime.id)), [.details(at(7, 0))])
        XCTAssertEqual(archive.overview.coverage, .unknown)
    }

    func testOverviewSubtractsOverlappingBreaksAndOnlyIncludesTrustedLiveElapsedTime() {
        let completed = SleepRecord(date: at(8, 9), duration: 70)
        let active = SleepRecord(date: at(8, 12), duration: 0, isOngoing: true)
        let firstBreak = SleepRecord(date: at(8, 9, 10), duration: 20, kind: .break, parentNapID: completed.id)
        let overlap = SleepRecord(date: at(8, 9, 25), duration: 10, kind: .break, parentNapID: completed.id)
        let liveBreak = SleepRecord(date: at(8, 12, 10), duration: 5, kind: .break, parentNapID: active.id)
        let records = [completed, active, firstBreak, overlap, liveBreak]
        let live = plan(at: at(8, 12, 35), records: records, wakes: [wake(on: 8)])

        XCTAssertEqual(live.overview.recordedMinutes, 75)
        XCTAssertEqual(live.overview.breakCount, 3)
        XCTAssertEqual(live.overview.breakMinutes, 30)
        XCTAssertEqual(live.overview.napCount, 2)
        XCTAssertTrue(live.overview.ongoingNap)
        XCTAssertNil(live.overview.nightMinutes)

        let later = plan(at: at(9, 9), records: records, wakes: [wake(on: 8), wake(on: 9)], day: at(8, 0))
        XCTAssertEqual(later.overview.recordedMinutes, 45)
        XCTAssertFalse(later.overview.ongoingNap)
        XCTAssertEqual(later.overview.limitation, .unresolved)
    }

    func testMissingWakeDoesNotManufactureAnArcAndReviewIsNotLive() {
        let nap = SleepRecord(date: at(8, 9), duration: 0, isOngoing: true)
        let forecast = HomePlanForecast(bedtime: .init(time: at(8, 19), source: .ageGuidance))
        let plan = plan(at: at(8, 17), records: [nap], wakes: [], forecast: forecast)
        XCTAssertNil(plan.domain)
        XCTAssertNil(plan.wake.start)
        XCTAssertEqual(plan.naps[0].state, .review)
        XCTAssertFalse(plan.overview.ongoingNap)
        XCTAssertNil(plan.overview.recordedMinutes)
    }

    func testGuidanceKeyTracksSelectedRecordRevisionAndDayScope() {
        let nap1 = SleepRecord(date: at(8, 9), duration: 35)
        let nap2 = SleepRecord(date: at(8, 10, 45), duration: 0, isOngoing: true)
        var evidence = LearningEvidenceSnapshot(records: [nap1, nap2], wakeRecords: [wake(on: 8)])
        let evaluation = SleepEvaluation(now: at(8, 11, 15), calendar: calendar)
        let plan = HomePlanPresentation(evidence: evidence, evaluation: evaluation, selectedDay: nil)
        let profile = ScopedSleepGuidance.Profile(TestPrivateDataStore())
        let first = ScopedSleepGuidance.Request(plan: plan, evidence: evidence, profile: profile, event: plan.naps[0])
        let second = ScopedSleepGuidance.Request(plan: plan, evidence: evidence, profile: profile, event: plan.naps[1])
        let whole = ScopedSleepGuidance.Request(plan: plan, evidence: evidence, profile: profile)
        XCTAssertNotEqual(first.key, second.key)
        XCTAssertNotEqual(first.key, whole.key)
        XCTAssertNotEqual(DefaultInsightAgent().scopedGuidance(for: first), DefaultInsightAgent().scopedGuidance(for: second))

        var revised = nap1
        revised.persistedRevision = UUID()
        evidence.sleeps[0] = LearningSleepEvidence(record: revised)
        let refreshed = ScopedSleepGuidance.Request(plan: plan, evidence: evidence, profile: profile, event: plan.naps[0])
        XCTAssertNotEqual(first.key, refreshed.key)
    }

    func testGreetingBoundariesUseTheDeviceCalendarRatherThanThePlanDate() {
        XCTAssertEqual(HomeGreeting.dayPart(at: at(8, 4, 59), calendar: calendar), .evening)
        XCTAssertEqual(HomeGreeting.dayPart(at: at(8, 5), calendar: calendar), .morning)
        XCTAssertEqual(HomeGreeting.dayPart(at: at(8, 11, 59), calendar: calendar), .morning)
        XCTAssertEqual(HomeGreeting.dayPart(at: at(8, 12), calendar: calendar), .afternoon)
        XCTAssertEqual(HomeGreeting.dayPart(at: at(8, 17, 59), calendar: calendar), .afternoon)
        XCTAssertEqual(HomeGreeting.dayPart(at: at(8, 18), calendar: calendar), .evening)
        var utc = calendar
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        XCTAssertEqual(HomeGreeting.dayPart(at: at(8, 11, 59), calendar: utc), .afternoon)
    }
}
