import XCTest
@testable import BabySleepTracker

final class HomeSleepUndoTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_750_000_000)
    private var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(secondsFromGMT: 0)!
        return result
    }

    private func finishNap(using persistence: SleepRecordPersistence) throws -> (SleepRecord, HomeSleepUndo) {
        let start = now.addingTimeInterval(-2100)
        let nap = SleepRecord(date: start, duration: 0, isOngoing: true, createdAt: start,
                              settling: .manual(minutes: 8))
        let pause = SleepRecord(date: start.addingTimeInterval(240), duration: 3, kind: .break, parentNapID: nap.id)
        XCTAssertTrue(persistence.save([nap, pause]))
        let records = try XCTUnwrap(persistence.load())
        let parent = try XCTUnwrap(records.first)
        var completion = NapCompletionDraft(parent: parent, now: now, calendar: calendar)
        var undo: HomeSleepUndo?
        XCTAssertTrue(completion.submit(records: records, now: now, save: { record in
            guard persistence.saveRecording(record, now: self.now) else { return false }
            undo = HomeSleepUndo.capture(record, previous: parent, now: self.now, persistence: persistence)
            return true
        }, dismiss: {}))
        return (parent, try XCTUnwrap(undo))
    }

    func testUndoFinishKeepsNapIdentitySettlingAndBreaksWithoutAttestingAnObservation() throws {
        let store = TestPrivateDataStore()
        let persistence = SleepRecordPersistence(defaults: store)
        let (parent, undo) = try finishNap(using: persistence)
        let before = try XCTUnwrap(persistence.load())
        let pause = try XCTUnwrap(before.last)
        XCTAssertFalse(undo.isBreak)
        XCTAssertEqual(undo.parentID, parent.id)
        XCTAssertEqual(undo.expires, now.addingTimeInterval(1800))
        XCTAssertTrue(undo.apply(at: now.addingTimeInterval(60), persistence: persistence))
        let evidence = TrustedObservationAdapter(defaults: store).snapshot(calendar: calendar)
        let restored = try XCTUnwrap(evidence.sleeps.first)
        XCTAssertEqual(ObservationProvenance.sleepIdentity(restored.record), ObservationProvenance.sleepIdentity(parent))
        XCTAssertEqual(restored.record.settling, parent.settling)
        XCTAssertNotEqual(restored.source, .verifiedObservation)
        XCTAssertTrue(SleepRecordVersion(pause).matches(try XCTUnwrap(evidence.sleeps.last?.record)))
        XCTAssertTrue(evidence.wakes.isEmpty)
        XCTAssertFalse(undo.apply(at: now.addingTimeInterval(120), persistence: persistence))
    }

    func testUndoRefusesExpiredReceiptNewWakeAndStoreGenerationChange() throws {
        let store = TestPrivateDataStore()
        let persistence = SleepRecordPersistence(defaults: store)
        let (_, undo) = try finishNap(using: persistence)
        XCTAssertFalse(undo.apply(at: undo.expires, persistence: persistence))
        XCTAssertFalse(undo.apply(at: now.addingTimeInterval(-1), persistence: persistence))
        let generation = store.generationToken
        store.generationToken = UUID()
        XCTAssertFalse(undo.apply(at: now, persistence: persistence))
        store.generationToken = generation
        let wake = DailyWakeRecord(day: calendar.startOfDay(for: now), wakeTime: now.addingTimeInterval(-3600))
        XCTAssertTrue(DailyWakeRecordPersistence(defaults: store).save([wake]))
        XCTAssertFalse(undo.isCurrent(in: TrustedObservationAdapter(defaults: store).snapshot(calendar: calendar), at: now))
        XCTAssertFalse(undo.apply(at: now, persistence: persistence))
        XCTAssertEqual(persistence.load()?.first?.observedEnd, now)
    }

    func testConcurrentSettlingAndNewSleepChangesPreventReopening() throws {
        let persistence = SleepRecordPersistence(defaults: TestPrivateDataStore())
        let (parent, undo) = try finishNap(using: persistence)
        let records = try XCTUnwrap(persistence.load())
        let finished = try XCTUnwrap(records.first)
        var edit = SleepRecordingDraft(defaultDate: parent.date, editing: finished, now: now)
        edit.settling = .manual(minutes: 5)
        let changed = try XCTUnwrap(edit.record(kind: .dayNap, editing: finished, now: now))
        XCTAssertTrue(persistence.saveRecording(changed, now: now))
        let latest = TrustedObservationAdapter(defaults: persistence.defaults).snapshot(calendar: calendar)
        XCTAssertFalse(undo.isCurrent(in: latest, at: now))
        XCTAssertFalse(undo.apply(at: now, persistence: persistence))
        XCTAssertEqual(persistence.load()?.first?.settling, .manual(minutes: 5))
        let newSleep = SleepRecord(date: now.addingTimeInterval(60), duration: 0, isOngoing: true)
        XCTAssertTrue(persistence.save(records + [newSleep]))
        XCTAssertFalse(undo.apply(at: now.addingTimeInterval(120), persistence: persistence))
        XCTAssertEqual(persistence.load()?.first?.observedEnd, now)
    }

    func testFinishCannotOfferUndoWhenItWouldOverlapAnotherSleep() throws {
        let persistence = SleepRecordPersistence(defaults: TestPrivateDataStore())
        let nap = SleepRecord(date: now.addingTimeInterval(-1800), duration: 0, isOngoing: true)
        let later = SleepRecord(date: now.addingTimeInterval(-300), duration: 3)
        XCTAssertTrue(persistence.save([nap, later]))
        let records = try XCTUnwrap(persistence.load())
        let parent = try XCTUnwrap(records.first)
        let end = now.addingTimeInterval(-600)
        var completion = NapCompletionDraft(parent: parent, now: end, calendar: calendar)
        XCTAssertTrue(completion.submit(records: records, now: now, save: { record in
            guard persistence.saveRecording(record, now: self.now) else { return false }
            XCTAssertNil(HomeSleepUndo.capture(record, previous: parent, now: self.now, persistence: persistence))
            return true
        }, dismiss: {}))
        XCTAssertEqual(persistence.load()?.first?.observedEnd, end)
    }

    func testOnlyTheNewNightBreakCanBeUndone() throws {
        let persistence = SleepRecordPersistence(defaults: TestPrivateDataStore())
        let night = SleepRecord(date: now.addingTimeInterval(-7200), duration: 0, kind: .nightSleep, isOngoing: true)
        let earlier = SleepRecord(date: now.addingTimeInterval(-3600), duration: 9, kind: .break, parentNapID: night.id)
        XCTAssertTrue(persistence.save([night, earlier]))
        let records = try XCTUnwrap(persistence.load())
        let parent = try XCTUnwrap(records.first)
        var draft = AwakeBreakDraft(parent: parent, now: now)
        draft.start = now.addingTimeInterval(-720)
        draft.end = now
        var submit = RecordingSubmission()
        var receipt: HomeSleepUndo?
        submit.submit(draft: draft, existing: records, now: now, save: { record in
            guard persistence.saveRecording(record, now: self.now) else { return false }
            receipt = HomeSleepUndo.capture(record, previous: parent, now: self.now, persistence: persistence)
            return true
        }, dismiss: {})
        let undo = try XCTUnwrap(receipt)
        XCTAssertTrue(undo.isBreak)
        XCTAssertEqual(undo.breakStart, draft.start)
        XCTAssertEqual(undo.expires, now.addingTimeInterval(300))
        XCTAssertTrue(undo.apply(at: now.addingTimeInterval(20), persistence: persistence))
        let remaining = try XCTUnwrap(persistence.load())
        XCTAssertEqual(remaining.map(SleepRecordVersion.init), records.map(SleepRecordVersion.init))
        XCTAssertFalse(undo.apply(at: now.addingTimeInterval(21), persistence: persistence))
    }
}
