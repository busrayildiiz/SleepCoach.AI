import XCTest
@testable import BabySleepTracker

final class RecordingIntervalPresentationTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)
    private var now: Date { start.addingTimeInterval(10 * 3600) }

    private func awake(_ parent: SleepRecord, offset: Int, minutes: Int) -> SleepRecord {
        SleepRecord(date: parent.date.addingTimeInterval(Double(offset) * 60), duration: minutes,
                    kind: .break, parentNapID: parent.id)
    }

    func testExistingAndProposedAwakeHaveDistinctGeometryAndAccountingNet() throws {
        let parent = SleepRecord(date: start, duration: 480, kind: .nightSleep)
        let existing = [awake(parent, offset: 30, minutes: 10), awake(parent, offset: 120, minutes: 20)]
        let proposed = awake(parent, offset: 300, minutes: 5)
        let result = try XCTUnwrap(RecordingIntervalPresentation(parent: parent, existing: existing,
                                                                 proposed: proposed, now: now))
        XCTAssertEqual(result.netMinutes, 445)
        XCTAssertTrue(result.segments.contains { $0.kind == .awake })
        XCTAssertTrue(result.segments.contains { $0.kind == .proposedAwake })
        XCTAssertEqual(result.segments.first?.startFraction, 0)
        XCTAssertEqual(result.segments.last?.endFraction, 1)
        XCTAssertEqual(result.segments.reduce(0) { $0 + $1.endFraction - $1.startFraction }, 1, accuracy: 0.000001)
    }

    func testOverlappingLegacyAwakeIntervalsUseTheExistingUnionRule() throws {
        let parent = SleepRecord(date: start, duration: 60)
        let existing = [awake(parent, offset: 10, minutes: 20), awake(parent, offset: 20, minutes: 20)]
        let result = try XCTUnwrap(RecordingIntervalPresentation(parent: parent, existing: existing,
                                                                 proposed: nil, now: now))
        XCTAssertEqual(result.netMinutes, 30)
        let awakeFraction = result.segments.filter { $0.kind == .awake }
            .reduce(0) { $0 + $1.endFraction - $1.startFraction }
        XCTAssertEqual(awakeFraction, 0.5, accuracy: 0.000001)
    }

    func testNightEditorListsOnlySavedBreaksInTimeOrderAcrossMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-31T22:30:00Z"))
        let night = SleepRecord(date: start, duration: 480, kind: .nightSleep)
        let first = awake(night, offset: 85, minutes: 12)
        let last = awake(night, offset: 240, minutes: 25)
        let other = awake(SleepRecord(date: start, duration: 480), offset: 60, minutes: 5)
        let session = SavedSleepSession(parent: night, records: [last, night, other, first],
                                        now: start.addingTimeInterval(9 * 3600), calendar: calendar)
        XCTAssertEqual(session.breaks.map(\.id), [first.id, last.id])
        XCTAssertEqual(session.end, start.addingTimeInterval(8 * 3600))
        XCTAssertEqual(session.net, 443)
    }

    func testMidnightCrossingUsesElapsedSessionTimeRatherThanClockModulo() throws {
        let midnight = ISO8601DateFormatter().date(from: "2023-11-15T00:00:00Z")!
        let parent = SleepRecord(date: midnight.addingTimeInterval(-3600), duration: 480, kind: .nightSleep)
        let proposed = awake(parent, offset: 90, minutes: 15)
        let result = try XCTUnwrap(RecordingIntervalPresentation(parent: parent, existing: [], proposed: proposed,
                                                                 now: midnight.addingTimeInterval(8 * 3600)))
        let selected = try XCTUnwrap(result.segments.first { $0.kind == .proposedAwake })
        XCTAssertEqual(selected.startFraction, 90.0 / 480, accuracy: 0.000001)
        XCTAssertEqual(selected.endFraction, 105.0 / 480, accuracy: 0.000001)
        XCTAssertEqual(result.netMinutes, 465)
    }

    func testOngoingUnknownEndAndFutureEndCannotBeRenderedAsCompletedSessions() {
        let ongoing = SleepRecord(date: start, duration: 0, kind: .nightSleep, isOngoing: true)
        let unknown = SleepRecord(date: start, duration: 0)
        let future = SleepRecord(date: start, duration: 24 * 60)
        for parent in [ongoing, unknown, future] {
            XCTAssertNil(RecordingIntervalPresentation(parent: parent, existing: [], proposed: nil, now: now))
        }
    }

    func testEditingBreakReplacesItsStoredGeometryWithoutDoubleCounting() throws {
        let parent = SleepRecord(date: start, duration: 60)
        let original = awake(parent, offset: 10, minutes: 20)
        let proposed = awake(parent, offset: 15, minutes: 5)
        let result = try XCTUnwrap(RecordingIntervalPresentation(parent: parent, existing: [original], proposed: proposed,
                                                                 editingID: original.id, now: now))
        XCTAssertEqual(result.netMinutes, 55)
        XCTAssertFalse(result.segments.contains { $0.kind == .awake })
    }

    func testForeignBreaksAreIgnoredAndLegacyBoundsAreClipped() throws {
        let parent = SleepRecord(date: start, duration: 60)
        let other = SleepRecord(date: start, duration: 60)
        let existing = [awake(parent, offset: -10, minutes: 20), awake(other, offset: 20, minutes: 10)]
        let result = try XCTUnwrap(RecordingIntervalPresentation(parent: parent, existing: existing,
                                                                 proposed: nil, now: now))
        XCTAssertEqual(result.netMinutes, 50)
        XCTAssertTrue(result.segments.allSatisfy { $0.startFraction >= 0 && $0.endFraction <= 1 })
    }

    func testBreakPreviewDistinguishesPendingFromCompletedAndInvalid() {
        let calendar = Calendar(identifier: .gregorian)
        let active = SleepRecord(date: start, duration: 0, kind: .nightSleep, isOngoing: true)
        let ongoing = AwakeBreakDraft(parent: active, now: now)
        guard case .pending = AwakeBreakPreview(draft: ongoing, existing: [], records: [active],
                                               now: now, calendar: calendar) else {
            return XCTFail("A break cannot complete its parent or preview a final total.")
        }
        let nap = SleepRecord(date: start, duration: 60)
        let draft = AwakeBreakDraft(parent: nap, now: now)
        let existing = awake(nap, offset: 0, minutes: 10)
        guard case .invalid(let message) = AwakeBreakPreview(draft: draft, existing: [existing],
                records: [nap, existing], now: now, calendar: calendar) else {
            return XCTFail("Do not show the saved total for an overlapping draft.")
        }
        XCTAssertEqual(message, draft.validationMessage(existing: [existing], now: now))
        guard case .completed(let preview, let end) = AwakeBreakPreview(draft: draft, existing: [],
                records: [nap], now: now, calendar: calendar) else { return XCTFail("Missing net sleep") }
        XCTAssertEqual(end, nap.observedEnd)
        XCTAssertEqual(preview.netMinutes, 55)
    }

    func testBreakPreviewOfOvernightEditDeductsOtherBreaksOnlyOnce() throws {
        let midnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "2023-11-15T00:00:00Z"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let night = SleepRecord(date: midnight.addingTimeInterval(-3600), duration: 480, kind: .nightSleep)
        let original = awake(night, offset: 50, minutes: 20)
        let other = awake(night, offset: 120, minutes: 10)
        let clock = midnight.addingTimeInterval(8 * 3600)
        var edit = AwakeBreakDraft(parent: night, editing: original, now: clock)
        edit.start = midnight.addingTimeInterval(-300)
        edit.end = midnight.addingTimeInterval(600)
        guard case .completed(let preview, _) = AwakeBreakPreview(draft: edit, existing: [original, other],
                records: [night, original, other], now: clock, calendar: calendar) else {
            return XCTFail("Expected the replacement interval across midnight")
        }
        XCTAssertEqual(preview.netMinutes, 455)
        XCTAssertEqual(preview.segments.filter { $0.kind == .proposedAwake }.count, 1)
        XCTAssertEqual(preview.segments.filter { $0.kind == .awake }.count, 1)
    }

    func testBreakStartRequiresOneMinuteBeforeSessionEndOrNow() {
        let nap = SleepRecord(date: start, duration: 60)
        let live = SleepRecord(date: start, duration: 0, kind: .dayNap, isOngoing: true)
        for parent in [nap, live] {
            let last = (parent.observedEnd ?? now).addingTimeInterval(-60)
            var draft = AwakeBreakDraft(parent: parent, now: now)
            let originalEnd = draft.end
            XCTAssertNil(AwakeBreakPreview.startValidation(draft, existing: [], now: now))
            draft.start = last
            XCTAssertNil(AwakeBreakPreview.startValidation(draft, existing: [], now: now))
            XCTAssertEqual(draft.end, originalEnd)
            draft.start = last.addingTimeInterval(1)
            XCTAssertNotNil(AwakeBreakPreview.startValidation(draft, existing: [], now: now))
            draft.start = start.addingTimeInterval(-1)
            XCTAssertNotNil(AwakeBreakPreview.startValidation(draft, existing: [], now: now))
            draft.start = now.addingTimeInterval(60)
            XCTAssertNotNil(AwakeBreakPreview.startValidation(draft, existing: [], now: now))
            let other = awake(parent, offset: 20, minutes: 5)
            draft.start = other.date.addingTimeInterval(-59)
            XCTAssertNotNil(AwakeBreakPreview.startValidation(draft, existing: [other], now: now))
            draft.start = other.date.addingTimeInterval(-60)
            XCTAssertNil(AwakeBreakPreview.startValidation(draft, existing: [other], now: now))
        }
    }

    func testSessionShowsTimeSinceStartOnlyWhileParentIsCurrent() {
        let calendar = Calendar(identifier: .gregorian)
        let nap = SleepRecord(date: start, duration: 0, kind: .dayNap, isOngoing: true)
        let savedBreak = awake(nap, offset: 20, minutes: 5)
        let records = [nap, savedBreak]
        for minutes in [162, 163, 240] {
            let session = SavedSleepSession(parent: nap, records: records,
                now: start.addingTimeInterval(Double(minutes * 60)), calendar: calendar)
            XCTAssertNil(session.end)
            XCTAssertNil(session.net)
            XCTAssertEqual(session.elapsed, minutes == 240 ? nil : minutes)
            XCTAssertEqual(session.breaks.map(\.id), [savedBreak.id])
        }
    }

    func testSessionUsesOnlySavedBreaksInTimeOrderAndKeepsDraftSeparate() {
        let night = SleepRecord(date: start, duration: 480, kind: .nightSleep)
        let first = awake(night, offset: 60, minutes: 12)
        let last = awake(night, offset: 240, minutes: 18)
        let other = awake(SleepRecord(date: start, duration: 480), offset: 20, minutes: 9)
        let records = [night, last, other, first]
        var draft = AwakeBreakDraft(parent: night, editing: first, now: now)
        draft.end = first.date.addingTimeInterval(5 * 60)
        let session = SavedSleepSession(parent: draft.parent, records: records, now: now, calendar: .current)
        XCTAssertEqual(session.breaks.map(\.id), [first.id, last.id])
        XCTAssertEqual(session.net, 450)
        XCTAssertEqual(session.end, night.observedEnd)
        XCTAssertNil(session.elapsed)
        XCTAssertEqual(draft.netMinutes(existing: [last, first], records: records, now: now), 457)
    }

    func testSessionDoesNotBorrowElapsedFromAnotherRecordOrInventNetSleep() {
        let previous = SleepRecord(date: start, duration: 0, kind: .dayNap, isOngoing: true)
        let current = SleepRecord(date: now.addingTimeInterval(-1200), duration: 0, kind: .dayNap, isOngoing: true)
        let session = SavedSleepSession(parent: previous, records: [previous, current], now: now, calendar: .current)
        XCTAssertNil(session.elapsed)
        XCTAssertNil(session.net)
        XCTAssertTrue(session.breaks.isEmpty)
        let nap = SleepRecord(date: start, duration: 60)
        let unfinished = SleepRecord(date: start.addingTimeInterval(600), duration: 0, kind: .break,
                                     parentNapID: nap.id, isOngoing: true)
        let incomplete = SavedSleepSession(parent: nap, records: [nap, unfinished], now: now, calendar: .current)
        XCTAssertNil(incomplete.net)
        XCTAssertNil(incomplete.elapsed)
        XCTAssertEqual(incomplete.breaks.count, 1)
    }
}
