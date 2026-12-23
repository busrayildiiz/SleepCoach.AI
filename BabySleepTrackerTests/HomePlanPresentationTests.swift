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

    func testAwakeArcAfterNoonNapAddsThreePMNapInChronologicalOrder() throws {
        let now = at(8, 16)
        let noon = SleepRecord(date: at(8, 12), duration: 60)
        let store = TestPrivateDataStore()
        let sleeps = SleepRecordPersistence(defaults: store)
        XCTAssertTrue(sleeps.save([noon]))
        XCTAssertTrue(DailyWakeRecordPersistence(defaults: store).save([wake(on: 8)]))
        func reload() -> HomePlanPresentation {
            let evidence = TrustedObservationAdapter(defaults: store).snapshot(calendar: calendar)
            return .init(evidence: evidence, evaluation: .init(now: now, calendar: calendar), selectedDay: nil)
        }
        let initial = reload()
        let layout = HomePlanArcLayout(plan: initial)
        XCTAssertTrue(layout.usesEventOrder)
        XCTAssertEqual(initial.awakeWindows.count, 2)
        let left = try XCTUnwrap(initial.awakeWindows.first)
        let right = try XCTUnwrap(initial.awakeWindows.last)
        let ribbon = try XCTUnwrap(layout.markers.first?.segment)
        XCTAssertEqual(layout.awakeRange(left), 0...ribbon.lowerBound)
        XCTAssertEqual(layout.awakeRange(right), ribbon.upperBound...1)
        XCTAssertEqual(right.start, at(8, 13))
        XCTAssertNil(right.nextSleep)
        XCTAssertEqual(initial.selection(.awake(right)), .awake(right))
        XCTAssertEqual(initial.actions(for: .awake(right)), [.addNapInWindow(right)])
        XCTAssertNil(initial.coachEvent(for: .awake(right)))

        var draft = SleepRecordingDraft(defaultDate: now, now: now, napWindow: right)
        XCTAssertEqual(draft.start, at(8, 15))
        XCTAssertEqual(draft.end, now)
        XCTAssertFalse(draft.isReadyToSubmit)
        draft.end = at(8, 15, 40)
        draft.confirmObservedNapTimes(now: now)
        var submission = RecordingSubmission()
        submission.submit(draft: draft, kind: .dayNap, now: now, save: {
            right.saveNap($0, using: sleeps, evaluation: initial.evaluation)
        }, dismiss: {})
        XCTAssertTrue(submission.isSubmitted)
        let saved = reload()
        XCTAssertEqual(saved.naps.map(\.start), [at(8, 12), at(8, 15)])
        XCTAssertEqual(saved.naps.map(\.number), [1, 2])
        XCTAssertEqual(saved.naps.first?.recordID, noon.id)
        XCTAssertEqual(saved.awakeWindows.map(\.start), [at(8, 7), at(8, 13), at(8, 15, 40)])
        XCTAssertEqual(saved.selection(.awake(right)), saved.defaultSelection)
    }

    func testAwakeArcCanStartANewLiveNapOnlyInTheCurrentWindow() throws {
        let now = at(8, 15)
        let first = SleepRecord(date: at(8, 12), duration: 60)
        let morning = wake(on: 8)
        let initial = plan(at: now, records: [first], wakes: [morning])
        let left = try XCTUnwrap(initial.awakeWindows.first)
        let right = try XCTUnwrap(initial.awakeWindows.last)
        XCTAssertFalse(left.allowsLiveStart(at(8, 10), now: now))
        XCTAssertFalse(right.allowsLiveStart(at(8, 15, 1), now: now))
        var draft = SleepRecordingDraft(defaultDate: now, now: now, napWindow: right)
        draft.isOngoing = true
        draft.start = now
        draft.confirmObservedNapTimes(now: now)
        let live = try XCTUnwrap(draft.record(kind: .dayNap, now: now))
        XCTAssertNil(live.observedEnd)
        let store = TestPrivateDataStore()
        let sleeps = SleepRecordPersistence(defaults: store)
        XCTAssertTrue(sleeps.save([first]))
        XCTAssertTrue(DailyWakeRecordPersistence(defaults: store).save([morning]))
        XCTAssertTrue(right.saveNap(live, using: sleeps, evaluation: initial.evaluation))
        let saved = plan(at: at(8, 15, 5), records: try XCTUnwrap(sleeps.load()), wakes: [morning])
        XCTAssertEqual(saved.liveNapNumber, 2)
        XCTAssertEqual(saved.naps.map(\.recordID), [first.id, live.id])
        XCTAssertEqual(saved.awakeWindows.last?.nextSleep, now)
        draft.isOngoing = false
        XCTAssertFalse(draft.hasConfirmedNapTimes)
    }

    func testAwakeArcInsertsBetweenExistingNapsAndRejectsCrossingBoundaries() throws {
        let now = at(8, 18)
        let first = SleepRecord(date: at(8, 10), duration: 45)
        let last = SleepRecord(date: at(8, 16), duration: 60)
        let original = plan(at: now, records: [last, first], wakes: [wake(on: 8)])
        let window = try XCTUnwrap(original.awakeWindows.first { $0.start == at(8, 10, 45) })
        XCTAssertEqual(window.nextSleep, at(8, 16))
        var draft = SleepRecordingDraft(defaultDate: now, now: now, napWindow: window)
        for (start, end) in [(at(8, 10, 44), at(8, 12)), (at(8, 15), at(8, 16, 1)),
                             (at(8, 17), now), (at(7, 12), at(7, 13))] {
            draft.start = start
            draft.end = end
            draft.confirmObservedNapTimes(now: now)
            XCTAssertNotNil(draft.validationMessage(now: now))
            XCTAssertNil(draft.record(kind: .dayNap, now: now))
        }
        draft.start = at(8, 13)
        draft.end = at(8, 14)
        draft.confirmObservedNapTimes(now: now)
        XCTAssertNil(draft.record(kind: .nightSleep, now: now))
        let added = try XCTUnwrap(draft.record(kind: .dayNap, now: now))
        let updated = plan(at: now, records: [last, first, added], wakes: [wake(on: 8)])
        XCTAssertEqual(updated.naps.map(\.recordID), [first.id, added.id, last.id])
        XCTAssertEqual(updated.naps.map(\.number), [1, 2, 3])
        XCTAssertTrue(window.contains(start: at(8, 10, 45), end: at(8, 16), now: now))
    }

    func testAwakeArcDoesNotUseForecastOrUnknownEndAsObservation() throws {
        let noon = SleepRecord(date: at(8, 12), duration: 60)
        let forecast = HomePlanForecast(bedtime: .init(time: at(8, 20), source: .ageGuidance))
        let current = plan(at: at(8, 13, 20), records: [noon], wakes: [wake(on: 8)], forecast: forecast)
        let window = try XCTUnwrap(current.awakeWindows.last)
        XCTAssertEqual(window.start, at(8, 13))
        XCTAssertEqual(window.end(at: current.now), at(8, 13, 20))
        let draft = SleepRecordingDraft(defaultDate: current.now, now: current.now, napWindow: window)
        XCTAssertEqual(draft.start, at(8, 13))
        XCTAssertFalse(window.contains(start: at(8, 13), end: at(8, 14), now: current.now))
        let later = plan(at: at(8, 15), records: [noon], wakes: [wake(on: 8)])
        XCTAssertEqual(later.selection(.awake(window)), .awake(window))
        let open = SleepRecord(date: at(8, 12), duration: 0, isOngoing: true)
        let ongoing = plan(at: at(8, 13), records: [open], wakes: [wake(on: 8)])
        XCTAssertEqual(ongoing.awakeWindows.map(\.nextSleep), [at(8, 12)])
        let historical = plan(at: at(9, 10), records: [noon], wakes: [wake(on: 8), wake(on: 9)], day: at(8, 0))
        XCTAssertEqual(historical.awakeWindows.map(\.nextSleep), [at(8, 12)])
        XCTAssertTrue(plan(at: at(8, 14), records: [], wakes: []).awakeWindows.isEmpty)
    }

    func testAwakeArcRejectsStaleWindowAfterAnotherNapIsSaved() throws {
        let store = TestPrivateDataStore()
        let sleeps = SleepRecordPersistence(defaults: store)
        let noon = SleepRecord(date: at(8, 12), duration: 60)
        let morning = wake(on: 8)
        let now = at(8, 16)
        let initial = plan(at: now, records: [noon], wakes: [morning])
        let window = try XCTUnwrap(initial.awakeWindows.last)
        var draft = SleepRecordingDraft(defaultDate: now, now: now, napWindow: window)
        draft.confirmObservedNapTimes(now: now)
        let proposed = try XCTUnwrap(draft.record(kind: .dayNap, now: now))
        let concurrent = SleepRecord(date: at(8, 14, 50), duration: 30)
        XCTAssertTrue(sleeps.save([noon, concurrent]))
        XCTAssertTrue(DailyWakeRecordPersistence(defaults: store).save([morning]))
        XCTAssertFalse(window.saveNap(proposed, using: sleeps, evaluation: initial.evaluation))
        XCTAssertEqual(sleeps.load()?.map(\.id), [noon.id, concurrent.id])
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

    private var updateFormat: HomeDateFormat {
        .init(calendar: calendar, locale: Locale(identifier: "en_US_POSIX"))
    }

    private func updateRow(_ change: HomePlanChange, includesDay: Bool = false) -> HomePlanChangePresentation {
        .init(change: change, format: updateFormat, includesDay: includesDay)
    }

    func testRecordUpdateNewNapHasNoInventedComparisonOrRepeatedDate() throws {
        let now = at(8, 14)
        let morning = wake(on: 8)
        let nap = SleepRecord(date: at(8, 12, 18), duration: 30)
        let before = plan(at: now, records: [], wakes: [morning])
        let after = plan(at: now, records: [nap], wakes: [morning])
        let change = try XCTUnwrap(HomePlanChange.changes(from: before, to: after).first { $0.field == .napStart })
        let row = updateRow(change)

        XCTAssertEqual(row.title, "Nap start")
        XCTAssertEqual(row.value, .init(current: "12:18"))
        XCTAssertNil(row.window)
        XCTAssertNil(row.source)
        XCTAssertFalse(row.isUnavailable)
        XCTAssertEqual(row.symbol, "bed.double")
    }

    func testRecordUpdateFormatsRealNightAndTotalComparisons() {
        let night = updateRow(.init(day: at(8, 0), field: .nightStart,
                                    before: .time(at(8, 20, 50)), after: .time(at(8, 20, 45))))
        let total = updateRow(.init(day: at(8, 0), field: .recordedSleep,
                                    before: .duration(448), after: .duration(453)))

        XCTAssertEqual(night.value, .init(previous: "20:50", current: "20:45"))
        XCTAssertEqual(total.value, .init(previous: "7h 28m", current: "7h 33m"))
        XCTAssertNotEqual(night.symbol, total.symbol)
    }

    func testRecordUpdateKeepsWindowOnlyEstimateChangeWithoutIdenticalTimeArrow() throws {
        let now = at(8, 12, 45)
        let nap = SleepRecord(date: at(8, 12, 18), duration: 0, isOngoing: true)
        let old = HomePlanForecast.Estimate(time: at(8, 20, 4), window: at(8, 19, 44)...at(8, 20, 24),
                                           source: .activityEstimate)
        let revised = HomePlanForecast.Estimate(time: old.time, window: at(8, 19, 54)...at(8, 20, 14),
                                               source: old.source)
        let before = plan(at: now, records: [nap], wakes: [wake(on: 8)], forecast: .init(nextNap: old))
        let after = plan(at: now, records: [nap], wakes: [wake(on: 8)], forecast: .init(nextNap: revised))
        let changes = HomePlanChange.changes(from: before, to: after)
        XCTAssertEqual(changes.map(\.field), [.nextNap])
        let row = updateRow(try XCTUnwrap(changes.first))

        XCTAssertEqual(row.title, "Next nap", "A late next-nap estimate must retain its domain meaning.")
        XCTAssertEqual(row.value, .init(current: "20:04"))
        XCTAssertEqual(row.window, .init(previous: "19:44–20:24", current: "19:54–20:14"))
        XCTAssertEqual(row.source, .init(current: "Based on age and the current sleep."))
        XCTAssertTrue(HomePlanChange.changes(from: after, to: after).isEmpty)
    }

    func testRecordUpdateKeepsSourceOnlyEstimateChangeSeparateFromTime() {
        let old = HomePlanForecast.Estimate(time: at(8, 19), source: .ageGuidance)
        let revised = HomePlanForecast.Estimate(time: old.time, source: .recordedEstimate)
        let row = updateRow(.init(day: at(8, 0), field: .bedtime,
                                   before: .estimate(old), after: .estimate(revised)))

        XCTAssertEqual(row.value, .init(current: "19:00"))
        XCTAssertNil(row.window)
        XCTAssertEqual(row.source, .init(previous: "Based on age guidance.",
                                         current: "Based on age and recorded sleep."))
    }

    func testRecordUpdateNewAndRemovedEstimateWindowsStayExplicit() {
        let estimate = HomePlanForecast.Estimate(time: at(8, 19), window: at(8, 18, 45)...at(8, 19, 15),
                                                source: .recordedEstimate)
        let new = updateRow(.init(day: at(8, 0), field: .bedtime, before: nil, after: .estimate(estimate)))
        XCTAssertEqual(new.value, .init(current: "19:00"))
        XCTAssertEqual(new.window, .init(current: "18:45–19:15"))
        XCTAssertNil(new.source?.previous)

        let noWindow = HomePlanForecast.Estimate(time: estimate.time, source: estimate.source)
        let revised = updateRow(.init(day: at(8, 0), field: .bedtime,
                                      before: .estimate(estimate), after: .estimate(noWindow)))
        XCTAssertNil(revised.value.previous)
        XCTAssertEqual(revised.window, .init(previous: "18:45–19:15", current: "Window unavailable"))

        let removed = updateRow(.init(day: at(8, 0), field: .bedtime,
                                      before: .estimate(estimate), after: .estimateUnavailable))
        XCTAssertEqual(removed.value, .init(current: "Estimate unavailable"))
        XCTAssertTrue(removed.isUnavailable)
        XCTAssertNil(removed.window)
        XCTAssertNil(removed.source)
    }

    func testRecordUpdateSeparatesUnknownTotalFromItsReasonWithoutZeroOrArrow() {
        let reasons: [SleepPlanningUnavailable?] = [.missing, .unresolved, .unresolvedBreak, .conflict, .incomplete, nil]
        for reason in reasons {
            let row = updateRow(.init(day: at(8, 0), field: .recordedSleep,
                                      before: .duration(60), after: .durationUnavailable(reason)))
            XCTAssertTrue(row.isUnavailable)
            XCTAssertNil(row.value.previous)
            XCTAssertNotEqual(row.value.current, "0m")
            XCTAssertFalse(row.explanation?.isEmpty ?? true)
            XCTAssertFalse(row.value.current.contains(" · "))
        }
        let overlap = updateRow(.init(day: at(8, 0), field: .recordedSleep, before: nil,
                                      after: .durationUnavailable(.conflict)))
        XCTAssertEqual(overlap.value.current, "Total unavailable")
        XCTAssertEqual(overlap.explanation, "Some sleep records overlap.")
    }

    func testRecordUpdateDatesAppearOnlyWhenNeededAndKeepCrossDayOwnership() {
        let nightChange = HomePlanChange(day: at(8, 0), field: .nightEnd, before: .time(at(9, 7, 20)),
                                        after: .time(at(9, 7, 35)))
        let wakeChange = HomePlanChange(day: at(9, 0), field: .morningWake, before: .time(at(9, 7, 20)),
                                       after: .time(at(9, 7, 35)))
        var update = HomePlanUpdate(id: UUID(), surface: .dayDetail, subject: .morningWake,
                                    days: [at(9, 0), at(9, 12)], calendar: calendar)
        update.result = .complete([wakeChange], guidanceNeedsRefresh: true)
        XCTAssertFalse(update.includesChangeDates, "Times on one owning day must not produce repeated row dates.")
        XCTAssertEqual(updateRow(wakeChange, includesDay: update.includesChangeDates).title, "Morning wake")

        update.result = .complete([nightChange, wakeChange], guidanceNeedsRefresh: true)
        XCTAssertTrue(update.includesChangeDates)
        let night = updateRow(nightChange, includesDay: update.includesChangeDates)
        let morning = updateRow(wakeChange, includesDay: update.includesChangeDates)
        XCTAssertEqual(night.title, "Night sleep end · \(updateFormat.day(at(8, 0)))")
        XCTAssertEqual(morning.title, "Morning wake · \(updateFormat.day(at(9, 0)))")
        XCTAssertEqual(night.value.current, "07:35 · \(updateFormat.day(at(9, 0)))")
        XCTAssertEqual(morning.value.current, "07:35")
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

    func testRecordedNapArcSurvivesAddingDeletingReloadingAndReaddingNight() throws {
        let day = at(8, 0)
        let now = at(8, 20, 21)
        let wake = DailyWakeRecord(day: day, wakeTime: at(8, 8, 30))
        let nap = SleepRecord(date: at(8, 12, 25), duration: 60, endDate: at(8, 13, 25))
        let store = TestPrivateDataStore()
        let sleeps = SleepRecordPersistence(defaults: store)
        let wakes = DailyWakeRecordPersistence(defaults: store)
        XCTAssertTrue(sleeps.save([nap]))
        XCTAssertTrue(wakes.save([wake]))

        func reload(forecast: HomePlanForecast = .init()) -> HomePlanPresentation {
            let evidence = TrustedObservationAdapter(defaults: store).snapshot(calendar: calendar)
            return .init(evidence: evidence, evaluation: .init(now: now, calendar: calendar),
                         selectedDay: nil, forecast: forecast)
        }

        func submitNight(from start: Date, through end: Date) throws -> (id: UUID, state: NightSleepCompletionResult.State) {
            var draft = SleepRecordingDraft(defaultDate: day, now: now, backfillCalendar: calendar)
            draft.start = start
            draft.end = end
            draft.confirmBackfilledNightTimes(now: now)
            var submission = RecordingSubmission()
            var outcome: (UUID, NightSleepCompletionResult.State)?
            submission.submit(draft: draft, kind: .nightSleep, now: now, save: { record in
                let result = BackfilledNightRecording(submitted: record, now: now, sleepPersistence: sleeps,
                                                       wakePersistence: wakes).execute(linkMorningWake: false)
                outcome = (record.id, result.state)
                return result.succeeded
            }, dismiss: {})
            return try XCTUnwrap(outcome)
        }

        func assertNap(in plan: HomePlanPresentation) throws -> ClosedRange<Double> {
            let layout = HomePlanArcLayout(plan: plan)
            XCTAssertEqual(layout.markers.count, 1)
            let marker = try XCTUnwrap(layout.markers.first)
            XCTAssertEqual(marker.event.recordID, nap.id)
            XCTAssertEqual(marker.event.number, 1)
            XCTAssertEqual(marker.event.start, nap.date)
            XCTAssertEqual(marker.event.end, nap.endDate)
            XCTAssertEqual(marker.event.minutes, 60)
            let segment = try XCTUnwrap(marker.segment)
            XCTAssertLessThan(segment.lowerBound, segment.upperBound)
            XCTAssertEqual(try XCTUnwrap(marker.center), (segment.lowerBound + segment.upperBound) / 2, accuracy: 0.001)
            let selection = HomePlanPresentation.Selection.event(marker.event.id)
            XCTAssertEqual(plan.actions(for: selection), [.editNap(nap.id), .details(day)])
            XCTAssertEqual(plan.coachEvent(for: selection)?.recordID, nap.id)
            return segment
        }

        func assertMissingNight(in plan: HomePlanPresentation) throws -> ClosedRange<Double> {
            XCTAssertFalse(plan.needsNightRecord, "Reproduce the ordinary awake plan without the special missing-night reminder.")
            XCTAssertEqual(plan.bedtime.state, .missing)
            XCTAssertNil(plan.bedtime.start)
            XCTAssertEqual(plan.recordingAction(forEndpoint: plan.bedtime), .recordNight)
            XCTAssertEqual(plan.actions(for: plan.defaultSelection), [.addNap, .recordNight])
            let layout = HomePlanArcLayout(plan: plan)
            XCTAssertNil(layout.domain)
            XCTAssertTrue(layout.usesEventOrder)
            XCTAssertEqual(try XCTUnwrap(layout.markers.first?.center), 0.5, accuracy: 0.001)
            return try assertNap(in: plan)
        }

        let initial = try assertMissingNight(in: reload())
        let firstNight = try submitNight(from: at(8, 19), through: at(8, 20))
        XCTAssertEqual(firstNight.state, .completed)
        let added = reload()
        XCTAssertEqual(added.bedtime.recordID, firstNight.id)
        XCTAssertEqual(added.actions(for: added.defaultSelection), [.details(day)])
        XCTAssertNil(added.recordingAction(forEndpoint: added.bedtime))
        XCTAssertEqual(HomePlanArcLayout(plan: added).domain, wake.wakeTime...at(8, 19))
        let scaled = try assertNap(in: added)
        XCTAssertEqual(scaled.lowerBound, 235.0 / 630, accuracy: 0.001)
        XCTAssertEqual(scaled.upperBound, 295.0 / 630, accuracy: 0.001)

        let duplicate = try submitNight(from: at(8, 17), through: at(8, 18))
        XCTAssertEqual(duplicate.state, .existingNight)
        XCTAssertEqual(sleeps.load()?.filter { $0.kind == .nightSleep }.map(\.id), [firstNight.id])

        XCTAssertTrue(sleeps.delete(ids: [firstNight.id]))
        XCTAssertEqual(SleepRecordPersistence(defaults: store).load()?.map(\.id), [nap.id])
        XCTAssertEqual(try assertMissingNight(in: reload()), initial)

        let estimate = HomePlanForecast.Estimate(time: at(8, 21), window: at(8, 21)...at(8, 21, 30), source: .ageGuidance)
        let estimated = reload(forecast: .init(bedtime: estimate))
        XCTAssertEqual(estimated.bedtime.state, .expected)
        XCTAssertEqual(estimated.bedtime.estimate, estimate)
        XCTAssertNil(estimated.bedtime.recordID)
        XCTAssertEqual(estimated.actions(for: estimated.defaultSelection), [.addNap, .recordNight])
        XCTAssertEqual(HomePlanArcLayout(plan: estimated).domain, wake.wakeTime...estimate.time)
        _ = try assertNap(in: estimated)

        let readded = try submitNight(from: at(8, 19), through: at(8, 20))
        XCTAssertEqual(readded.state, .completed)
        XCTAssertNotEqual(readded.id, firstNight.id)
        let restored = reload()
        XCTAssertEqual(restored.bedtime.recordID, readded.id)
        XCTAssertEqual(try assertNap(in: restored), scaled)
    }

    func testArcUsesEventOrderWhenBedtimeBoundaryWouldCutOffObservedSleep() throws {
        let morning = wake(on: 8)
        let earlierNight = SleepRecord(date: at(8, 12), duration: 60, kind: .nightSleep)
        let nap = SleepRecord(date: at(8, 14), duration: 60)
        let plan = plan(at: at(8, 17), records: [nap, earlierNight], wakes: [morning])
        XCTAssertEqual(plan.bedtime.state, .recorded)
        XCTAssertNotNil(plan.domain)
        let layout = HomePlanArcLayout(plan: plan)
        XCTAssertNil(layout.domain)
        XCTAssertTrue(layout.usesEventOrder)
        let marker = try XCTUnwrap(layout.markers.first)
        XCTAssertEqual(marker.event.recordID, nap.id)
        XCTAssertEqual(marker.event.end, at(8, 15))
        XCTAssertNotNil(marker.segment)
        XCTAssertEqual(try XCTUnwrap(marker.center), 0.5, accuracy: 0.001)
    }

    func testRoutineClockAloneDoesNotReplaceAddNapWithRecordNight() {
        let morning = wake(on: 8)
        let nap = SleepRecord(date: at(8, 18, 30), duration: 60)
        let evaluation = SleepEvaluation(now: at(8, 20), calendar: calendar, routine: .init(wakeHour: 7, bedHour: 19))
        let plan = HomePlanPresentation(evidence: .init(records: [nap], wakeRecords: [morning]),
                                        evaluation: evaluation, selectedDay: nil)
        XCTAssertFalse(plan.needsNightRecord)
        XCTAssertEqual(plan.actions(for: plan.defaultSelection), [.addNap, .recordNight])
        XCTAssertEqual(plan.recordingAction(forEndpoint: plan.bedtime), .recordNight)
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
        XCTAssertEqual(empty.recordingAction(forEndpoint: empty.wake), .recordWake)
        XCTAssertEqual(empty.recordingAction(forEndpoint: empty.bedtime), .recordNight)
        XCTAssertNil(empty.domain)
        XCTAssertNil(empty.overview.recordedMinutes)

        let overnight = plan(at: now, records: [night], wakes: [], day: at(7, 0))
        XCTAssertFalse(overnight.isEmptyHistoricalDay)
        XCTAssertEqual(overnight.bedtime.recordID, night.id)
        XCTAssertNil(overnight.recordingAction(forEndpoint: overnight.bedtime))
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
        XCTAssertNil(unreadable.recordingAction(forEndpoint: unreadable.wake))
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
        let layout = HomePlanArcLayout(plan: plan)
        XCTAssertTrue(layout.usesEventOrder)
        XCTAssertNil(layout.markers.first?.segment)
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
        let layout = HomePlanArcLayout(plan: plan)
        XCTAssertTrue(layout.usesEventOrder)
        XCTAssertEqual(layout.markers.map(\.event.recordID), [firstNap.id, secondNap.id])
        XCTAssertEqual(layout.markers.compactMap(\.segment).count, 2)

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

        let currentEstimate = HomePlanForecast.Estimate(time: at(8, 20, 50), window: at(8, 20, 50)...at(8, 21, 20),
                                                       source: .ageGuidance)
        let estimatedEvening = HomePlanPresentation(evidence: evidence, evaluation: evening.evaluation, selectedDay: nil,
                                                    forecast: .init(bedtime: currentEstimate))
        XCTAssertEqual(estimatedEvening.bedtime.state, .expected)
        XCTAssertEqual(estimatedEvening.bedtime.estimate, currentEstimate)
        XCTAssertEqual(HomePlanArcLayout(plan: estimatedEvening).domain, observedWake.wakeTime...currentEstimate.time)

        let empty = HomePlanPresentation(evidence: .init(records: [], wakeRecords: []),
                                         evaluation: .init(now: at(9, 0, 18), calendar: calendar, routine: routine), selectedDay: nil)
        XCTAssertTrue(empty.isEmpty)
        XCTAssertTrue(empty.isEmptyDay)
        XCTAssertEqual(empty.assessment.dayBoundary, .none)
        XCTAssertEqual(empty.defaultSelection, .event(empty.wake.id))
        XCTAssertEqual(empty.actions(for: empty.defaultSelection), [.recordWake, .addNap])
        XCTAssertEqual(empty.recordingAction(forEndpoint: empty.wake), .recordWake)
        XCTAssertEqual(empty.recordingAction(forEndpoint: empty.bedtime), .recordNight)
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

    func testRecordedNapCoachSummaryUsesSelectedTimesAndMeasuredNetSleep() throws {
        let start = at(8, 12, 25)
        let end = at(8, 13, 25)
        let nap = SleepRecord(date: start, duration: 60, endDate: end)
        let wake = wake(on: 8)
        let forecast = HomePlanForecast(bedtime: .init(time: at(8, 18, 55), source: .ageGuidance))
        let evaluation = SleepEvaluation(now: at(8, 15), calendar: calendar)
        let profile = ScopedSleepGuidance.Profile(TestPrivateDataStore())
        var evidence = LearningEvidenceSnapshot(records: [nap], wakeRecords: [wake])

        func summary() throws -> ScopedSleepGuidance.Summary {
            let plan = HomePlanPresentation(evidence: evidence, evaluation: evaluation, selectedDay: nil, forecast: forecast)
            let selected = try XCTUnwrap(plan.naps.first)
            return ScopedSleepGuidance.Request(plan: plan, evidence: evidence, profile: profile, event: selected).summary
        }

        let original = try summary()
        XCTAssertEqual(original.label, "Recorded nap")
        XCTAssertEqual(original.value, .interval(start, end))
        XCTAssertEqual(original.detail, "1h net sleep")
        XCTAssertNil(original.badge)

        evidence.sleeps[0] = .init(record: nap, source: .verifiedObservation)
        let awakeBreak = SleepRecord(date: at(8, 12, 40), duration: 10, kind: .break, parentNapID: nap.id)
        evidence.sleeps.append(.init(record: awakeBreak))
        let verified = try summary()
        XCTAssertEqual(verified.value, .interval(start, end))
        XCTAssertEqual(verified.detail, "50m net sleep")
        XCTAssertEqual(verified.badge, .verified)

        let openBreak = SleepRecord(date: awakeBreak.date, duration: 0, kind: .break, parentNapID: nap.id, isOngoing: true)
        evidence.sleeps[1] = .init(record: openBreak)
        let unresolved = try summary()
        XCTAssertEqual(unresolved.value, .interval(start, end))
        XCTAssertEqual(unresolved.detail, "Net sleep unavailable")
    }

    func testBedtimeCoachSummaryUsesCurrentEstimateAndItsActualSource() {
        let wake = wake(on: 8)
        let evidence = LearningEvidenceSnapshot(records: [], wakeRecords: [wake])
        let profile = ScopedSleepGuidance.Profile(TestPrivateDataStore())
        let start = at(8, 18, 55)
        let end = at(8, 19, 25)

        func summary(source: SleepPlanningSource, at now: Date) -> ScopedSleepGuidance.Summary {
            let forecast = HomePlanForecast(bedtime: .init(time: start, window: start...end, source: source))
            let plan = HomePlanPresentation(evidence: evidence, evaluation: .init(now: now, calendar: calendar),
                                            selectedDay: nil, forecast: forecast)
            return ScopedSleepGuidance.Request(plan: plan, evidence: evidence, profile: profile, event: plan.bedtime).summary
        }

        let ageBased = summary(source: .ageGuidance, at: at(8, 17))
        XCTAssertEqual(ageBased.label, "Suggested bedtime window")
        XCTAssertEqual(ageBased.value, .interval(start, end))
        XCTAssertEqual(ageBased.badge, .forecast(.ageGuidance))
        XCTAssertEqual(ageBased.basis, "Based on age guidance.")
        XCTAssertNil(ageBased.detail)

        let recordBased = summary(source: .recordedEstimate, at: at(8, 19))
        XCTAssertEqual(recordBased.value, .interval(start, end))
        XCTAssertEqual(recordBased.badge, .forecast(.recordedEstimate))
        XCTAssertEqual(recordBased.basis, "Based on age guidance and the recorded sleep or wake.")

        let expired = summary(source: .ageGuidance, at: at(8, 20))
        XCTAssertEqual(expired.value, .message("Estimate unavailable"))
        XCTAssertNil(expired.badge)
    }

    func testOngoingNightCoachUsesElapsedTimeAndEndGuidance() {
        let start = at(8, 19, 5)
        let night = SleepRecord(date: start, duration: 0, kind: .nightSleep, isOngoing: true)
        let wake = wake(on: 8)
        let evidence = LearningEvidenceSnapshot(records: [night], wakeRecords: [wake])
        let profile = ScopedSleepGuidance.Profile(TestPrivateDataStore())
        let evaluation = SleepEvaluation(now: at(8, 20, 31), calendar: calendar)
        let plan = HomePlanPresentation(evidence: evidence, evaluation: evaluation, selectedDay: nil)
        var active = plan.bedtime
        XCTAssertEqual(active.recordID, night.id)
        XCTAssertEqual(active.state, .active)
        active.estimate = .init(time: at(8, 21), source: .ageGuidance)

        let request = ScopedSleepGuidance.Request(plan: plan, evidence: evidence, profile: profile, event: active)
        XCTAssertNil(request.selectedEstimate)
        XCTAssertEqual(request.summary.label, "Night sleep started")
        XCTAssertEqual(request.summary.value, .time(start))
        XCTAssertEqual(request.summary.detail, "1h 26m elapsed since start")
        XCTAssertEqual(request.summary.badge, .inProgress)
        guard case .guidance(_, let nextStep) = DefaultInsightAgent().scopedGuidance(for: request) else {
            return XCTFail("Expected guidance for the ongoing night.")
        }
        XCTAssertTrue(nextStep.contains("record the end"))

        active.elapsed = nil
        let unconfirmedElapsed = ScopedSleepGuidance.Request(plan: plan, evidence: evidence, profile: profile, event: active)
        XCTAssertNil(unconfirmedElapsed.summary.detail)
        XCTAssertEqual(unconfirmedElapsed.summary.value, .time(start))
        XCTAssertEqual(unconfirmedElapsed.summary.badge, .inProgress)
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

extension HomePlanPresentationTests {
    func testPeriodCoachUsesItsOwnSummaryAndCacheScope() throws {
        let now = at(18, 12)
        let period = HistoryPeriod(now: now, calendar: calendar)
        let dates = period.seven(ending: at(16, 0))
        var evidence = LearningEvidenceSnapshot(sleeps: [], wakes: [])
        for day in 3...16 {
            evidence.wakes.append(.init(record: wake(on: day), source: .verifiedObservation))
            evidence.sleeps.append(.init(record: .init(date: at(day, 10), duration: day < 10 ? 60 : 30),
                                         source: .verifiedObservation))
            evidence.sleeps.append(.init(record: .init(date: at(day, 20), duration: 540, kind: .nightSleep),
                                         source: .verifiedObservation))
        }
        let accounting = SleepAccounting(records: evidence.sleeps.map(\.record), now: now, calendar: calendar)
        let days = dates.map { HistoryDay(day: $0, snapshot: evidence, accounting: accounting, activeID: nil) }
        let profile = ScopedSleepGuidance.Profile(TestPrivateDataStore())
        let comparison = try XCTUnwrap(HistoryComparison(kind: .week, days: days, evidence: evidence,
                                                         accounting: accounting, birthDate: profile.birthDate))
        let plan = HomePlanPresentation(evidence: evidence, evaluation: .init(now: now, calendar: calendar),
                                        selectedDay: dates.last)
        let week = ScopedSleepGuidance.Request(plan: plan, evidence: evidence, profile: profile, comparison: comparison)
        let day = ScopedSleepGuidance.Request(plan: plan, evidence: evidence, profile: profile)
        XCTAssertNotEqual(week.key, day.key)
        XCTAssertEqual(week.summary.value, .duration(570))
        XCTAssertNil(week.summary.badge)
        XCTAssertEqual(DefaultInsightAgent().scopedGuidance(for: week),
                       .guidance(interpretation: comparison.interpretation, nextStep: comparison.nextStep))
    }
}
