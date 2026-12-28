import XCTest
@testable import BabySleepTracker

@MainActor
final class AdaptiveSleepPlanningTests: XCTestCase {
    private let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 10800)!
        return value
    }()

    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: hour, minute: minute))!
    }

    private func setupPlan(_ store: any PrivateDataStore, wake: Date, age: Int = 16) throws -> SleepCoachOrchestrator {
        store.set(calendar.date(byAdding: .month, value: -age, to: at(0)), forKey: "babyBirthDate")
        let record = DailyWakeRecord(day: at(0), wakeTime: wake)
        store.set(try JSONEncoder().encode([record]), forKey: "dailyWakeRecords_v1")
        let coach = SleepCoachOrchestrator(calendar: calendar, defaults: store)
        coach.generate(now: at(9, 42), requestCoaching: false)
        return coach
    }

    func testMorningCorrectionCasesAndExactCutoff() throws {
        for (wake, nap) in [(at(7, 30), at(12, 45)), (at(8, 15), at(13, 30))] {
            let coach = try setupPlan(TestPrivateDataStore(), wake: wake)
            XCTAssertNil(coach.snapshot?.adaptivePlan)
            XCTAssertEqual(coach.homeForecast(at: at(9, 42), calendar: calendar).nextNap?.time, nap)
        }
        for wake in [at(8, 45), at(9)] {
            let coach = try setupPlan(TestPrivateDataStore(), wake: wake)
            let forecast = coach.homeForecast(at: at(9, 42), calendar: calendar)
            XCTAssertNil(forecast.nextNap)
            XCTAssertEqual(forecast.localPlan?.review?.reason, .projectedAfterCutoff)
            XCTAssertNotNil(forecast.localPlan?.message)
            coach.generate(now: at(14), requestCoaching: false)
            XCTAssertEqual(coach.localPlan?.review?.reason, .cutoffReached)
        }
    }

    func testActualNapAndOtherAgesExitReview() throws {
        let store = TestPrivateDataStore()
        let coach = try setupPlan(store, wake: at(9))
        for active in [true, false] {
            let nap = SleepRecord(date: at(12), duration: active ? 0 : 45, isOngoing: active, createdAt: at(12))
            store.set(try JSONEncoder().encode([nap]), forKey: "sleepRecords")
            coach.generate(now: at(14), requestCoaching: false)
            XCTAssertNil(coach.snapshot?.adaptivePlan)
            XCTAssertNil(coach.localPlan)
        }
        for age in [14, 19] {
            let other = try setupPlan(TestPrivateDataStore(), wake: at(9), age: age)
            other.generate(now: at(15), requestCoaching: false)
            XCTAssertNil(other.snapshot?.adaptivePlan)
        }
    }

    func testLocalAnswersChangeReviewWithoutChangingObservedTimesOrCloudPrompt() throws {
        let store = TestPrivateDataStore()
        let coach = try setupPlan(store, wake: at(9))
        let before = try XCTUnwrap(coach.snapshot?.adaptivePlan)
        var input = DailySleepCheckIn()
        input.set(.didNotSettle, for: .settling)
        input.set(.extraAllDay, for: .closeness)
        input.set(.movement, for: .practice)
        input.set(.moreFeeds, for: .feeding)
        input.set(.differentDay, for: .routine)
        let key = CheckInSession.storageKey(day: at(0), calendar: calendar)
        store.set(try JSONEncoder().encode(input), forKey: key)
        coach.generate(now: at(10), requestCoaching: false)
        XCTAssertTrue(coach.localPlan?.routineChanged == true)
        XCTAssertEqual(coach.localPlan?.checkInNote, input.guidance)
        XCTAssertFalse(try XCTUnwrap(coach.localPlan).needsNapRecord)
        input.set(.napEnded, for: .waking)
        input.set(.cutShort, for: .outcome)
        store.set(try JSONEncoder().encode(input), forKey: key)
        coach.generate(now: at(10), requestCoaching: false)
        XCTAssertTrue(coach.localPlan?.needsNapRecord == true)
        XCTAssertEqual(coach.snapshot?.adaptivePlan?.interpretationPrompt, before.interpretationPrompt)
        XCTAssertEqual(coach.snapshot?.evaluationWake, at(9))
        XCTAssertNil(store.data(forKey: "sleepRecords"))
        store.removeObject(forKey: key)
        coach.generate(now: at(10), requestCoaching: false)
        XCTAssertNil(coach.localPlan?.checkInNote)
        XCTAssertEqual(coach.snapshot?.adaptivePlan, before)
    }

    func testOtherDaysAndCorruptAnswersCannotInfluenceToday() throws {
        let store = TestPrivateDataStore()
        var input = DailySleepCheckIn()
        input.set(.wokeTired, for: .outcome)
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: at(0)))
        store.set(try JSONEncoder().encode(input), forKey: CheckInSession.storageKey(day: yesterday, calendar: calendar))
        let key = CheckInSession.storageKey(day: at(0), calendar: calendar)
        store.set(Data([0xff]), forKey: key)
        let coach = try setupPlan(store, wake: at(9))
        XCTAssertNil(coach.localPlan?.checkInNote)
        XCTAssertEqual(store.data(forKey: key), Data([0xff]))
    }

    func testReviewAppearsOnlyOnTodayAndPreviewIsOptIn() throws {
        let store = TestPrivateDataStore()
        let coach = try setupPlan(store, wake: at(9))
        let now = at(9, 42)
        let forecast = coach.homeForecast(at: now, calendar: calendar)
        let evidence = TrustedObservationAdapter(defaults: store).snapshot(calendar: calendar)
        let evaluation = SleepEvaluation(now: now, calendar: calendar)
        let today = HomePlanPresentation(evidence: evidence, evaluation: evaluation, selectedDay: nil, forecast: forecast)
        let context = try XCTUnwrap(today.forecast.localPlan)
        XCTAssertNotNil(context.message)
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: now))
        XCTAssertNil(HomePlanPresentation(evidence: evidence, evaluation: evaluation,
                                          selectedDay: yesterday, forecast: forecast).forecast.localPlan)
        #if DEBUG
        XCTAssertNil(context.reviewPreview(at: now, usualBedtime: at(20), calendar: calendar, environment: [:]))
        let preview = context.reviewPreview(at: now, usualBedtime: at(20), calendar: calendar, environment: [
            "ADAPTIVE_PLAN_PREVIEW": "1", "DRAFT_LATEST_START_MINUTE": "855", "DRAFT_EVENING_GAP_MINUTES": "315"
        ])
        XCTAssertTrue(try XCTUnwrap(preview).contains("30 min draft"))
        #endif
    }

    func testDraftOnlyAndRestrictedInterpretation() throws {
        let coach = try setupPlan(TestPrivateDataStore(), wake: at(9))
        let review = try XCTUnwrap(coach.snapshot?.adaptivePlan)
        XCTAssertEqual(review.projectedStart, at(14, 15))
        XCTAssertTrue(review.draftOptions(at: at(10), usualBedtime: at(20), latestStart: nil,
                                          minimumEveningMinutes: nil).isEmpty)
        // Synthetic boundaries for exercising the draft, not production defaults.
        XCTAssertEqual(review.draftOptions(at: at(10), usualBedtime: at(20), latestStart: at(14, 15),
                                           minimumEveningMinutes: 315), [.shortNap(minutes: 30), .earlyBedtime])
        XCTAssertEqual(review.draftOptions(at: at(10), usualBedtime: at(20), latestStart: at(14, 15),
                                           minimumEveningMinutes: 316), [.earlyBedtime])
        XCTAssertNil(review.interpretation(#"{"focus":"window","minutes":"90"}"#))
        XCTAssertNil(review.interpretation(#"{"focus":"sleep now"}"#))
        XCTAssertNotNil(review.interpretation(#"{"focus":"records"}"#))
    }

    func testWhyWakeCorrectionKeepsPreviousEstimateAndHidesPersonalData() throws {
        let store = TestPrivateDataStore()
        let coach = try setupPlan(store, wake: at(8, 15))
        XCTAssertFalse(try XCTUnwrap(coach.planExplanation).hasChanges)
        let wake = DailyWakeRecord(day: at(0), wakeTime: at(9))
        store.set(try JSONEncoder().encode([wake]), forKey: "dailyWakeRecords_v1")
        coach.generate(now: at(9, 42), requestCoaching: false)
        let plan = try XCTUnwrap(coach.planExplanation)
        XCTAssertEqual(plan.previous?.nap, at(13, 30))
        XCTAssertEqual(plan.timing.rule, .lateEstimate)
        XCTAssertNil(plan.timing.nap)
        XCTAssertTrue(plan.recordLines.contains("Morning wake · 08:15 → 09:00"))
        let rules = plan.ruleLines.joined()
        for token in ["13:30", "14:15", "14:00", "5h 15m"] { XCTAssertTrue(rules.contains(token)) }
        let narrative = PlanNarrative(plan)
        XCTAssertFalse(narrative.prompt.contains("09:00"))
        XCTAssertFalse(narrative.prompt.contains("08:15"))
        let reply = try JSONEncoder().encode(["observation": narrative.observation[0], "result": narrative.result[1]])
        let message = try XCTUnwrap(narrative.render(String(decoding: reply, as: UTF8.self)))
        for token in ["08:15", "09:00", "14:15", "14:00"] { XCTAssertTrue(message.contains(token)) }
        XCTAssertNil(narrative.render(#"{"observation":"Wake at 10:00","result":"Move bedtime"}"#))
        coach.generate(now: at(9, 43), requestCoaching: false)
        XCTAssertEqual(coach.planExplanation, plan)
        store.generationToken = UUID()
        coach.generate(now: at(9, 44), requestCoaching: false)
        XCTAssertNil(coach.planExplanation?.previous)
        coach.generate(now: at(0).addingTimeInterval(86400), requestCoaching: false)
        XCTAssertNil(coach.planExplanation?.previous)
    }

    func testWhyAnswerEffectsRespectCombinedAndSuppressedRules() throws {
        let store = TestPrivateDataStore()
        let coach = try setupPlan(store, wake: at(9))
        let original = try XCTUnwrap(coach.planExplanation)
        let key = CheckInSession.storageKey(day: at(0), calendar: calendar)
        var input = DailySleepCheckIn()
        input.set(.difficult, for: .settling)
        input.set(.extraAllDay, for: .closeness)
        input.set(.movement, for: .practice)
        input.set(.sameFeeds, for: .feeding)
        input.set(.differentDay, for: .routine)
        store.set(try JSONEncoder().encode(input), forKey: key)
        coach.generate(now: at(10), requestCoaching: false)
        let plan = try XCTUnwrap(coach.planExplanation)
        XCTAssertEqual(plan.timing, original.timing)
        XCTAssertEqual(plan.changedQuestions.count, 5)
        XCTAssertEqual(plan.answerGroups.count, 3)
        XCTAssertEqual(plan.answerGroups.first?.items.count, 3)
        let narrative = PlanNarrative(plan)
        let reply = try JSONEncoder().encode(["observation": narrative.observation[0], "result": narrative.result[0]])
        let message = try XCTUnwrap(narrative.render(String(decoding: reply, as: UTF8.self)))
        XCTAssertTrue(message.contains("Daily routine"))
        XCTAssertFalse(message.contains("Feeding frequency"))
        XCTAssertEqual(PlanNarrative(plan).prompt, PlanNarrative(original).prompt)
        for question in [DailySleepCheckIn.Question.closeness, .practice, .settling] {
            let item = try XCTUnwrap(plan.answers.first { $0.question == question })
            XCTAssertTrue(item.effects.joined().contains("practiced new skills"))
        }
        XCTAssertEqual(plan.answers.first { $0.question == .feeding }?.effects, [])
        input.set(.wokeTired, for: .outcome)
        input.set(.napEnded, for: .waking)
        store.set(try JSONEncoder().encode(input), forKey: key)
        coach.generate(now: at(13, 50), requestCoaching: false)
        let missing = try XCTUnwrap(coach.planExplanation)
        XCTAssertEqual(missing.answers.count, 7)
        XCTAssertEqual(missing.answers.filter { !$0.effects.isEmpty }.map(\.question), [.waking, .outcome])
        let nap = SleepRecord(date: at(13), duration: 45, createdAt: at(13, 45))
        store.set(try JSONEncoder().encode([nap]), forKey: "sleepRecords")
        coach.generate(now: at(13, 50), requestCoaching: false)
        let recorded = try XCTUnwrap(coach.planExplanation)
        XCTAssertTrue(recorded.recordLines.contains("Nap · 13:00–13:45"))
        XCTAssertTrue(recorded.ruleLines.joined().contains("19:15–19:45"))
        XCTAssertTrue(recorded.answers.last?.effects.joined().contains("45 minutes") == true)
        store.removeObject(forKey: key)
        coach.generate(now: at(13, 51), requestCoaching: false)
        XCTAssertEqual(coach.planExplanation?.answers, [])
    }

    func testOptionalSettlingLiveManualLegacyAndStaleEdits() throws {
        var draft = SleepRecordingDraft(defaultDate: at(13), now: at(14))
        XCTAssertNil(draft.settling)
        XCTAssertFalse(draft.fellAsleep(started: at(13, 55), at: at(13, 30)))
        XCTAssertTrue(draft.fellAsleep(started: at(13, 30), at: at(13, 55)))
        let live = try XCTUnwrap(draft.record(kind: .dayNap, now: at(14)))
        XCTAssertTrue(live.isOngoing)
        XCTAssertEqual(live.date, at(13, 55))
        XCTAssertEqual(live.settling?.minutes(before: live.date), 25)
        var finish = SleepRecordingDraft(defaultDate: live.date, editing: live, now: at(15))
        finish.prepareForEnding(at: at(14, 40))
        let nap = try XCTUnwrap(finish.record(kind: .dayNap, editing: live, now: at(15)))
        XCTAssertEqual(nap.duration, 45)
        XCTAssertEqual(nap.settling, live.settling)
        let store = TestPrivateDataStore()
        let persistence = SleepRecordPersistence(defaults: store)
        store.set(try JSONEncoder().encode([nap]), forKey: "sleepRecords")
        var edit = SleepRecordingDraft(defaultDate: nap.date, editing: nap, now: at(15))
        edit.settling = .manual(minutes: 0)
        let saved = try XCTUnwrap(edit.record(kind: .dayNap, editing: nap, now: at(15)))
        XCTAssertTrue(persistence.saveRecording(saved, now: at(15)))
        XCTAssertEqual(persistence.load()?.first?.settling, .manual(minutes: 0))
        edit.settling = .manual(minutes: 12)
        XCTAssertFalse(persistence.saveRecording(try XCTUnwrap(edit.record(kind: .dayNap, editing: nap, now: at(15))), now: at(15)))
        edit.settling = .manual(minutes: -1)
        XCTAssertNil(edit.record(kind: .dayNap, editing: nap, now: at(15)))
        let old = SleepRecord(date: at(13), duration: 60)
        let decoded = try JSONDecoder().decode(SleepRecord.self, from: JSONEncoder().encode(old))
        XCTAssertNil(decoded.settling)
        let clock = SettlingClock(kind: .nightSleep, started: at(20))
        store.set(try JSONEncoder().encode(clock), forKey: SettlingClock.key)
        XCTAssertEqual(try SettlingClock.read(store), clock)
    }

    func testLearningMatchesOnlyPreAttemptPlanAndRecomputesAfterDeletion() throws {
        let store = ArchiveStore()
        let coach = try setupPlan(store, wake: at(8, 15))
        let nap = SleepRecord(date: at(13, 55), duration: 45, createdAt: at(14, 50),
                              settling: .manual(minutes: 25))
        let pause = SleepRecord(date: at(14, 10), duration: 5, kind: .break, parentNapID: nap.id)
        coach.generate(now: at(14, 1), requestCoaching: false)
        store.set(try JSONEncoder().encode([nap, pause]), forKey: "sleepRecords")
        coach.generate(now: at(15), requestCoaching: false)
        let report = coach.learning
        let outcome = try XCTUnwrap(report.outcomes.first)
        XCTAssertEqual(outcome.match?.target, at(13, 30))
        XCTAssertEqual(outcome.match?.attempt, at(13, 30))
        XCTAssertEqual(outcome.match?.offsetMinutes, 25)
        XCTAssertEqual(outcome.match?.inWindow, false)
        XCTAssertEqual(outcome.settlingMinutes, 25)
        XCTAssertEqual(outcome.netMinutes, 40)
        XCTAssertEqual(report.summaries.first?.averageAwake, 340)
        XCTAssertEqual(report.summaries.first?.measured, [25])
        XCTAssertNil(report.summaries.first?.comparison)
        let frozen = coach.snapshot?.night.optimalBedtimeStart
        let revised = SleepRecord(id: nap.id, date: nap.date, duration: 45, createdAt: at(14, 50))
        store.set(try JSONEncoder().encode([revised, pause]), forKey: "sleepRecords")
        coach.generate(now: at(15), requestCoaching: false)
        XCTAssertNil(coach.learning.summaries.first?.averageSettling)
        XCTAssertEqual(coach.snapshot?.night.optimalBedtimeStart, frozen)
        store.removeObject(forKey: "sleepRecords")
        coach.generate(now: at(15), requestCoaching: false)
        XCTAssertTrue(coach.learning.outcomes.isEmpty)
    }

    func testLearningExcludesConflictsUnfinishedAndHiddenForecasts() throws {
        let store = ArchiveStore()
        let coach = try setupPlan(store, wake: at(9))
        let nap = SleepRecord(date: at(14, 15), duration: 45, createdAt: at(15))
        let overlap = SleepRecord(date: at(14, 20), duration: 5)
        let ongoing = SleepRecord(date: at(16), duration: 0, isOngoing: true)
        store.set(try JSONEncoder().encode([nap, overlap, ongoing]), forKey: "sleepRecords")
        coach.generate(now: at(16, 10), requestCoaching: false)
        XCTAssertTrue(coach.learning.outcomes.isEmpty)
        store.set(try JSONEncoder().encode([nap]), forKey: "sleepRecords")
        coach.generate(now: at(16, 11), requestCoaching: false)
        XCTAssertEqual(coach.learning.outcomes.count, 1)
        XCTAssertNil(coach.learning.outcomes.first?.match)
    }

    func testNightWindowSurvivesMorningCompletionAndKeepsSleepDay() throws {
        let store = ArchiveStore()
        let coach = try setupPlan(store, wake: at(8, 15))
        let nap = SleepRecord(date: at(13, 30), duration: 60, createdAt: at(13, 30))
        store.set(try JSONEncoder().encode([nap]), forKey: "sleepRecords")
        coach.generate(now: at(15), requestCoaching: false)
        let target = try XCTUnwrap(coach.planExplanation?.timing.bedtime)
        let onset = target.addingTimeInterval(10 * 60)
        let night = SleepRecord(date: onset, duration: 0, kind: .nightSleep, isOngoing: true,
                                createdAt: onset, settling: .live(started: target))
        let morning = at(7).addingTimeInterval(86400)
        let wake = DailyWakeRecord(day: at(0).addingTimeInterval(86400), wakeTime: morning)
        let completed = ObservationCompletionPending(version: 3, originalNight: night, wake: wake,
            originalWakeContent: nil, originalWakeRevision: nil).night
        XCTAssertEqual(completed.settling, night.settling)
        store.set(try JSONEncoder().encode([nap, completed]), forKey: "sleepRecords")
        coach.generate(now: morning, requestCoaching: false)
        let outcome = try XCTUnwrap(coach.learning.outcomes.last)
        XCTAssertEqual(outcome.kind, .nightSleep)
        XCTAssertEqual(outcome.match?.target, target)
        XCTAssertEqual(outcome.match?.inWindow, true)
        XCTAssertEqual(outcome.settlingMinutes, 10)
        XCTAssertEqual(coach.learning.summaries.count, 2)
    }

    func testRevisedPlanWinsAndLateEntryCannotCreateRetroactiveRecommendation() throws {
        let store = ArchiveStore()
        let coach = try setupPlan(store, wake: at(8, 15))
        let wake = DailyWakeRecord(day: at(0), wakeTime: at(7, 30))
        store.set(try JSONEncoder().encode([wake]), forKey: "dailyWakeRecords_v1")
        coach.generate(now: at(10), requestCoaching: false)
        let nap = SleepRecord(date: at(13), duration: 60, createdAt: at(14), settling: .manual(minutes: 15))
        store.set(try JSONEncoder().encode([nap]), forKey: "sleepRecords")
        coach.generate(now: at(14), requestCoaching: false)
        XCTAssertEqual(coach.learning.outcomes.first?.match?.target, at(12, 45))
        let early = SleepRecord(date: at(9), duration: 25, createdAt: at(14))
        store.set(try JSONEncoder().encode([early]), forKey: "sleepRecords")
        coach.generate(now: at(14), requestCoaching: false)
        XCTAssertNil(coach.learning.outcomes.first?.match)
    }

    func testComparisonUsesMatchedSessionsWithMeasuredLatencyOnly() throws {
        func sample(_ latency: Int?, changed: Bool = false) -> SleepLearning.Outcome {
            let match = SleepLearning.Match(entryID: UUID(), issued: at(9), target: at(13), window: nil,
                                            onset: at(13, 15), attempt: nil)
            return .init(id: UUID(), kind: .dayNap, onset: at(13, 15), netMinutes: 60,
                         recordedBreaks: 0, settlingMinutes: latency, awakeMinutes: 300, match: match,
                         routineChanged: changed)
        }
        let samples = [sample(22), sample(nil), sample(2, changed: true), sample(11)]
        let summary = SleepLearning.Summary(kind: .dayNap, samples: samples)
        XCTAssertTrue(try XCTUnwrap(summary.comparison).contains("22 → 11 min"))
        XCTAssertEqual(summary.measured.count, 3)
        XCTAssertTrue(summary.windows.isEmpty)
    }

    func testOptionalAttemptReasonRoundTripAndCoachContext() throws {
        let store = ArchiveStore()
        let coach = try setupPlan(store, wake: at(8, 15))
        let birth = try XCTUnwrap(PlanHistory.birthDate(in: store))
        let originalPlan = try XCTUnwrap(coach.planExplanation)
        let originalPrompt = PlanNarrative(originalPlan).prompt
        let key = AwakeAttempt.key(birth)
        let old = AwakeAttempt(kind: .dayNap, start: at(10), end: at(10, 15))
        let data = try JSONEncoder().encode([old])
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("reason"))
        store.set(data, forKey: key)
        XCTAssertNil(try AwakeAttempt.read(store, birth: birth).first?.reason)
        for reason in AwakeAttempt.Reason.allCases {
            let item = AwakeAttempt(kind: .dayNap, start: at(10), end: at(10, 15), reason: reason)
            store.set(try JSONEncoder().encode([item]), forKey: key)
            coach.generate(now: at(10, 20), requestCoaching: false)
            XCTAssertEqual(try AwakeAttempt.read(store, birth: birth), [item])
            let text = try XCTUnwrap(coach.learning.attemptNote(for: .dayNap))
            XCTAssertTrue(text.contains(reason.coachContext))
            XCTAssertNil(coach.learning.attemptNote(for: .nightSleep))
            let plan = try XCTUnwrap(coach.planExplanation)
            XCTAssertEqual(plan.timing, originalPlan.timing)
            XCTAssertEqual(PlanNarrative(plan).prompt, originalPrompt)
            XCTAssertNil(store.object(forKey: "sleepRecords"))
        }
    }

    func testAbandonedAttemptAndRetryHaveSeparateDurations() throws {
        let store = ArchiveStore()
        let coach = try setupPlan(store, wake: at(8, 15))
        let birth = try XCTUnwrap(PlanHistory.birthDate(in: store))
        let first = AwakeAttempt(kind: .dayNap, start: at(13, 30), end: at(14))
        store.set(try JSONEncoder().encode([first]), forKey: AwakeAttempt.key(birth))
        coach.generate(now: at(14), requestCoaching: false)
        XCTAssertTrue(coach.learning.outcomes.isEmpty)
        XCTAssertEqual(coach.learning.attempts.count, 1)
        XCTAssertNil(coach.learning.attempts.first?.retryStart)
        XCTAssertNil(store.object(forKey: "sleepRecords"))
        XCTAssertNotNil(coach.learning.attemptNote(for: .dayNap))
        let retry = SleepRecord(date: at(15), duration: 40, createdAt: at(15),
                                settling: .live(started: at(14, 45)))
        store.set(try JSONEncoder().encode([retry]), forKey: "sleepRecords")
        coach.generate(now: at(16), requestCoaching: false)
        let review = try XCTUnwrap(coach.learning.attempts.first)
        XCTAssertEqual(review.retryStart, at(14, 45))
        XCTAssertEqual(review.attempt.durationLabel, "30 min")
        XCTAssertTrue(try XCTUnwrap(review.retryNote).contains("45 min pause"))
        XCTAssertEqual(coach.learning.summaries.first?.measured, [15])
        XCTAssertEqual(coach.learning.outcomes.first?.followsAwakeAttempt, true)
        XCTAssertEqual(coach.learning.outcomes.first?.netMinutes, 40)
        XCTAssertNil(coach.learning.attemptNote(for: .nightSleep))
        store.removeObject(forKey: "sleepRecords")
        coach.generate(now: at(16), requestCoaching: false)
        XCTAssertNil(coach.learning.attempts.first?.retryNote)
    }

    func testOnlyLatestAttemptMatchesManualRetryAndAmbiguityIsExcluded() throws {
        let store = ArchiveStore()
        let birth = at(0).addingTimeInterval(-86400)
        let a = AwakeAttempt(kind: .dayNap, start: at(12), end: at(12, 15))
        let b = AwakeAttempt(kind: .dayNap, start: at(13), end: at(13, 10))
        store.set(try JSONEncoder().encode([b, a]), forKey: AwakeAttempt.key(birth))
        func report(_ records: [SleepRecord]) -> SleepLearning {
            SleepLearning.recent(records: records, wakes: [], now: at(18), calendar: calendar,
                                 birth: birth, store: store, selectedDay: at(0))
        }
        let nap = SleepRecord(date: at(14), duration: 60, settling: .manual(minutes: 15))
        XCTAssertEqual(report([nap]).attempts.map(\.retryStart), [nil, at(13, 45)])
        let untimed = SleepRecord(date: at(14), duration: 60)
        XCTAssertNil(report([untimed]).attempts.last?.retryStart)
        let night = SleepRecord(date: at(14), duration: 60, kind: .nightSleep, settling: .manual(minutes: 15))
        XCTAssertNil(report([night]).attempts.last?.retryStart)
        let conflict = SleepRecord(date: at(14), duration: 45, settling: .manual(minutes: 60))
        XCTAssertTrue(report([conflict]).attempts.last?.conflict == true)
        XCTAssertNil(report([conflict]).outcomes.first?.settlingMinutes)
        XCTAssertNil(report([conflict]).attempts.first?.retryStart)
        XCTAssertTrue(SleepLearning.recent(records: [], wakes: [], now: at(18), calendar: calendar,
                                            birth: at(0), store: store).attempts.isEmpty)
    }

    func testAttemptValidationAndUnreadableJournal() throws {
        let birth = at(0)
        let first = AwakeAttempt(kind: .dayNap, start: at(13), end: at(13, 20))
        XCTAssertTrue(first.canAdd(to: [], records: [], now: at(14), birth: birth))
        XCTAssertFalse(first.canAdd(to: [first], records: [], now: at(14), birth: birth))
        XCTAssertFalse(first.canAdd(to: [], records: [], now: at(13), birth: birth))
        let overlapping = SleepRecord(date: at(13, 30), duration: 30, settling: .manual(minutes: 15))
        XCTAssertFalse(first.canAdd(to: [], records: [overlapping], now: at(14), birth: birth))
        let store = ArchiveStore()
        store.set(Data([42]), forKey: AwakeAttempt.key(birth))
        XCTAssertThrowsError(try AwakeAttempt.read(store, birth: birth))
        XCTAssertTrue(SleepLearning.recent(records: [], wakes: [], now: at(18), calendar: calendar,
                                            birth: birth, store: store).unavailable)
    }

    func testHistoryRestoresComparisonWithoutDuplicatingRefreshes() throws {
        let store = ArchiveStore()
        let coach = try setupPlan(store, wake: at(8, 15))
        let birth = try XCTUnwrap(PlanHistory.birthDate(in: store))
        func entries() throws -> [PlanHistory.Entry] {
            try PlanHistory.load(day: at(0), calendar: calendar, birthDate: birth, store: store).entries
        }
        store.set(try JSONEncoder().encode([DailyWakeRecord(day: at(0), wakeTime: at(9))]), forKey: "dailyWakeRecords_v1")
        store.set(Data(), forKey: StandaloneWakePending.key)
        coach.generate(now: at(9, 43), requestCoaching: false)
        XCTAssertEqual(store.writes, 1)
        store.removeObject(forKey: StandaloneWakePending.key)
        coach.generate(now: at(9, 43), requestCoaching: false)
        store.generationToken = UUID()
        let reopened = SleepCoachOrchestrator(calendar: calendar, defaults: store)
        reopened.generate(now: at(9, 44), requestCoaching: false)
        let restored = try XCTUnwrap(reopened.planExplanation)
        XCTAssertEqual(restored.previous?.nap, at(13, 30))
        XCTAssertEqual(restored.timing.projectedNap, at(14, 15))
        XCTAssertTrue(restored.ruleLines.joined().contains("I removed"))
        XCTAssertTrue(PlanNarrative(restored).result.allSatisfy { $0.contains("I removed") })
        XCTAssertEqual(store.writes, 2)
        XCTAssertEqual(try entries().last?.date, at(9, 43))
        store.set(try JSONEncoder().encode([DailyWakeRecord(day: at(0), wakeTime: at(7, 30))]), forKey: "dailyWakeRecords_v1")
        reopened.generate(now: at(9, 45), requestCoaching: false)
        let tomorrow = at(9).addingTimeInterval(86400)
        reopened.generate(now: tomorrow, requestCoaching: false)
        XCTAssertNil(reopened.planExplanation?.previous)
        XCTAssertEqual(try entries().map { $0.plan.timing.nap }, [at(13, 30), nil, at(12, 45)])
        XCTAssertEqual(try entries()[1].rules, restored.ruleLines)
        XCTAssertTrue(try PlanHistory.load(day: at(0), calendar: calendar, birthDate: at(0), store: store).entries.isEmpty)
    }

    func testHistoryCheckInClearingAndUnreadableArchive() throws {
        let store = ArchiveStore()
        let coach = try setupPlan(store, wake: at(8))
        let birth = try XCTUnwrap(PlanHistory.birthDate(in: store))
        let key = PlanHistory.key(day: at(0), calendar: calendar, birthDate: birth)
        var draft = DailySleepCheckIn()
        draft.set(.didNotSettle, for: .settling)
        store.set(try JSONEncoder().encode(draft), forKey: CheckInSession.storageKey(day: at(0), calendar: calendar))
        coach.generate(now: at(9, 43), requestCoaching: false)
        let history = try PlanHistory.load(day: at(0), calendar: calendar, birthDate: birth, store: store)
        XCTAssertEqual(history.entries.last?.plan.changedQuestions, [.settling])
        XCTAssertEqual(history.entries.last?.plan.answers.first?.answer, .didNotSettle)
        let cleared = try PlanHistory.clearingAnswers(day: at(0), calendar: calendar, store: store)
        let clean = try JSONDecoder().decode(PlanHistory.self, from: XCTUnwrap(cleared[key] as? Data))
        XCTAssertEqual(clean.entries.count, 1)
        XCTAssertTrue(clean.entries.allSatisfy { $0.plan.answers.isEmpty })
        store.set(Data([42]), forKey: key)
        coach.generate(now: at(14), requestCoaching: false)
        XCTAssertEqual(store.data(forKey: key), Data([42]))
        XCTAssertThrowsError(try PlanHistory.load(day: at(0), calendar: calendar, birthDate: birth, store: store))
    }
}

private final class ArchiveStore: PlanHistoryStore {
    let memory = TestPrivateDataStore()
    var generationToken: UUID? = UUID()
    var writes = 0
    func object(forKey key: String) -> Any? { memory.object(forKey: key) }
    func set(_ value: Any?, forKey key: String) { memory.set(value, forKey: key) }
    func removeObject(forKey key: String) { memory.removeObject(forKey: key) }
    func saveHistory(_ data: Data, key: String, generation: UUID?) throws {
        guard generation == generationToken else { throw SecureStorageFailure.staleOperation }
        writes += 1
        set(data, forKey: key)
    }
}
