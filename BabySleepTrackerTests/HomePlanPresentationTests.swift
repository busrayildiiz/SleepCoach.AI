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

    func testRecordUpdateComparesNightStartAndElapsedSleepAtOneInstant() {
        let day = at(8, 0)
        let now = at(9, 4, 18)
        let original = SleepRecord(date: at(8, 20, 50), duration: 0, kind: .nightSleep, isOngoing: true)
        let corrected = SleepRecord(id: original.id, date: at(8, 20, 45), duration: 0, kind: .nightSleep, isOngoing: true)
        let before = plan(at: now, records: [original], wakes: [], day: day)
        let after = plan(at: now, records: [corrected], wakes: [], day: day)

        XCTAssertEqual(HomePlanChange.changes(from: before, to: after), [
            .init(day: day, field: .nightStart, before: .time(original.date), after: .time(corrected.date)),
            .init(day: day, field: .recordedSleep, before: .duration(448), after: .duration(453))
        ])
        XCTAssertTrue(HomePlanChange.changes(from: after, to: after).isEmpty)
    }

    func testRecordUpdateAssignsLinkedWakeAndNightEndToTheirOwnDays() {
        let nightDay = at(8, 0)
        let wakeDay = at(9, 0)
        let now = at(9, 11)
        let oldWake = DailyWakeRecord(day: wakeDay, wakeTime: at(9, 7, 20))
        let newWake = DailyWakeRecord(id: oldWake.id, day: wakeDay, wakeTime: at(9, 7, 35))
        let original = SleepRecord(date: at(8, 20), duration: 680, kind: .nightSleep, endDate: oldWake.wakeTime)
        let corrected = SleepRecord(id: original.id, date: original.date, duration: 695, kind: .nightSleep,
                                    endDate: newWake.wakeTime)
        let changes = [nightDay, wakeDay].flatMap { day in
            let before = plan(at: now, records: [original], wakes: [oldWake], day: day)
            let after = plan(at: now, records: [corrected], wakes: [newWake], day: day)
            return HomePlanChange.changes(from: before, to: after)
        }

        XCTAssertEqual(changes.filter { $0.day == wakeDay }, [
            .init(day: wakeDay, field: .morningWake, before: .time(oldWake.wakeTime), after: .time(newWake.wakeTime))
        ])
        XCTAssertTrue(changes.contains(.init(day: nightDay, field: .nightEnd, before: .time(oldWake.wakeTime),
                                             after: .time(newWake.wakeTime))))
        XCTAssertTrue(changes.contains(.init(day: nightDay, field: .recordedSleep, before: .duration(680),
                                             after: .duration(695))))
    }

    func testRecordUpdateKeepsUnknownTotalsAndMissingBaselinesExplicit() {
        let now = at(9, 11)
        let day = at(8, 0)
        let original = SleepRecord(date: at(8, 10), duration: 45)
        let open = SleepRecord(id: original.id, date: original.date, duration: 0, isOngoing: true)
        let measured = plan(at: now, records: [original], wakes: [], day: day)
        let unconfirmed = plan(at: now, records: [open], wakes: [], day: day)
        let lostTotal = HomePlanChange.changes(from: measured, to: unconfirmed).first { $0.field == .recordedSleep }
        XCTAssertEqual(lostTotal, .init(day: day, field: .recordedSleep, before: nil,
                                       after: .durationUnavailable(.unresolved)))
        let confirmedTotal = HomePlanChange.changes(from: unconfirmed, to: measured).first { $0.field == .recordedSleep }
        XCTAssertEqual(confirmedTotal, .init(day: day, field: .recordedSleep, before: nil, after: .duration(45)))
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

    func testCompactHistoryOnlyAppliesToAnEmptyPastSleepDay() {
        let night = SleepRecord(date: at(7, 19), duration: 0, kind: .nightSleep, isOngoing: true)
        let now = at(8, 4)
        let emptyDay = at(6, 0)
        let empty = plan(at: now, records: [night], wakes: [], day: emptyDay)
        XCTAssertTrue(empty.isEmptyHistoricalDay)
        XCTAssertEqual(empty.assessment.active?.record.id, night.id)
        XCTAssertEqual(empty.actions(for: empty.defaultSelection), [.recordWake, .addHistoricalSleep])
        XCTAssertEqual(empty.emptyDayRecordingAction(for: empty.wake), .recordWake)
        XCTAssertEqual(empty.emptyDayRecordingAction(for: empty.bedtime), .recordNight)
        XCTAssertNil(empty.domain)
        XCTAssertNil(empty.overview.recordedMinutes)

        let overnight = plan(at: now, records: [night], wakes: [], day: at(7, 0))
        XCTAssertFalse(overnight.isEmptyHistoricalDay)
        XCTAssertEqual(overnight.bedtime.recordID, night.id)
        XCTAssertNil(overnight.emptyDayRecordingAction(for: overnight.bedtime))
        let calendarToday = plan(at: now, records: [night], wakes: [], day: at(8, 0))
        XCTAssertFalse(calendarToday.isEmptyDay)

        let unresolved = SleepRecord(date: at(6, 12), duration: 0, isOngoing: true)
        let unmeasured = plan(at: now, records: [night, unresolved], wakes: [], day: emptyDay)
        XCTAssertFalse(unmeasured.isEmptyHistoricalDay)
        XCTAssertEqual(unmeasured.overview.napCount, 1)
        XCTAssertNil(unmeasured.overview.recordedMinutes)

        let morning = wake(on: 6)
        var evidence = LearningEvidenceSnapshot(records: [night], wakeRecords: [morning])
        evidence.wakes[0] = .init(record: morning, source: .verifiedObservation)
        let wakeOnly = HomePlanPresentation(evidence: evidence, evaluation: .init(now: now, calendar: calendar),
                                           selectedDay: emptyDay)
        XCTAssertFalse(wakeOnly.isEmptyHistoricalDay)
        XCTAssertTrue(wakeOnly.wake.verified)
        XCTAssertTrue(wakeOnly.hasIncompleteNight)
        XCTAssertNil(wakeOnly.overview.recordedMinutes)

        let unreadable = HomePlanPresentation(evidence: .init(sleeps: [], wakes: [], storageIsReadable: false),
                                              evaluation: .init(now: now, calendar: calendar), selectedDay: emptyDay)
        XCTAssertFalse(unreadable.isEmptyDay)
        XCTAssertNil(unreadable.emptyDayRecordingAction(for: unreadable.wake))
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

    func testMissingNightUsesObservedSleepDayAndKeepsActionsAndGuidanceScoped() throws {
        func december(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
        }
        let day = december(6, 0)
        let now = december(7, 0, 18)
        let wake = DailyWakeRecord(day: day, wakeTime: december(6, 7, 10))
        let firstNap = SleepRecord(date: december(6, 10, 5), duration: 65)
        let secondNap = SleepRecord(date: december(6, 14, 20), duration: 60)
        var evidence = LearningEvidenceSnapshot(records: [firstNap, secondNap], wakeRecords: [wake])
        evidence.sleeps[0] = .init(record: firstNap, source: .verifiedObservation)
        let evaluation = SleepEvaluation(now: now, calendar: calendar, routine: .init(wakeHour: 7, bedHour: 19))
        let forecast = HomePlanForecast(bedtime: .init(time: december(7, 19), source: .ageGuidance))
        let plan = HomePlanPresentation(evidence: evidence, evaluation: evaluation, selectedDay: nil, forecast: forecast)
        XCTAssertEqual(plan.assessment.dayBoundary, .missingNight(day))
        XCTAssertEqual(plan.day, day)
        XCTAssertFalse(plan.isHistorical)
        XCTAssertFalse(plan.isEmptyHistoricalDay)
        XCTAssertEqual(plan.wake.start, december(6, 7, 10))
        XCTAssertEqual(plan.lastRecordedDaytimeEvent?.recordID, secondNap.id)
        XCTAssertEqual(plan.lastRecordedDaytimeEvent?.end, december(6, 15, 20))
        XCTAssertEqual(plan.naps.map(\.verified), [true, false])
        XCTAssertNil(plan.domain)
        XCTAssertNil(plan.bedtime.start)
        XCTAssertEqual(plan.overview.recordedMinutes, 125)
        XCTAssertEqual(plan.overview.napCount, 2)
        XCTAssertEqual(plan.overview.breakCount, 0)
        XCTAssertNil(plan.overview.nightMinutes)
        XCTAssertNil(plan.overview.followingWake)
        XCTAssertEqual(plan.defaultSelection, .now)
        XCTAssertEqual(plan.actions(for: .now), [.recordNight, .stillAwake])
        XCTAssertEqual(plan.actions(for: .event(plan.wake.id)), [.editWake(wake.id)])

        let nap = try XCTUnwrap(plan.naps.last)
        let selectedNap = HomePlanPresentation.Selection.event(nap.id)
        XCTAssertEqual(plan.actions(for: selectedNap), [.editNap(secondNap.id), .details(day)])
        let profile = ScopedSleepGuidance.Profile(TestPrivateDataStore())
        let missing = ScopedSleepGuidance.Request(plan: plan, evidence: evidence, profile: profile,
                                                  event: plan.coachEvent(for: .now))
        let recorded = ScopedSleepGuidance.Request(plan: plan, evidence: evidence, profile: profile,
                                                   event: plan.coachEvent(for: selectedNap))
        XCTAssertEqual(missing.event?.id, plan.bedtime.id)
        XCTAssertEqual(recorded.event?.recordID, secondNap.id)
        XCTAssertNotEqual(missing.key, recorded.key)
        let agent = DefaultInsightAgent()
        guard case .guidance(let interpretation, _) = agent.scopedGuidance(for: missing) else {
            return XCTFail("The missing night needs local guidance.")
        }
        XCTAssertTrue(interpretation.contains(TimeFormat.minutes(125)))
        XCTAssertNotEqual(agent.scopedGuidance(for: missing), agent.scopedGuidance(for: recorded))

        let other = HomePlanPresentation(evidence: evidence, evaluation: evaluation, selectedDay: december(7, 0))
        XCTAssertNil(other.coachEvent(for: other.selection(selectedNap)))
        XCTAssertEqual(other.actions(for: other.defaultSelection), [.recordWake, .details(december(7, 0))])
        XCTAssertEqual(plan.selection(nil), .now)
    }

    func testPlannedBedtimeEmptyDayAndMorningWithoutNightStayDistinct() {
        let day = at(8, 0)
        let observedWake = wake(on: 8)
        let evidence = LearningEvidenceSnapshot(records: [SleepRecord(date: at(8, 13), duration: 65)], wakeRecords: [observedWake])
        let bedtime = HomePlanForecast.Estimate(time: at(8, 19), source: .ageGuidance)
        let routine = SleepRoutine(wakeHour: 7, bedHour: 19)
        let planned = HomePlanPresentation(evidence: evidence, evaluation: .init(now: at(8, 17), calendar: calendar, routine: routine),
                                           selectedDay: nil, forecast: .init(bedtime: bedtime, nextIsBedtime: true))
        XCTAssertEqual(planned.bedtime.state, .expected)
        XCTAssertFalse(planned.needsNightRecord)

        let evening = HomePlanPresentation(evidence: evidence, evaluation: .init(now: at(8, 21), calendar: calendar, routine: routine),
                                            selectedDay: nil, forecast: .init(bedtime: bedtime))
        XCTAssertEqual(evening.assessment.dayBoundary, .missingNight(day))
        XCTAssertNil(evening.domain)

        let empty = HomePlanPresentation(evidence: .init(records: [], wakeRecords: []),
                                         evaluation: .init(now: at(9, 0, 18), calendar: calendar, routine: routine), selectedDay: nil)
        XCTAssertTrue(empty.isEmpty)
        XCTAssertTrue(empty.isEmptyDay)
        XCTAssertEqual(empty.assessment.dayBoundary, .none)
        XCTAssertEqual(empty.defaultSelection, .event(empty.wake.id))
        XCTAssertEqual(empty.actions(for: empty.defaultSelection), [.recordWake, .addNap])
        XCTAssertEqual(empty.emptyDayRecordingAction(for: empty.wake), .recordWake)
        XCTAssertEqual(empty.emptyDayRecordingAction(for: empty.bedtime), .recordNight)
        XCTAssertEqual(empty.wake.state, .missing)
        XCTAssertEqual(empty.bedtime.state, .missing)
        XCTAssertNil(empty.domain)
        let morning = HomePlanPresentation(evidence: evidence,
            evaluation: .init(now: at(9, 7, 45), calendar: calendar, routine: routine), selectedDay: nil)
        XCTAssertEqual(morning.assessment.dayBoundary, .none)
        XCTAssertEqual(morning.actions(for: morning.defaultSelection), [.recordWake, .addNap])

        let nextWake = wake(on: 9, hour: 6)
        let observed = LearningEvidenceSnapshot(records: evidence.sleeps.map(\.record), wakeRecords: [observedWake, nextWake])
        let evaluation = SleepEvaluation(now: at(9, 6, 1), calendar: calendar, routine: routine)
        let current = HomePlanPresentation(evidence: observed, evaluation: evaluation, selectedDay: nil)
        XCTAssertEqual(current.day, at(9, 0))
        XCTAssertEqual(current.wake.recordID, nextWake.id)
        let previous = HomePlanPresentation(evidence: observed, evaluation: evaluation, selectedDay: day)
        XCTAssertEqual(previous.overview.followingWake, nextWake.wakeTime)
        XCTAssertTrue(previous.hasIncompleteNight)
        XCTAssertNil(previous.overview.nightMinutes)
        XCTAssertEqual(previous.actions(for: .event(previous.bedtime.id)), [.recordNight, .details(day)])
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
