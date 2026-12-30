import Foundation
import XCTest
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
@testable import BabySleepTracker

final class SecureDataStoreTests: XCTestCase {
    private func makeStore(_ files: VaultTestFiles = VaultTestFiles(), _ keys: VaultTestKeys = VaultTestKeys(),
                           defaults: UserDefaults? = nil) -> SecureDataStore {
        SecureDataStore(files: files, keys: keys, legacyDefaults: defaults)
    }

    @MainActor func testMigrationPreviewRequiresLocalRequestAndPreservesIdentityAcrossLaunches() throws {
        let files = VaultTestFiles()
        let keys = VaultTestKeys()
        let store = makeStore(files, keys)
        let now = Date(timeIntervalSince1970: 1_800_057_600)
        let sleeps = try JSONEncoder().encode([SleepRecord(date: now, duration: 30, createdAt: now)])
        let wakes = try JSONEncoder().encode([DailyWakeRecord(day: now, wakeTime: now)])
        try store.write(["profileSetupComplete_v1": true, "sleepRecords": sleeps, "dailyWakeRecords_v1": wakes])
        let before = files.replacements
        XCTAssertNil(try store.prepareCloudMigration(.disabled))
        XCTAssertEqual(files.replacements, before)
        let request = CloudMigrationPreview.Request.reviewLocally(generation: store.generation)
        let first = try XCTUnwrap(store.prepareCloudMigration(request))
        XCTAssertEqual(first.sleepRecordCount, 1)
        XCTAssertEqual(first.morningWakeCount, 1)
        let next = makeStore(files, keys)
        XCTAssertThrowsError(try next.prepareCloudMigration(request))
        XCTAssertEqual(try next.prepareCloudMigration(.reviewLocally(generation: next.generation)), first)
        XCTAssertEqual(files.replacements, before + 1)
        XCTAssertEqual(next.data(forKey: "sleepRecords"), sleeps)
        XCTAssertEqual(next.data(forKey: "dailyWakeRecords_v1"), wakes)
        try next.eraseAll()
        XCTAssertThrowsError(try next.prepareCloudMigration(.reviewLocally(generation: next.generation)))
        try next.write(["profileSetupComplete_v1": true])
        let fresh = try XCTUnwrap(next.prepareCloudMigration(.reviewLocally(generation: next.generation)))
        XCTAssertNotEqual(fresh.profileID, first.profileID)
        XCTAssertEqual(fresh.sleepRecordCount, 0)
    }

    @MainActor func testLocalReviewSeparatesBreaksWithoutGrantingTransferOrChangingRecords() throws {
        let store = makeStore()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let night = SleepRecord(date: start, duration: 480, kind: .nightSleep, createdAt: start)
        let pause = SleepRecord(date: start.addingTimeInterval(3600), duration: 10, kind: .break,
                                parentNapID: night.id, createdAt: start)
        let nap = SleepRecord(date: start.addingTimeInterval(36000), duration: 40, createdAt: start)
        let sleeps = try JSONEncoder().encode([night, pause, nap])
        let wakes = try JSONEncoder().encode([DailyWakeRecord(day: start, wakeTime: start.addingTimeInterval(28800))])
        try store.write(["profileSetupComplete_v1": true, "sleepRecords": sleeps, "dailyWakeRecords_v1": wakes])
        let preview = try XCTUnwrap(store.prepareCloudMigration(.reviewLocally(generation: store.generation)))
        XCTAssertEqual(preview.sleepRecordCount, 3)
        XCTAssertEqual(preview.sleepSessionCount, 2)
        XCTAssertEqual(preview.awakeBreakCount, 1)
        XCTAssertEqual(preview.morningWakeCount, 1)
        XCTAssertEqual(store.data(forKey: "sleepRecords"), sleeps)
        XCTAssertEqual(store.data(forKey: "dailyWakeRecords_v1"), wakes)
        XCTAssertNil(store.object(forKey: CloudAIPrivacy.consentKey))
    }

    @MainActor func testMigrationPreviewRejectsUnfinishedOrDamagedDataWithoutOverwritingIt() throws {
        let files = VaultTestFiles()
        let store = makeStore(files)
        let request = CloudMigrationPreview.Request.reviewLocally(generation: store.generation)
        try store.write(["profileSetupComplete_v1": true, ObservationCompletionPending.key: Data()])
        XCTAssertThrowsError(try store.prepareCloudMigration(request))
        try store.write(["sleepRecords": Data([0])], removing: [ObservationCompletionPending.key])
        XCTAssertThrowsError(try store.prepareCloudMigration(request))
        XCTAssertNil(store.object(forKey: SecureDataStore.babyProfileIDKey))
        try store.write([SecureDataStore.babyProfileIDKey: "invalid"], removing: ["sleepRecords"])
        XCTAssertThrowsError(try store.prepareCloudMigration(request))
        XCTAssertEqual(store.string(forKey: SecureDataStore.babyProfileIDKey), "invalid")
        try store.write([:], removing: [SecureDataStore.babyProfileIDKey])
        files.failWrites = true
        XCTAssertThrowsError(try store.prepareCloudMigration(request))
        files.failWrites = false
        store.reload()
        XCTAssertNil(store.object(forKey: SecureDataStore.babyProfileIDKey))
        store.lock()
        XCTAssertThrowsError(try store.prepareCloudMigration(.reviewLocally(generation: store.generation)))
    }

    @MainActor func testMigrationPreviewRejectsDuplicateIDsWithoutChangingTheVault() throws {
        let now = Date(timeIntervalSince1970: 1_800_057_600)
        let sleep = SleepRecord(date: now, duration: 30, createdAt: now)
        let wake = DailyWakeRecord(day: now, wakeTime: now)
        let duplicates = [
            "sleepRecords": try JSONEncoder().encode([sleep, sleep]),
            "dailyWakeRecords_v1": try JSONEncoder().encode([wake, wake])
        ]
        for (key, data) in duplicates {
            let files = VaultTestFiles()
            let store = makeStore(files)
            try store.write(["profileSetupComplete_v1": true, key: data])
            let before = files.replacements
            XCTAssertThrowsError(try store.prepareCloudMigration(.reviewLocally(generation: store.generation))) {
                guard case SecureStorageFailure.corruptData = $0 else { return XCTFail("Unexpected error for \(key)") }
            }
            XCTAssertEqual(files.replacements, before)
            XCTAssertEqual(store.data(forKey: key), data)
            XCTAssertNil(store.object(forKey: SecureDataStore.babyProfileIDKey))
        }
    }

    @MainActor func testMigrationPreviewWaitsForStandaloneWakeWithoutReplacingIdentity() throws {
        let files = VaultTestFiles()
        let store = makeStore(files)
        let id = UUID()
        try store.write(["profileSetupComplete_v1": true, SecureDataStore.babyProfileIDKey: id.uuidString,
                         StandaloneWakePending.key: Data()])
        let before = files.replacements
        XCTAssertThrowsError(try store.prepareCloudMigration(.reviewLocally(generation: store.generation))) {
            guard case CloudMigrationPreview.Failure.pendingObservation = $0 else { return XCTFail("Unexpected error") }
        }
        XCTAssertEqual(files.replacements, before)
        XCTAssertEqual(store.data(forKey: StandaloneWakePending.key), Data())
        XCTAssertEqual(store.string(forKey: SecureDataStore.babyProfileIDKey), id.uuidString)
    }

    @MainActor func testCoachUsesOnlyTheImmediatelyPrecedingLocalDateForRepeatedChanges() throws {
        let store = makeStore()
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let now = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 13)))
        let evidence = LearningEvidenceSnapshot(records: [], wakeRecords: [])
        let plan = HomePlanPresentation(evidence: evidence, evaluation: .init(now: now, calendar: cal), selectedDay: now)
        let request = ScopedSleepGuidance.Request(plan: plan, evidence: evidence, profile: .init(store))
        var input = DailySleepCheckIn()
        input.set(.movement, for: .practice)
        input.set(.extraAllDay, for: .closeness)
        input.set(.didNotSettle, for: .settling)
        func save(_ offset: Int, _ draft: DailySleepCheckIn) throws {
            let date = try XCTUnwrap(cal.date(byAdding: .day, value: offset, to: now))
            try CheckInSession(day: date, calendar: cal, store: store).save(draft, now: date, calendar: cal, store: store)
        }
        try save(-2, input)
        try save(0, input)
        XCTAssertEqual(request.checkInGuidance(store: store), input.guidance)
        try save(-1, input)
        XCTAssertTrue(try XCTUnwrap(request.checkInGuidance(store: store)).contains("Yesterday"))
        try save(0, .init())
        XCTAssertNil(request.checkInGuidance(store: store))
    }

    @MainActor func testCheckInAddsLocalContextToDayAndUpcomingEstimatesOnly() throws {
        let store = makeStore()
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .gmt
        let day = cal.startOfDay(for: Date(timeIntervalSince1970: 1_800_057_600))
        let now = day.addingTimeInterval(12 * 3600)
        let nap = SleepRecord(date: day.addingTimeInterval(9 * 3600), duration: 45)
        let evidence = LearningEvidenceSnapshot(records: [nap], wakeRecords: [
            DailyWakeRecord(day: day, wakeTime: day.addingTimeInterval(7 * 3600))
        ])
        let forecast = HomePlanForecast(nextNap: .init(time: now.addingTimeInterval(3600), source: .ageGuidance))
        let plan = HomePlanPresentation(evidence: evidence, evaluation: .init(now: now, calendar: cal),
                                        selectedDay: day, forecast: forecast)
        let profile = ScopedSleepGuidance.Profile(store)
        func request(_ event: HomePlanPresentation.Event?) -> ScopedSleepGuidance.Request {
            .init(plan: plan, evidence: evidence, profile: profile, event: event)
        }
        let next = request(try XCTUnwrap(plan.nextNap))
        XCTAssertNil(next.checkInGuidance(store: store))
        var input = DailySleepCheckIn()
        input.set(.early, for: .cues)
        try CheckInSession(day: day, calendar: cal, store: store).save(input, now: now, calendar: cal, store: store)
        XCTAssertEqual(next.checkInGuidance(store: store), input.guidance)
        XCTAssertEqual(request(nil).checkInGuidance(store: store), input.guidance)
        XCTAssertNil(request(try XCTUnwrap(plan.naps.first)).checkInGuidance(store: store))
        XCTAssertEqual(next.selectedEstimate, forecast.nextNap)
        let later = HomePlanPresentation(evidence: evidence, evaluation: .init(now: now.addingTimeInterval(86400),
            calendar: cal), selectedDay: day)
        let past = ScopedSleepGuidance.Request(plan: later, evidence: evidence, profile: profile)
        XCTAssertEqual(past.checkInGuidance(store: store), input.recap)
        store.reload()
        XCTAssertNil(next.checkInGuidance(store: store))
    }

    @MainActor func testEndingAwakePersistsOnceWithoutWritingSleep() throws {
        let files = VaultTestFiles()
        let keys = VaultTestKeys()
        let store = makeStore(files, keys)
        let birth = Date(timeIntervalSince1970: 1_750_000_000)
        try store.write(["babyBirthDate": birth])
        let clock = SettlingClock(kind: .dayNap, started: birth.addingTimeInterval(86400))
        try SettlingClock.replace(nil, with: clock, store: store, generation: store.generation)
        let end = clock.started.addingTimeInterval(1800)
        let attempt = AwakeAttempt(kind: clock.kind, start: clock.started, end: end)
        try attempt.save(stopping: clock, now: end, store: store, generation: store.generation)
        XCTAssertThrowsError(try attempt.save(stopping: clock, now: end, store: store, generation: store.generation))
        let reopened = makeStore(files, keys)
        XCTAssertNil(try SettlingClock.read(reopened))
        XCTAssertNil(reopened.data(forKey: "sleepRecords"))
        XCTAssertEqual(try AwakeAttempt.read(reopened, birth: birth), [attempt])
        XCTAssertThrowsError(try attempt.delete(store: reopened, generation: store.generation))
        try attempt.updateReason(.interruption, store: reopened, generation: reopened.generation)
        let updated = try XCTUnwrap(AwakeAttempt.read(reopened, birth: birth).first)
        XCTAssertEqual(updated.reason, .interruption)
        XCTAssertEqual(updated.id, attempt.id)
        XCTAssertEqual(updated.start, attempt.start)
        XCTAssertEqual(updated.end, attempt.end)
        XCTAssertThrowsError(try attempt.updateReason(.play, store: reopened, generation: reopened.generation))
        try updated.updateReason(nil, store: reopened, generation: reopened.generation)
        XCTAssertEqual(try AwakeAttempt.read(reopened, birth: birth), [attempt])
        try attempt.delete(store: reopened, generation: reopened.generation)
        XCTAssertTrue(try AwakeAttempt.read(reopened, birth: birth).isEmpty)
    }

    @MainActor func testSettlingClockReopensWithoutCreatingSleepOrAcceptingStaleChanges() throws {
        let files = VaultTestFiles()
        let keys = VaultTestKeys()
        let first = makeStore(files, keys)
        let clock = SettlingClock(kind: .nightSleep, started: Date(timeIntervalSince1970: 1_800_000_000))
        try SettlingClock.replace(nil, with: clock, store: first, generation: first.generation)
        let reopened = makeStore(files, keys)
        XCTAssertEqual(try SettlingClock.read(reopened), clock)
        XCTAssertNil(reopened.data(forKey: "sleepRecords"))
        XCTAssertThrowsError(try SettlingClock.replace(clock, with: nil, store: reopened, generation: first.generation))
        XCTAssertThrowsError(try SettlingClock.replace(nil, with: clock, store: reopened, generation: reopened.generation))
        try SettlingClock.replace(clock, with: nil, store: reopened, generation: reopened.generation)
        XCTAssertNil(try SettlingClock.read(makeStore(files, keys)))
    }

    @MainActor func testPlanHistorySurvivesReopeningEncryptedVault() throws {
        let files = VaultTestFiles()
        let keys = VaultTestKeys()
        let store = makeStore(files, keys)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 10800)!
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 24)))
        let birth = try XCTUnwrap(calendar.date(byAdding: .month, value: -16, to: day))
        let now = day.addingTimeInterval(10 * 3600)
        let coach = SleepCoachOrchestrator(calendar: calendar, defaults: store)
        for minutes in [495, 540] {
            let wake = DailyWakeRecord(day: day, wakeTime: day.addingTimeInterval(Double(minutes * 60)))
            try store.write(["babyBirthDate": birth, "dailyWakeRecords_v1": JSONEncoder().encode([wake])])
            coach.generate(now: now, requestCoaching: false)
        }
        let reopened = makeStore(files, keys)
        XCTAssertNotEqual(reopened.generationToken, store.generationToken)
        let restored = SleepCoachOrchestrator(calendar: calendar, defaults: reopened)
        restored.generate(now: now, requestCoaching: false)
        XCTAssertEqual(restored.planExplanation?.previous?.wake, day.addingTimeInterval(495 * 60))
        let history = try PlanHistory.load(day: day, calendar: calendar, birthDate: birth, store: reopened)
        XCTAssertEqual(history.entries.count, 2)
        XCTAssertEqual(history.entries.last?.rules, restored.planExplanation?.ruleLines)
        XCTAssertNil(try XCTUnwrap(files.ciphertext).range(of: Data("Morning wake".utf8)))
    }

    func testLateNightReusesObservedMorningWakeAndKeepsItsStartDayOnRetry() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 20))!
        let end = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 7, minute: 10))!
        let now = end.addingTimeInterval(1200)
        let day = calendar.startOfDay(for: start)
        let store = makeStore()
        let sleeps = SleepRecordPersistence(defaults: store)
        let wakes = DailyWakeRecordPersistence(defaults: store)
        let nap = SleepRecord(date: day.addingTimeInterval(14 * 3600), duration: 65)
        let precedingWake = DailyWakeRecord(day: day, wakeTime: day.addingTimeInterval(7 * 3600))
        XCTAssertTrue(sleeps.save([nap]))
        XCTAssertTrue(wakes.save([precedingWake]))
        var wakeDraft = WakeObservationDraft(initial: end.addingTimeInterval(-60))
        wakeDraft.selected = end
        XCTAssertTrue(wakeDraft.submit { time, capture in
            let result = SleepWakeTimeWorkflow(selectedWakeTime: time, now: now, calendar: calendar,
                wakeRecords: [], sleepRecords: [], wakePersistence: wakes, sleepPersistence: sleeps,
                capture: capture, homeOperation: .independent).execute()
            return result.wakePersistenceSucceeded && result.evidencePublicationSucceeded
        })
        let recordedWake = try XCTUnwrap(wakes.load()?.first { $0.wakeTime == end })
        let adapter = TrustedObservationAdapter(defaults: store)
        let unlinked = adapter.snapshot(calendar: calendar)
        XCTAssertEqual(unlinked.sleeps.map { $0.record.id }, [nap.id])
        XCTAssertNil(unlinked.wakes.first { $0.record.id == recordedWake.id }?.completedNightID)

        let night = try observedBackfill(start: start, end: end, now: now, calendar: calendar)
        let command = BackfilledNightRecording(submitted: night, now: now, sleepPersistence: sleeps, wakePersistence: wakes)
        XCTAssertTrue(command.execute(linkMorningWake: true).succeeded)
        XCTAssertTrue(command.execute(linkMorningWake: true).succeeded)
        let evidence = adapter.snapshot(calendar: calendar)
        XCTAssertEqual(evidence.sleeps.count, 2)
        XCTAssertEqual(evidence.wakes.count, 2)
        let linked = try XCTUnwrap(evidence.wakes.first { $0.record.id == recordedWake.id })
        XCTAssertEqual(linked.record.persistedRevision, recordedWake.persistedRevision)
        XCTAssertEqual(linked.record.day, calendar.startOfDay(for: end))
        XCTAssertEqual(linked.completedNightID, night.id)
        XCTAssertEqual(linked.source, .verifiedObservation)
        let context = MorningWakeCorrectionContext.load(wakeID: linked.record.id, at: now, calendar: calendar,
                                                       wakePersistence: wakes, sleepPersistence: sleeps)
        XCTAssertEqual(context?.linkedNight?.id, night.id)

        let evaluation = SleepEvaluation(now: now, calendar: calendar, routine: .init(wakeHour: 7, bedHour: 19))
        let current = HomePlanPresentation(evidence: evidence, evaluation: evaluation, selectedDay: nil)
        XCTAssertNil(current.assessment.active)
        XCTAssertEqual(current.wake.recordID, recordedWake.id)
        let archive = HomePlanPresentation(evidence: evidence, evaluation: evaluation, selectedDay: day)
        XCTAssertEqual(archive.bedtime.recordID, night.id)
        XCTAssertEqual(archive.bedtime.state, .recorded)
        XCTAssertEqual(archive.overview.followingWake, end)
        XCTAssertEqual(archive.overview.nightMinutes, 670)
        XCTAssertEqual(archive.overview.recordedMinutes, 735)
        XCTAssertFalse(archive.hasIncompleteNight)
    }

    func testCompletedBackfillRefusesOverlapsAndDifferentOrAmbiguousWakes() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let day = Date(timeIntervalSince1970: 1_800_057_600)
        let start = calendar.startOfDay(for: day).addingTimeInterval(20 * 3600)
        let end = start.addingTimeInterval(11 * 3600)
        let now = end.addingTimeInterval(3600)
        let store = makeStore()
        let sleeps = SleepRecordPersistence(defaults: store)
        let wakes = DailyWakeRecordPersistence(defaults: store)
        let night = try observedBackfill(start: start, end: end, now: now, calendar: calendar)
        let command = BackfilledNightRecording(submitted: night, now: now, sleepPersistence: sleeps, wakePersistence: wakes)
        let nap = SleepRecord(date: start.addingTimeInterval(-900), duration: 30)
        XCTAssertTrue(sleeps.save([nap]))
        XCTAssertEqual(command.execute(linkMorningWake: false).state, .overlappingSleep)
        XCTAssertEqual(sleeps.load()?.map(\.id), [nap.id])
        XCTAssertTrue(sleeps.save([]))
        let morning = calendar.startOfDay(for: end)
        let different = DailyWakeRecord(day: morning, wakeTime: end.addingTimeInterval(60))
        XCTAssertTrue(wakes.save([different]))
        XCTAssertEqual(command.execute(linkMorningWake: true).state, .wakeConflict)
        XCTAssertEqual(wakes.load()?.map(\.id), [different.id])
        let matching = DailyWakeRecord(day: morning, wakeTime: end)
        XCTAssertTrue(wakes.save([different, matching]))
        XCTAssertEqual(command.execute(linkMorningWake: true).state, .ambiguousWakes)
        XCTAssertEqual(sleeps.load()?.count, 0)
        XCTAssertEqual(wakes.load()?.count, 2)
    }

    func testOngoingBackfillUsesItsObservedStartWithoutMakingAMorningWake() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 20))!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 0, minute: 18))!
        let day = calendar.startOfDay(for: start)
        let store = makeStore()
        let sleeps = SleepRecordPersistence(defaults: store)
        let wakes = DailyWakeRecordPersistence(defaults: store)
        let wake = DailyWakeRecord(day: day, wakeTime: day.addingTimeInterval(7 * 3600))
        XCTAssertTrue(wakes.save([wake]))
        let night = try observedBackfill(start: start, end: nil, now: now, calendar: calendar)
        let command = BackfilledNightRecording(submitted: night, now: now, sleepPersistence: sleeps, wakePersistence: wakes)
        XCTAssertTrue(command.execute(linkMorningWake: false).succeeded)
        XCTAssertTrue(command.execute(linkMorningWake: false).succeeded)
        let evidence = TrustedObservationAdapter(defaults: store).snapshot(calendar: calendar)
        XCTAssertEqual(evidence.sleeps.count, 1)
        XCTAssertEqual(evidence.sleeps.first?.source, .verifiedObservation)
        XCTAssertEqual(evidence.wakes.map { $0.record.id }, [wake.id])
        let plan = HomePlanPresentation(evidence: evidence,
            evaluation: .init(now: now, calendar: calendar, routine: .init(wakeHour: 7, bedHour: 19)), selectedDay: nil)
        XCTAssertEqual(plan.day, day)
        XCTAssertEqual(plan.bedtime.recordID, night.id)
        XCTAssertEqual(plan.bedtime.elapsed, 258)
        XCTAssertEqual(plan.actions(for: plan.defaultSelection), [.endNight(night.id, review: false), .details(day)])
        XCTAssertNil(plan.overview.followingWake)
    }

    func testBackfilledNightAndWakeAreNotPartiallyPublishedIfVaultWriteFails() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let end = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 7))!
        let start = end.addingTimeInterval(-11 * 3600)
        let now = end.addingTimeInterval(600)
        let files = VaultTestFiles(), keys = VaultTestKeys()
        let store = makeStore(files, keys)
        let night = try observedBackfill(start: start, end: end, now: now, calendar: calendar)
        files.failAtReplacement = files.replacements + 2 // Let the creation reservation land, then fail the observation transaction.
        let result = BackfilledNightRecording(submitted: night, now: now, sleepPersistence: .init(defaults: store),
                                             wakePersistence: .init(defaults: store)).execute(linkMorningWake: true)
        XCTAssertFalse(result.succeeded)
        files.failAtReplacement = nil
        let reopened = makeStore(files, keys)
        let snapshot = TrustedObservationAdapter(defaults: reopened).snapshot(calendar: calendar)
        XCTAssertTrue(snapshot.storageIsReadable)
        XCTAssertTrue(snapshot.sleeps.isEmpty)
        XCTAssertTrue(snapshot.wakes.isEmpty)
        XCTAssertNil(ObservationProvenance.load(reopened))
    }

    private func observedBackfill(start: Date, end: Date?, now: Date, calendar: Calendar) throws -> SleepRecord {
        var draft = SleepRecordingDraft(defaultDate: start, now: now, backfillCalendar: calendar)
        draft.start = start
        if let end { draft.end = end } else { draft.isOngoing = true }
        draft.confirmBackfilledNightTimes(now: now)
        var submission = RecordingSubmission()
        var observed: SleepRecord?
        submission.submit(draft: draft, kind: .nightSleep, now: now, save: { observed = $0; return true }, dismiss: {})
        return try XCTUnwrap(observed)
    }

    func testProfileRecordsPhotoAndJournalsRoundTripWithoutPlaintextOnDisk() throws {
        let files = VaultTestFiles(), keys = VaultTestKeys()
        let store = makeStore(files, keys)
        let birth = Date(timeIntervalSince1970: 1_700_000_000)
        let records = Data("[{\"privateSleepObservation\":\"night\"}]".utf8)
        let photo = Data([0xff, 0xd8, 0xff]) + Data("private-photo-pixels".utf8)
        try store.write(["babyName": "Private Demo Child", "parentName": "Private Parent",
                         "babyBirthDate": birth, "babyGender": "Girl", "avatarImageData": photo,
                         "sleepRecords": records, "observationProvenance_v1": records,
                         "nightWakeCompletionPending_v1": records, "typicalWakeHour": 7.5])

        let disk = try XCTUnwrap(files.ciphertext)
        for privateBytes in [Data("Private Demo Child".utf8), Data("Private Parent".utf8), records, photo] {
            XCTAssertNil(disk.range(of: privateBytes))
        }
        let reopened = makeStore(files, keys)
        XCTAssertTrue(reopened.isAvailable)
        XCTAssertEqual(reopened.string(forKey: "babyName"), "Private Demo Child")
        XCTAssertEqual(reopened.object(forKey: "babyBirthDate") as? Date, birth)
        XCTAssertEqual(reopened.string(forKey: "babyGender"), "Girl")
        XCTAssertEqual(reopened.data(forKey: "avatarImageData"), photo)
        XCTAssertEqual(reopened.data(forKey: "sleepRecords"), records)
        XCTAssertEqual(reopened.data(forKey: "observationProvenance_v1"), records)
        XCTAssertEqual(reopened.data(forKey: "nightWakeCompletionPending_v1"), records)
        XCTAssertEqual(reopened.double(forKey: "typicalWakeHour"), 7.5)
        XCTAssertEqual(keys.value?.count, 32)
    }

    func testRepeatedPlaintextUsesFreshCiphertext() throws {
        let files = VaultTestFiles(), keys = VaultTestKeys()
        let store = makeStore(files, keys)
        try store.write(["babyName": "Same Value"])
        let first = files.ciphertext
        try store.write(["babyName": "Same Value"])
        XCTAssertNotEqual(files.ciphertext, first)
        XCTAssertEqual(makeStore(files, keys).string(forKey: "babyName"), "Same Value")
    }

    func testTamperingBlocksReadsAndWritesWithoutReplacingEvidence() throws {
        let files = VaultTestFiles(), keys = VaultTestKeys()
        let store = makeStore(files, keys)
        try store.write(["babyName": "Keep"])
        var damaged = try XCTUnwrap(files.ciphertext)
        damaged[damaged.count - 1] ^= 1
        files.ciphertext = damaged
        let creates = keys.creates

        store.reload()
        XCTAssertFalse(store.isAvailable)
        XCTAssertNil(store.string(forKey: "babyName"))
        XCTAssertThrowsError(try store.write(["babyName": "Replacement"]))
        XCTAssertEqual(files.ciphertext, damaged)
        XCTAssertEqual(keys.creates, creates)
    }

    func testWrongKeyDoesNotOverwriteCiphertext() throws {
        let files = VaultTestFiles(), keys = VaultTestKeys()
        let store = makeStore(files, keys)
        try store.write(["sleepRecords": Data("private record".utf8)])
        let disk = files.ciphertext
        keys.value = Data(repeating: 9, count: 32)
        store.reload()
        XCTAssertFalse(store.isAvailable)
        store.removeObject(forKey: "sleepRecords")
        XCTAssertEqual(files.ciphertext, disk)
    }

    func testCiphertextFromAnotherContextIsRejected() throws {
        let files = VaultTestFiles(), keys = VaultTestKeys()
        _ = makeStore(files, keys)
        let key = SymmetricKey(data: try XCTUnwrap(keys.value))
        let body = try PropertyListSerialization.data(fromPropertyList: ["babyName": "Swap"], format: .binary, options: 0)
        let box = try AES.GCM.seal(body, using: key, authenticating: Data("another-vault".utf8))
        files.ciphertext = Data("SCAIPV1\0".utf8) + (try XCTUnwrap(box.combined))
        let disk = files.ciphertext

        XCTAssertFalse(makeStore(files, keys).isAvailable)
        XCTAssertEqual(files.ciphertext, disk)
    }

    func testUnsupportedVersionFailsClosed() throws {
        let files = VaultTestFiles(), keys = VaultTestKeys()
        _ = makeStore(files, keys)
        var unknown = try XCTUnwrap(files.ciphertext)
        unknown[6] = Character("2").asciiValue!
        files.ciphertext = unknown

        XCTAssertFalse(makeStore(files, keys).isAvailable)
        XCTAssertEqual(files.ciphertext, unknown)
    }

    func testMissingKeyForExistingVaultNeverGeneratesReplacement() throws {
        let files = VaultTestFiles(), keys = VaultTestKeys()
        let store = makeStore(files, keys)
        try store.write(["babyName": "Existing"])
        let disk = files.ciphertext, creates = keys.creates
        keys.value = nil
        store.reload()

        XCTAssertFalse(store.isAvailable)
        XCTAssertEqual(keys.creates, creates)
        XCTAssertNil(keys.value)
        XCTAssertEqual(files.ciphertext, disk)
    }

    func testUnavailableKeyDoesNotCreateKeyOrEmptyFile() {
        let files = VaultTestFiles(), keys = VaultTestKeys()
        keys.readError = .locked
        let store = makeStore(files, keys)

        XCTAssertFalse(store.isAvailable)
        XCTAssertEqual(keys.creates, 0)
        XCTAssertNil(files.ciphertext)
    }

    func testInvalidStoredKeyIsNotSilentlyReplaced() {
        let files = VaultTestFiles(), keys = VaultTestKeys()
        keys.value = Data(repeating: 4, count: 16)
        XCTAssertFalse(makeStore(files, keys).isAvailable)
        XCTAssertEqual(keys.creates, 0)
        XCTAssertNil(files.ciphertext)
    }

    func testUnreadableFileIsNotTreatedAsFirstLaunch() {
        let files = VaultTestFiles(), keys = VaultTestKeys()
        files.readError = true
        let store = makeStore(files, keys)

        XCTAssertFalse(store.isAvailable)
        XCTAssertEqual(keys.creates, 0)
        XCTAssertEqual(files.replacements, 0)
    }

    func testDiskFailureRetainsCommittedStateAndRequiresRetry() throws {
        let files = VaultTestFiles(), keys = VaultTestKeys()
        let store = makeStore(files, keys)
        try store.write(["babyName": "Saved", "babyGender": "Girl"])
        let disk = files.ciphertext
        files.failWrites = true

        XCTAssertThrowsError(try store.write(["babyName": "Unsaved", "babyGender": "Boy"]))
        XCTAssertFalse(store.isAvailable)
        XCTAssertEqual(files.ciphertext, disk)
        files.failWrites = false
        store.reload()
        XCTAssertTrue(store.isAvailable)
        XCTAssertEqual(store.string(forKey: "babyName"), "Saved")
        XCTAssertEqual(store.string(forKey: "babyGender"), "Girl")
    }

    func testInvalidPayloadNeverReachesDiskOrPartiallyUpdatesProfile() throws {
        let files = VaultTestFiles(), keys = VaultTestKeys()
        let store = makeStore(files, keys)
        try store.write(["babyName": "Saved"])
        let disk = files.ciphertext
        XCTAssertThrowsError(try store.write(["babyName": "Unsaved", "invalid": URL(string: "https://example.test")!]))
        XCTAssertEqual(files.ciphertext, disk)
        store.reload()
        XCTAssertEqual(store.string(forKey: "babyName"), "Saved")
    }

    func testLockDropsPlaintextAndRejectsMutationUntilReload() throws {
        let files = VaultTestFiles(), keys = VaultTestKeys()
        let store = makeStore(files, keys)
        try store.write(["babyName": "Saved"])
        let disk = files.ciphertext, generation = store.generation
        store.lock()

        XCTAssertFalse(store.isAvailable)
        XCTAssertNil(store.object(forKey: "babyName"))
        XCTAssertNotEqual(store.generation, generation)
        store.set("Unsaved", forKey: "babyName")
        XCTAssertEqual(files.ciphertext, disk)
        store.reload()
        XCTAssertEqual(store.string(forKey: "babyName"), "Saved")
    }

    func testDelayedPhotoCannotReappearAfterDeletion() throws {
        let files = VaultTestFiles(), keys = VaultTestKeys()
        let store = makeStore(files, keys)
        let importGeneration = store.generation
        try store.eraseAll()
        let disk = files.ciphertext

        XCTAssertThrowsError(try store.write(["avatarImageData": Data("old photo".utf8)], ifGeneration: importGeneration)) {
            XCTAssertEqual($0 as? SecureStorageFailure, .staleOperation)
        }
        XCTAssertTrue(store.isAvailable, "Rejecting stale work must not disable the newly empty store.")
        XCTAssertNil(store.data(forKey: "avatarImageData"))
        XCTAssertEqual(files.ciphertext, disk)
    }

    func testLegacyDemoResetIsScopedAndDoesNotRepeat() throws {
        let suite = "SecureDataStoreTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for key in SecureDataStore.legacySensitiveKeys { defaults.set("old private demo", forKey: key) }
        defaults.set("dark", forKey: "appAppearance")
        defaults.set(true, forKey: "napReminders")
        defaults.set(true, forKey: "authComplete")
        defaults.set(true, forKey: "onboardingComplete")
        defaults.set(true, forKey: "cloudAISharingEnabled")
        let files = VaultTestFiles(), keys = VaultTestKeys()
        let store = makeStore(files, keys, defaults: defaults)

        for key in SecureDataStore.legacySensitiveKeys { XCTAssertNil(defaults.object(forKey: key), key) }
        XCTAssertEqual(defaults.string(forKey: "appAppearance"), "dark")
        XCTAssertTrue(defaults.bool(forKey: "napReminders"))
        XCTAssertFalse(defaults.bool(forKey: "authComplete"))
        XCTAssertFalse(defaults.bool(forKey: "cloudAISharingEnabled"))
        XCTAssertTrue(defaults.bool(forKey: SecureDataStore.legacyResetMarker))
        XCTAssertNil(store.object(forKey: "babyName"), "Demo data is intentionally discarded, not migrated.")

        try store.write(["babyName": "New Profile", "profileSetupComplete_v1": true])
        defaults.set(true, forKey: "authComplete")
        let reopened = makeStore(files, keys, defaults: defaults)
        XCTAssertEqual(reopened.string(forKey: "babyName"), "New Profile")
        XCTAssertTrue(defaults.bool(forKey: "authComplete"))
    }

    func testMissingResetMarkerDoesNotEraseNewSecureProfile() throws {
        let suite = "SecureDataStoreTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let files = VaultTestFiles(), keys = VaultTestKeys()
        let store = makeStore(files, keys, defaults: defaults)
        try store.write(["babyName": "New Profile"])
        defaults.set(true, forKey: "authComplete")
        defaults.removeObject(forKey: SecureDataStore.legacyResetMarker)

        let reopened = makeStore(files, keys, defaults: defaults)
        XCTAssertEqual(reopened.string(forKey: "babyName"), "New Profile")
        XCTAssertTrue(defaults.bool(forKey: "authComplete"))
    }

    func testFailedBootstrapDoesNotDeleteLegacyDataOrMarkResetComplete() throws {
        let suite = "SecureDataStoreTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("old private demo", forKey: "babyName")
        let files = VaultTestFiles(), keys = VaultTestKeys()
        keys.readError = .locked
        _ = makeStore(files, keys, defaults: defaults)

        XCTAssertEqual(defaults.string(forKey: "babyName"), "old private demo")
        XCTAssertFalse(defaults.bool(forKey: SecureDataStore.legacyResetMarker))
    }

    func testCompleteDeletionRemovesGraphAndRotatesKey() throws {
        let files = VaultTestFiles(), keys = VaultTestKeys()
        let store = makeStore(files, keys)
        var privateGraph: [String: Any] = [:]
        for key in SecureDataStore.legacySensitiveKeys { privateGraph[key] = "private graph" }
        privateGraph["cloudAIConsent_v1"] = ["receiptID": UUID().uuidString]
        privateGraph["profileSetupComplete_v1"] = true
        try store.write(privateGraph)
        let oldKey = keys.value
        try store.eraseAll()

        XCTAssertTrue(store.isAvailable)
        XCTAssertNotEqual(keys.value, oldKey)
        let reopened = makeStore(files, keys)
        for key in privateGraph.keys { XCTAssertNil(reopened.object(forKey: key), key) }
        XCTAssertEqual(files.deletions, 1)
        XCTAssertEqual(keys.deletions, 1)
    }

    func testFailedDeletionDoesNotClaimSuccessOrExposeData() throws {
        let files = VaultTestFiles(), keys = VaultTestKeys()
        let store = makeStore(files, keys)
        try store.write(["babyName": "Retained until retry"])
        let disk = files.ciphertext
        files.failDeletes = true

        XCTAssertThrowsError(try store.eraseAll())
        XCTAssertFalse(store.isAvailable)
        XCTAssertEqual(files.ciphertext, disk)
        XCTAssertEqual(keys.deletions, 0)
        files.failDeletes = false
        try store.eraseAll()
        XCTAssertTrue(store.isAvailable)
        XCTAssertNil(store.object(forKey: "babyName"))
    }

    func testConcurrentWritesKeepEveryCommittedField() {
        let files = VaultTestFiles(), keys = VaultTestKeys()
        let store = makeStore(files, keys)
        DispatchQueue.concurrentPerform(iterations: 24) { index in
            store.set(index, forKey: "record-\(index)")
        }
        let reopened = makeStore(files, keys)
        for index in 0..<24 { XCTAssertEqual(reopened.object(forKey: "record-\(index)") as? Int, index) }
    }

    func testKeyDeletionFailureRemainsUnavailableUntilExplicitDeletionRetry() throws {
        let files = VaultTestFiles(), keys = VaultTestKeys()
        let store = makeStore(files, keys)
        try store.write(["babyName": "Delete Me"])
        let oldKey = keys.value
        keys.failDeletes = true

        XCTAssertThrowsError(try store.eraseAll())
        XCTAssertFalse(store.isAvailable)
        XCTAssertNil(files.ciphertext, "The private graph was removed before the Keychain failure.")
        XCTAssertEqual(keys.value, oldKey)
        keys.failDeletes = false
        try store.eraseAll()
        XCTAssertTrue(store.isAvailable)
        XCTAssertNotEqual(keys.value, oldKey)
        XCTAssertNil(makeStore(files, keys).object(forKey: "babyName"))
    }

    func testRealFileBackendPersistsOnlyEncryptedVault() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = ProtectedVaultFile(directory: directory), keys = VaultTestKeys()
        let store = SecureDataStore(files: files, keys: keys)
        try store.write(["babyName": "Never in a plaintext file"])

        let entries = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(entries, ["private-data-v1.bin"])
        let disk = try XCTUnwrap(files.read())
        XCTAssertNil(disk.range(of: Data("Never in a plaintext file".utf8)))
        XCTAssertEqual(SecureDataStore(files: files, keys: keys).string(forKey: "babyName"), "Never in a plaintext file")
    }
}

private final class VaultTestFiles: PrivateVaultFiles {
    var ciphertext: Data?
    var readError = false
    var failWrites = false
    var failAtReplacement: Int?
    var failDeletes = false
    var replacements = 0
    var deletions = 0
    func read() throws -> Data? {
        if readError { throw SecureStorageFailure.unavailable }
        return ciphertext
    }
    func replace(with ciphertext: Data) throws {
        if failWrites || failAtReplacement == replacements + 1 { throw SecureStorageFailure.writeFailed }
        replacements += 1
        self.ciphertext = ciphertext
    }
    func delete() throws {
        if failDeletes { throw SecureStorageFailure.unavailable }
        deletions += 1
        ciphertext = nil
    }
}

private final class VaultTestKeys: PrivateVaultKeys {
    var value: Data?
    var readError: SecureStorageFailure?
    var creates = 0
    var deletions = 0
    var failDeletes = false
    func read() throws -> Data? {
        if let readError { throw readError }
        return value
    }
    func create(_ proposed: Data) throws -> Data {
        creates += 1
        if let value { return value }
        value = proposed
        return proposed
    }
    func delete() throws {
        if failDeletes { throw SecureStorageFailure.keyUnavailable }
        deletions += 1
        value = nil
    }
}
