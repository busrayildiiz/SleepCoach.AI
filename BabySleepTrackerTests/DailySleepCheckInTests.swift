import XCTest
@testable import BabySleepTracker

final class DailySleepCheckInTests: XCTestCase {
    private final class Files: PrivateVaultFiles {
        var data: Data?
        var failWrite = false
        func read() throws -> Data? { data }
        func replace(with ciphertext: Data) throws {
            if failWrite { throw SecureStorageFailure.writeFailed }
            data = ciphertext
        }
        func delete() throws { data = nil }
    }

    private final class Keys: PrivateVaultKeys {
        var key: Data?
        func read() throws -> Data? { key }
        func create(_ proposed: Data) throws -> Data { key = proposed; return proposed }
        func delete() throws { key = nil }
    }

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        return cal
    }

    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 16))!
    }

    private func session(_ store: SecureDataStore) throws -> CheckInSession {
        try CheckInSession(day: now, calendar: calendar, store: store)
    }

    func testSevenOptionalQuestionsAndNoAnswerMeansNoGuidance() {
        var flow = CheckInFlow()
        XCTAssertEqual(flow.questions, [.settling, .feeding, .closeness, .practice, .routine, .waking, .outcome])
        for question in flow.questions {
            XCTAssertEqual(flow.question, question)
            flow.answer(nil)
        }
        XCTAssertNil(flow.question)
        XCTAssertEqual(flow.draft, flow.original)
        XCTAssertNil(flow.draft.guidance)
    }

    func testBackReplacesAnswerAndReviewEditReturnsDirectlyToSummary() {
        var flow = CheckInFlow()
        flow.answer(.difficult)
        flow.back()
        XCTAssertEqual(flow.draft.answers[.settling], .difficult)
        flow.answer(.easy)
        flow.answer(.moreFeeds)
        flow.answer(nil)
        flow.answer(nil)
        flow.answer(nil)
        flow.skipNaps()
        XCTAssertNil(flow.question)
        XCTAssertEqual(flow.draft.answers, [.settling: .easy, .feeding: .moreFeeds])
        flow.edit(.settling)
        flow.answer(nil)
        XCTAssertNil(flow.question)
        XCTAssertEqual(flow.draft.answers, [.feeding: .moreFeeds])
        flow.edit(.outcome)
        flow.back()
        XCTAssertNil(flow.question)
        XCTAssertEqual(flow.draft.answers, [.feeding: .moreFeeds])
    }

    func testNoNapsShortcutOnlyClearsNapAnswers() {
        var flow = CheckInFlow()
        flow.answer(.usualEffort)
        flow.answer(nil)
        flow.answer(nil)
        flow.answer(.communication)
        flow.answer(nil)
        flow.answer(.resettled)
        flow.answer(.wokeContent)
        flow.back()
        flow.back()
        XCTAssertTrue(flow.canSkipNaps)
        flow.skipNaps()
        XCTAssertNil(flow.question)
        XCTAssertEqual(flow.draft.answers, [.settling: .usualEffort, .practice: .communication])
    }

    func testFeedingAloneCannotImplyDevelopmentOrSleepChanges() throws {
        var input = DailySleepCheckIn()
        input.set(.moreFeeds, for: .feeding)
        let note = try XCTUnwrap(input.guidance(comparedWith: input))
        XCTAssertTrue(note.contains("more frequent"))
        XCTAssertFalse(note.contains("skill"))
        XCTAssertFalse(note.contains("settling"))
        input.set(.fewerFeeds, for: .feeding)
        XCTAssertTrue(try XCTUnwrap(input.guidance).contains("less frequent"))
        input.set(nil, for: .feeding)
        XCTAssertNil(input.guidance)
    }

    func testOnlyRepeatedCombinationGetsTwoDayDescription() throws {
        var input = DailySleepCheckIn()
        input.set(.extraAtSleep, for: .closeness)
        input.set(.bothSkills, for: .practice)
        input.set(.difficult, for: .settling)
        input.set(.moreFeeds, for: .feeding)
        let single = try XCTUnwrap(input.guidance(comparedWith: nil))
        XCTAssertTrue(single.contains("new skills"))
        XCTAssertTrue(single.contains("more frequent"))
        XCTAssertFalse(single.contains("Yesterday"))
        XCTAssertTrue(try XCTUnwrap(input.guidance(comparedWith: input)).contains("Yesterday"))
        for question in [DailySleepCheckIn.Question.closeness, .practice, .settling] {
            var partial = input
            partial.set(nil, for: question)
            XCTAssertEqual(input.guidance(comparedWith: partial), single)
            XCTAssertFalse(try XCTUnwrap(partial.guidance(comparedWith: input)).contains("Yesterday"))
        }
        input.set(.noNewSkill, for: .practice)
        XCTAssertFalse(try XCTUnwrap(input.guidance(comparedWith: input)).contains("skill"))
    }

    func testNapOutcomeSeparatesInterruptionFromSleepiness() throws {
        var input = DailySleepCheckIn()
        input.set(.napEnded, for: .waking)
        input.set(.wokeTired, for: .outcome)
        XCTAssertTrue(try XCTUnwrap(input.guidance).contains("sleepiness"))
        input.set(.cutShort, for: .outcome)
        XCTAssertTrue(try XCTUnwrap(input.guidance).contains("interrupted"))
        XCTAssertFalse(try XCTUnwrap(input.guidance).contains("45 minutes"))
    }

    func testEarlierSixQuestionCheckInStillOpensAndCanBeEdited() throws {
        let data = Data(#"{"answers":["cues","early","mood","sleepy","ending","spontaneous"]}"#.utf8)
        let prior = try JSONDecoder().decode(DailySleepCheckIn.self, from: data)
        var flow = CheckInFlow(prior)
        XCTAssertEqual(flow.questions, [.settling, .cues, .routine, .waking, .mood, .ending])
        flow.edit(.mood)
        flow.answer(.rested)
        XCTAssertEqual(flow.draft.answers, [.cues: .early, .mood: .rested, .ending: .spontaneous])
    }

    func testInvalidChoiceCannotAdvanceOrBeStored() {
        var flow = CheckInFlow()
        flow.answer(.napEnded)
        XCTAssertEqual(flow.question, .settling)
        XCTAssertTrue(flow.draft.answers.isEmpty)
    }

    func testEveryChoiceRoundTripsAndInterruptionTakesPriorityOverWakeTiming() throws {
        for question in DailySleepCheckIn.Question.allCases {
            for answer in question.options {
                var input = DailySleepCheckIn()
                input.set(answer, for: question)
                let data = try JSONEncoder().encode(input)
                let decoded = try JSONDecoder().decode(DailySleepCheckIn.self, from: data)
                XCTAssertEqual(decoded, input)
                XCTAssertNotNil(decoded.guidance)
            }
        }
        var input = DailySleepCheckIn()
        input.set(.napEnded, for: .waking)
        input.set(.sleepy, for: .mood)
        XCTAssertTrue(try XCTUnwrap(input.guidance).contains("45 minutes"))
        input.set(.interrupted, for: .ending)
        input.set(.differentDay, for: .routine)
        let notes = try XCTUnwrap(input.guidance)
        XCTAssertTrue(notes.contains("interrupted"))
        XCTAssertTrue(notes.contains("routine"))
        XCTAssertFalse(notes.contains("45 minutes"))
    }

    @MainActor func testPartialSaveReloadEditAndRemovePreserveRecords() throws {
        let files = Files()
        let store = SecureDataStore(files: files, keys: Keys())
        let original = Data([3, 2, 1])
        try store.write(["sleepRecords": original])
        var input = DailySleepCheckIn()
        input.set(.difficult, for: .settling)
        try session(store).save(input, now: now, calendar: calendar, store: store)
        store.reload()
        let loaded = try session(store)
        XCTAssertEqual(loaded.saved, input)
        var edit = CheckInFlow(loaded.saved)
        XCTAssertNil(edit.question)
        edit.edit(.settling)
        edit.answer(.easy)
        XCTAssertEqual(try session(store).saved, input)
        try loaded.save(edit.draft, now: now, calendar: calendar, store: store)
        XCTAssertEqual(try session(store).saved.answers, [.settling: .easy])
        try session(store).save(.init(), now: now, calendar: calendar, store: store)
        XCTAssertTrue(try session(store).saved.answers.isEmpty)
        XCTAssertEqual(store.data(forKey: "sleepRecords"), original)
    }

    @MainActor func testSkipAllWritesNothingAndMidnightPreventsCrossDaySave() throws {
        let files = Files()
        let store = SecureDataStore(files: files, keys: Keys())
        let before = files.data
        let first = try session(store)
        try first.save(.init(), now: now, calendar: calendar, store: store)
        XCTAssertEqual(files.data, before)
        var input = DailySleepCheckIn()
        input.set(.early, for: .cues)
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: first.day))
        XCTAssertThrowsError(try first.save(input, now: tomorrow, calendar: calendar, store: store))
        try first.save(input, now: tomorrow.addingTimeInterval(-1), calendar: calendar, store: store)
        XCTAssertTrue(try CheckInSession(day: tomorrow, calendar: calendar, store: store).saved.answers.isEmpty)
    }

    @MainActor func testConcurrentEditAndErasureRejectOldDraft() throws {
        let store = SecureDataStore(files: Files(), keys: Keys())
        let old = try session(store)
        var input = DailySleepCheckIn()
        input.set(.rested, for: .mood)
        try session(store).save(input, now: now, calendar: calendar, store: store)
        XCTAssertThrowsError(try old.save(.init(), now: now, calendar: calendar, store: store))
        XCTAssertEqual(try session(store).saved, input)
        try store.eraseAll()
        XCTAssertThrowsError(try old.save(input, now: now, calendar: calendar, store: store))
        XCTAssertNil(try session(store).saved.guidance)
    }

    @MainActor func testWriteFailureDoesNotPublishDraft() throws {
        let files = Files()
        let store = SecureDataStore(files: files, keys: Keys())
        var input = DailySleepCheckIn()
        input.set(.early, for: .cues)
        files.failWrite = true
        XCTAssertThrowsError(try session(store).save(input, now: now, calendar: calendar, store: store))
        XCTAssertFalse(store.isAvailable)
        files.failWrite = false
        store.reload()
        XCTAssertTrue(try session(store).saved.answers.isEmpty)
    }
}
