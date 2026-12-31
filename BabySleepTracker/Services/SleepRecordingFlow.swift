import Foundation

extension Notification.Name {
    /// Ephemeral presentation confirmation; never stored or used by learning/accounting.
    static let sleepStillSleepingConfirmed = Notification.Name("sleepStillSleepingConfirmed")
}

/// A gap is identified by its neighboring observations, never by a nap number.
/// An open right boundary follows the clock until another sleep starts.
struct NapRecordingWindow: Equatable {
    let calendar: Calendar
    let start: Date
    let nextSleep: Date?
    let afterID: String
    let beforeID: String?

    func end(at now: Date) -> Date { min(nextSleep ?? now, now) }

    func allowsLiveStart(_ proposed: Date, now: Date) -> Bool {
        nextSleep == nil && proposed > start && proposed <= now && calendar.isDate(start, inSameDayAs: now)
    }

    func contains(start proposed: Date, end: Date, now: Date) -> Bool {
        proposed >= start && end <= self.end(at: now) && end.timeIntervalSince(proposed) >= 60 &&
            calendar.isDate(proposed, inSameDayAs: start) && calendar.isDate(end, inSameDayAs: start)
    }
}

/// The attempt starts before sleep. Only the observed onset counts as sleep.
struct SleepRecordingDraft {
    var settling: SettlingTime?

    mutating func fellAsleep(started: Date, at onset: Date) -> Bool {
        guard started <= onset, backfillCalendar == nil, completionCalendar == nil,
              napWindow.map({ $0.allowsLiveStart(onset, now: onset) && started >= $0.start }) ?? true
        else { return false }
        start = onset
        isOngoing = true
        settling = .live(started: started)
        return true
    }

    var start: Date {
        didSet {
            if start != oldValue {
                hasConfirmedNapTimes = false
                hasConfirmedBackfillTimes = false
            }
        }
    }
    var end: Date {
        didSet {
            if end != oldValue {
                confirmedEnd = nil
                hasConfirmedNapTimes = false
                hasConfirmedBackfillTimes = false
            }
        }
    }
    var isOngoing: Bool {
        didSet {
            if isOngoing != oldValue {
                hasConfirmedBackfillTimes = false
                hasConfirmedNapTimes = false
            }
            if isOngoing {
                confirmedEnd = nil
                hasConfirmedNapTimes = false
            }
        }
    }
    let requiresNapTimeConfirmation: Bool
    let napWindow: NapRecordingWindow?
    let backfillCalendar: Calendar?
    private(set) var hasConfirmedNapTimes = false
    private(set) var hasConfirmedBackfillTimes = false
    private let observationID: UUID
    private let creationIntent: ObservationCreationIntent?
    private let initialStart: Date
    private var initialEnd: Date
    private var nightCompletionIntent: ObservationCreationIntent? = nil
    private var confirmedEnd: Date?
    private(set) var completionCalendar: Calendar?
    private(set) var requiresEndConfirmation = false
    var hasConfirmedEnd: Bool { confirmedEnd == end }
    var isReadyToSubmit: Bool {
        if requiresNapTimeConfirmation && !hasConfirmedNapTimes { return false }
        if backfillCalendar != nil && !hasConfirmedBackfillTimes { return false }
        return isOngoing || !requiresEndConfirmation || hasConfirmedEnd
    }

    // Only the new manual-entry screen works at minute precision. Establish the
    // baseline here so a prefilled time never counts as an observed picker edit.
    static func newEntry(defaultDate: Date, now: Date, calendar: Calendar) -> Self {
        Self(defaultDate: RecordingEndpointSelection.minute(defaultDate, calendar: calendar),
             now: RecordingEndpointSelection.minute(now, calendar: calendar))
    }

    init(defaultDate: Date, editing: SleepRecord? = nil, now: Date = Date(),
         requiresNapTimeConfirmation: Bool = false, backfillCalendar: Calendar? = nil,
         napWindow: NapRecordingWindow? = nil) {
        settling = editing?.settling
        self.napWindow = napWindow
        self.requiresNapTimeConfirmation = requiresNapTimeConfirmation || napWindow != nil
        self.backfillCalendar = backfillCalendar.map(DaytimeReviewWindow.capture)
        observationID = editing?.id ?? UUID()
        creationIntent = ObservationCreationIntent(recordID: observationID)
        if let window = napWindow {
            let upper = window.end(at: now)
            let minute = window.calendar.dateInterval(of: .minute, for: upper)?.start ?? upper
            end = minute.timeIntervalSince(window.start) >= 60 ? minute : upper
            start = max(window.start, end.addingTimeInterval(-3600))
        } else {
            start = editing?.date ?? min(defaultDate, now.addingTimeInterval(-3600))
            end = editing.map { $0.observedEnd ?? $0.date } ?? min(start.addingTimeInterval(3600), now)
        }
        initialStart = start
        initialEnd = end
        isOngoing = editing?.isOngoing ?? false
    }

    /// Presentation draft only; Cancel never changes the stored ongoing session.
    mutating func prepareForEnding(at now: Date, calendar: Calendar? = nil, requireConfirmation: Bool = false) {
        guard isOngoing else { return }
        isOngoing = false
        end = now
        initialEnd = end
        completionCalendar = calendar.map(DaytimeReviewWindow.capture)
        requiresEndConfirmation = requireConfirmation
        if nightCompletionIntent == nil { nightCompletionIntent = ObservationCreationIntent(recordID: UUID()) }
    }
    mutating func confirmObservedEnd(now: Date) {
        guard nightCompletionIntent != nil, !isOngoing, validationMessage(now: now) == nil else { return }
        confirmedEnd = end
    }

    /// Acknowledges the displayed interval for saving. Timestamp provenance follows the capture rules.
    mutating func confirmObservedNapTimes(now: Date) {
        guard requiresNapTimeConfirmation, !isOngoing || napWindow != nil, validationMessage(now: now) == nil else { return }
        hasConfirmedNapTimes = true
    }

    mutating func confirmBackfilledNightTimes(now: Date) {
        guard backfillCalendar != nil, validationMessage(now: now) == nil else { return }
        hasConfirmedBackfillTimes = true
    }

    mutating func applyEndSelection(_ selection: RecordingEndpointSelection) {
        if selection.hasChanged { confirmedEnd = nil }
        end = selection.value
    }

    var requiresExplicitCancellation: Bool {
        creationIntent?.requiresExplicitCancellation == true || nightCompletionIntent?.requiresExplicitCancellation == true
    }
    @discardableResult
    func abandon() -> Bool {
        let recording = creationIntent?.abandon() ?? true
        let completion = nightCompletionIntent?.abandon() ?? true
        return recording && completion
    }

    func validationMessage(now: Date) -> String? {
        if let napWindow {
            if isOngoing && !napWindow.allowsLiveStart(start, now: now) {
                return "Choose a start after the last wake and no later than now."
            }
            if !isOngoing && !napWindow.contains(start: start, end: end, now: now) {
                return "Choose a nap of at least one minute within the selected awake time."
            }
        }
        if let settling, settling.start(before: start) == nil {
            return "Check the settling time or remove it. Settling must start before or at sleep onset."
        }
        if start > now { return "Start must not be in the future." }
        if !isOngoing && end.timeIntervalSince(start) < 60 {
            return "End must be at least one minute after start. Check both dates for overnight sleep."
        }
        if !isOngoing && end > now { return "End must not be in the future." }
        return nil
    }

    func record(kind: SleepKind, editing: SleepRecord? = nil, now: Date) -> SleepRecord? {
        guard kind != .break, isReadyToSubmit, validationMessage(now: now) == nil else { return nil }
        if napWindow != nil, kind != .dayNap || editing != nil { return nil }
        if backfillCalendar != nil, kind != .nightSleep || editing != nil { return nil }
        if nightCompletionIntent != nil, let editing, (kind != editing.kind || start != editing.date) {
            // The command still validates the exact original start for all direct submissions.
            if completionCalendar != nil { return nil }
        }
        let unchangedOngoing = editing.flatMap { original in
            isOngoing && original.isOngoing && original.date == start && original.kind == kind ? original : nil
        }
        var record = SleepRecord(
            id: observationID, date: start,
            duration: isOngoing ? (unchangedOngoing?.duration ?? 0) : Int(end.timeIntervalSince(start) / 60),
            kind: kind, parentNapID: editing?.parentNapID, isOngoing: isOngoing,
            createdAt: editing?.createdAt ?? now, endDate: isOngoing ? unchangedOngoing?.endDate : end,
            settling: settling
        )
        record.recordingDraft = true
        record.settlingBaseline = editing?.settling
        record.recordingBaseline = editing.map(ObservationProvenance.sleepIdentity)
        record.recordingRevision = editing?.persistedRevision
        record.creationIntent = creationIntent
        record.nightCompletionIntent = nightCompletionIntent
        record.recordingCalendar = completionCalendar ?? backfillCalendar
        return record
    }

    fileprivate func captureForSubmission(_ record: SleepRecord, editing: SleepRecord?) -> SleepObservationCapture? {
        // Save is an actual observation submission only when applicable boundaries were
        // deliberately entered. Constructors and automatic End Sleep prefills never attest.
        if backfillCalendar != nil, hasConfirmedBackfillTimes {
            return SleepObservationCapture(record: record, previous: nil, confirmsStart: true)
        }
        if nightCompletionIntent != nil, hasConfirmedEnd, !isOngoing, start == initialStart {
            return SleepObservationCapture(record: record, previous: editing, confirmsStart: false)
        }
        if (start != initialStart && (isOngoing || end != initialEnd)) ||
            (editing?.isOngoing == true && start == initialStart && end != initialEnd) {
            return SleepObservationCapture(record: record, previous: editing, confirmsStart: start != initialStart)
        }
        return nil
    }
}

/// An end-only draft for an existing nap. Opening or dismissing it never records a wake.
struct NapCompletionDraft {
    let parent: SleepRecord
    let calendar: Calendar
    private var recording: SleepRecordingDraft
    private var submission = RecordingSubmission()
    private var invalidLocalTime = false

    var end: Date { recording.end }
    var isSubmitted: Bool { submission.isSubmitted }
    var requiresExplicitCancellation: Bool { recording.requiresExplicitCancellation }

    init(parent: SleepRecord, now: Date, calendar: Calendar) {
        self.parent = parent
        let capturedCalendar = DaytimeReviewWindow.capture(calendar)
        self.calendar = capturedCalendar
        var draft = SleepRecordingDraft(defaultDate: parent.date, editing: parent, now: now)
        draft.prepareForEnding(at: now, calendar: capturedCalendar, requireConfirmation: true)
        recording = draft
    }

    mutating func selectEnd(_ value: Date, changesDay: Bool) {
        let day = changesDay ? value : end
        let time = changesDay ? end : value
        guard let selected = RecordingEndpointSelection.combine(day: day, time: time,
                preserving: end, calendar: calendar) else {
            invalidLocalTime = true
            return
        }
        var selection = RecordingEndpointSelection(end)
        selection.select(selected)
        recording.applyEndSelection(selection)
        invalidLocalTime = false
    }

    func validationMessage(records: [SleepRecord], now: Date) -> String? {
        guard parent.kind == .dayNap, parent.isOngoing,
              let current = records.first(where: { $0.id == parent.id }),
              SleepRecordVersion(parent).matches(current) else {
            return "This nap has changed or is no longer open. Close this sheet and review the current record."
        }
        if invalidLocalTime { return "Choose a valid local time for this date." }
        if let message = recording.validationMessage(now: now) { return message }
        let exceedsEnd = records.contains { record in
            record.kind == .break && record.parentNapID == parent.id &&
                record.observedEnd.map { $0 > end } == true
        }
        if exceedsEnd { return "Choose an end time after the last awake break, or edit that break first." }
        return nil
    }

    /// Save explicitly confirms only the selected end; the original start retains its provenance.
    @discardableResult
    mutating func submit(records: [SleepRecord], now: Date, save: (SleepRecord) -> Bool,
                         dismiss: () -> Void) -> Bool {
        guard !submission.isSubmitted else { return true }
        guard validationMessage(records: records, now: now) == nil else { return false }
        recording.confirmObservedEnd(now: now)
        submission.submit(draft: recording, kind: .dayNap, editing: parent, now: now,
                          save: save, dismiss: dismiss)
        return submission.isSubmitted
    }

    @discardableResult
    func abandon() -> Bool { recording.abandon() }
}

struct RecordingEndpointSelection {
    private(set) var value: Date
    private(set) var hasChanged = false

    init(_ value: Date) { self.value = value }

    mutating func select(_ newValue: Date) {
        if value != newValue { hasChanged = true }
        value = newValue
    }

    static func minute(_ date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .minute, for: date)?.start ?? date
    }

    /// A horizontal adjustment can cross a clock change, but never the selected
    /// local date. Leaving the ruler in place preserves a recorded timestamp.
    static func adjustedMinute(_ date: Date, by amount: Int, calendar: Calendar) -> Date? {
        guard amount != 0 else { return date }
        let anchor = minute(date, calendar: calendar)
        guard let next = calendar.date(byAdding: .minute, value: amount, to: anchor),
              calendar.isDate(next, inSameDayAs: date) else { return nil }
        return next
    }

    static func combine(day: Date, time: Date, preserving existing: Date, calendar: Calendar) -> Date? {
        let components = calendar.dateComponents([.hour, .minute], from: time)
        guard let hour = components.hour, let minute = components.minute else { return nil }
        let zone = calendar.timeZone
        let selectedOffset = calendar.isDate(time, inSameDayAs: day) ? zone.secondsFromGMT(for: time) : nil
        if calendar.isDate(day, inSameDayAs: existing),
           components == calendar.dateComponents([.hour, .minute], from: existing),
           selectedOffset.map({ $0 == zone.secondsFromGMT(for: existing) }) ?? true {
            return existing
        }

        // Actual picker edits have minute precision. Preserve the selected offset in a fold
        // when the picker supplies it, and reject nonexistent local times in a gap.
        let scope = calendar.startOfDay(for: day)
        func resolve(_ repeated: Calendar.RepeatedTimePolicy) -> Date? {
            guard let result = calendar.nextDate(after: scope.addingTimeInterval(-1),
                     matching: DateComponents(hour: hour, minute: minute, second: 0),
                     matchingPolicy: .strict, repeatedTimePolicy: repeated),
                  calendar.isDate(result, inSameDayAs: day) else { return nil }
            return result
        }
        guard let first = resolve(.first) else { return nil }
        if let selectedOffset, selectedOffset != zone.secondsFromGMT(for: first),
           let last = resolve(.last), zone.secondsFromGMT(for: last) == selectedOffset {
            return last
        }
        return first
    }
}

struct AwakeBreakDraft {
    let parent: SleepRecord
    let editing: SleepRecord?
    private let observationID: UUID
    private let creationIntent: ObservationCreationIntent?
    private let initialStart: Date
    private let initialEnd: Date
    private enum EndSource { case suggested, clock, duration }
    private var endSource: EndSource = .suggested
    var start: Date
    var end: Date {
        didSet { if end != oldValue { endSource = .clock } }
    }
    var requiresExplicitCancellation: Bool { creationIntent?.requiresExplicitCancellation == true }
    @discardableResult
    func abandon() -> Bool { creationIntent?.abandon() ?? true }

    init(parent: SleepRecord, editing: SleepRecord? = nil, now: Date = Date()) {
        self.parent = parent
        self.editing = editing
        observationID = editing?.id ?? UUID()
        creationIntent = ObservationCreationIntent(recordID: observationID)
        start = editing?.date ?? parent.date
        end = editing.map { $0.observedEnd ?? $0.date }
            ?? min(parent.date.addingTimeInterval(300), parent.observedEnd ?? now, now)
        initialStart = start
        initialEnd = end
    }

    enum DurationChange {
        case preset(Int)
        case step(Int)
    }

    /// Move both endpoints together. Keeping the exact interval avoids losing
    /// seconds from an existing break or changing its length across midnight.
    func movingStart(to date: Date) -> Self {
        guard date != start else { return self }
        var copy = self
        copy.start = date
        copy.end = date.addingTimeInterval(end.timeIntervalSince(start))
        // A duration is relative to the start. An explicitly chosen clock time is not.
        copy.endSource = endSource == .duration ? .duration : .suggested
        return copy
    }

    func changingDuration(_ change: DurationChange, existing: [SleepRecord], now: Date) -> Self? {
        var copy = self
        switch change {
        case .preset(let minutes): copy.end = start.addingTimeInterval(TimeInterval(minutes) * 60)
        case .step(let minutes): copy.end = end.addingTimeInterval(TimeInterval(minutes) * 60)
        }
        copy.endSource = .duration
        return copy.validationMessage(existing: existing, now: now) == nil ? copy : nil
    }

    func validationMessage(existing: [SleepRecord], now: Date) -> String? {
        guard parent.kind != .break, parent.isOngoing || parent.observedEnd != nil else {
            return "Choose a valid sleep session first."
        }
        guard start >= parent.date, end <= (parent.observedEnd ?? now), end <= now else {
            return "The awake break must stay within this sleep session and not extend into the future."
        }
        guard end.timeIntervalSince(start) >= 60 else {
            return "End must be at least one minute after start."
        }
        let overlaps = existing.contains { record in
            guard record.id != editing?.id, record.kind == .break, record.parentNapID == parent.id,
                  let existingEnd = record.observedEnd else { return false }
            return start < existingEnd && record.date < end
        }
        return overlaps ? "This interval overlaps an existing awake break. Review its start and end." : nil
    }

    func record(existing: [SleepRecord], now: Date) -> SleepRecord? {
        guard validationMessage(existing: existing, now: now) == nil else { return nil }
        var record = SleepRecord(id: observationID, date: start,
                           duration: Int(end.timeIntervalSince(start) / 60), kind: .break,
                           parentNapID: parent.id, createdAt: editing?.createdAt ?? now, endDate: end)
        record.recordingDraft = true
        record.recordingBaseline = editing.map(ObservationProvenance.sleepIdentity)
        record.recordingRevision = editing?.persistedRevision
        record.creationIntent = creationIntent
        record.parentBaseline = ObservationProvenance.sleepIdentity(parent)
        record.parentRevision = parent.persistedRevision
        return record
    }

    fileprivate func captureForSubmission(_ record: SleepRecord) -> SleepObservationCapture? {
        guard start != initialStart, end != initialEnd, endSource != .suggested else { return nil }
        return SleepObservationCapture(record: record, previous: editing, confirmsStart: true,
                                       intent: "parent-entered-awake-break-v1")
    }

    func netMinutes(existing: [SleepRecord], records: [SleepRecord]? = nil, now: Date, calendar: Calendar = .current) -> Int? {
        let stored = records ?? ([parent] + existing)
        let measured: [SleepRecord]
        if let candidate = record(existing: existing, now: now) {
            measured = stored.filter { $0.id != candidate.id } + [candidate]
        } else {
            measured = stored
        }
        return SleepAccounting(records: measured, now: now, calendar: calendar).completedMinutes(sleepIDs: [parent.id])
    }
}

/// A sheet owns exactly one destination and its required parent payload.
enum RecordingSheet: Identifiable {
    case sleep(editing: SleepRecord?, date: Date)
    case awakeBreak(SleepRecord)

    var id: String {
        switch self {
        case .sleep(let record, let date): return "sleep-\(record?.id.uuidString ?? String(date.timeIntervalSince1970))"
        case .awakeBreak(let parent): return "break-\(parent.id)"
        }
    }
}

/// Latches before callbacks run, so repeated taps cannot save or dismiss twice.
struct RecordingSubmission {
    private(set) var isSubmitted = false

    /// Captures a deliberate awake observation against the store's current night
    /// context. No sleep, wake boundary or learning evidence is persisted.
    static func confirmStillAwake(on day: Date, evaluation: SleepEvaluation,
                                  defaults: any PrivateDataStore) -> StillAwakeObservation? {
        let evidence = TrustedObservationAdapter(defaults: defaults).snapshot(includeDaytime: false, calendar: evaluation.calendar)
        guard evidence.storageIsReadable else { return nil }
        let records = evidence.sleeps.map(\.record)
        let wakes = evidence.wakes.map(\.record)
        guard SleepStateCalculator.assess(records: records, wakes: wakes, evaluation: evaluation)
            .dayBoundary == .missingNight(day) else { return nil }
        return StillAwakeObservation(day: day, at: evaluation, records: records, wakes: wakes)
    }

    /// An unchanged ongoing observation can be reconfirmed without a persistence transaction.
    static func confirmStillSleeping(_ expected: SleepRecordVersion, now: Date, persistence: SleepRecordPersistence,
                                     instant: ContinuousClock.Instant = .now) -> Bool {
        guard let current = persistence.load()?.first(where: { $0.id == expected.id }),
              current.isOngoing, current.date <= now, expected.matches(current) else { return false }
        let confirmation = StillSleepingConfirmation(record: current, date: now, instant: instant)
        NotificationCenter.default.post(name: .sleepStillSleepingConfirmed, object: current.id,
                                        userInfo: ["confirmedAt": now, "confirmation": confirmation])
        return true
    }

    /// Dispatch a deliberate new or edited observation to its recording command.
    static func saveHomeRecord(_ record: SleepRecord, now: Date,
                               onSave: (SleepRecord) -> Bool,
                               onNightCompletion: ((SleepRecord) -> NightSleepCompletionResult)?,
                               confirmation: ((SleepRecord) -> StillSleepingConfirmation?)? = nil) -> (succeeded: Bool, message: String?) {
        if !record.isOngoing, let onNightCompletion {
            let result = onNightCompletion(record)
            return (result.succeeded, result.message)
        }
        let saved = onSave(record)
        if saved && record.isOngoing {
            var details: [AnyHashable: Any] = ["confirmedAt": now]
            if let confirmed = confirmation?(record) { details["confirmation"] = confirmed }
            NotificationCenter.default.post(name: .sleepStillSleepingConfirmed, object: record.id, userInfo: details)
        }
        return (saved, nil)
    }

    /// Audited observation form Save action. Building a draft or a record grants no trust.
    mutating func submit(draft: SleepRecordingDraft, kind: SleepKind, editing: SleepRecord? = nil,
                         now: Date, save: (SleepRecord) -> Bool, dismiss: () -> Void) {
        guard var record = draft.record(kind: kind, editing: editing, now: now) else { return }
        record.observationCapture = draft.captureForSubmission(record, editing: editing)
        submit(record, save: save, dismiss: dismiss)
    }

    mutating func submit(draft: AwakeBreakDraft, existing: [SleepRecord], now: Date,
                         save: (SleepRecord) -> Bool, dismiss: () -> Void) {
        guard var record = draft.record(existing: existing, now: now) else { return }
        record.observationCapture = draft.captureForSubmission(record)
        submit(record, save: save, dismiss: dismiss)
    }

    mutating func submit(_ record: SleepRecord?, save: (SleepRecord) -> Bool, dismiss: () -> Void) {
        guard !isSubmitted, let record else { return }
        isSubmitted = true
        if save(record) {
            dismiss()
        } else {
            isSubmitted = false
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
/// Uses the existing injection point; UI recording tests never contact Gemini.
final class RecordingUITestLLMAgent: SleepCoachLLMAgentProtocol {
    func generateInsight(snapshot: OrchestratedSnapshot, records: [SleepRecord],
                         trigger: LLMTrigger) async -> LLMCoachResponse? {
        nil
    }
}
#endif

/// Opaque, transient capture capability. A source enum or decoded record cannot mint it.
struct SleepObservationCapture {
    let content: String
    let previousContent: String?
    let confirmsStart: Bool
    let intent: String
    let creationOperationID: UUID?
    fileprivate init(record: SleepRecord, previous: SleepRecord?, confirmsStart: Bool,
                     intent: String = "parent-entered-sleep-boundaries-v1") {
        self.intent = intent
        creationOperationID = record.creationIntent?.operationID
        self.confirmsStart = confirmsStart
        content = ObservationProvenance.sleepIdentity(record)
        previousContent = previous.map(ObservationProvenance.sleepIdentity)
    }
}

/// A running settling clock is a draft, never a sleep or an inferred onset.
struct SettlingClock: Codable, Equatable {
    static let key = "settlingClock_v1"
    let kind: SleepKind
    let started: Date

    static func read(_ store: any PrivateDataStore) throws -> Self? {
        guard store.isAvailable else { throw SecureStorageFailure.unavailable }
        guard let raw = store.object(forKey: key) else { return nil }
        guard let data = raw as? Data, let clock = try? JSONDecoder().decode(Self.self, from: data),
              clock.kind != .break else { throw SecureStorageFailure.corruptData }
        return clock
    }

    @MainActor
    static func replace(_ old: Self?, with new: Self?, store: SecureDataStore, generation: UUID) throws {
        guard generation == store.generation, try read(store) == old else {
            throw SecureStorageFailure.staleOperation
        }
        if let new {
            try store.write([key: JSONEncoder().encode(new)], ifGeneration: generation)
        } else {
            try store.write([:], removing: [key], ifGeneration: generation)
        }
    }
}

extension Notification.Name {
    static let settlingAttemptsChanged = Notification.Name("settlingAttemptsChanged")
}

/// An observed attempt that ended awake. Kept outside sleep accounting and cloud prompts.
struct AwakeAttempt: Codable, Identifiable, Equatable {
    let id: UUID
    let kind: SleepKind
    let start: Date
    let end: Date

    enum Reason: String, Codable, CaseIterable {
        case notSleepy, upset, play, interruption, feeding, caregiverStopped, unsure

        var title: String {
            switch self {
            case .notSleepy: return "Didn’t seem sleepy"
            case .upset: return "Cried or seemed unsettled"
            case .play: return "Wanted to play"
            case .interruption: return "Something interrupted us"
            case .feeding: return "Wanted to feed"
            case .caregiverStopped: return "I needed to stop"
            case .unsure: return "I’m not sure"
            }
        }

        var coachContext: String {
            switch self {
            case .notSleepy: return "You said your baby didn’t seem sleepy. I’ll keep that observation with this attempt."
            case .upset: return "You noticed crying or restlessness. I can’t tell from that alone whether the timing was right."
            case .play: return "You noticed your baby wanted to play. I haven’t moved the next sleep based on that alone."
            case .interruption: return "I counted this as an interruption. It doesn’t tell me whether your baby was ready to sleep."
            case .feeding: return "You stopped for a feed. I can’t judge the sleep timing from that attempt."
            case .caregiverStopped: return "You needed to stop. I didn’t take that as a sign your baby wasn’t sleepy."
            case .unsure: return "I left the cause open because you weren’t sure."
            }
        }
    }

    private(set) var reason: Reason?

    init(kind: SleepKind, start: Date, end: Date, reason: Reason? = nil) {
        self.reason = reason
        id = UUID()
        self.kind = kind
        self.start = start
        self.end = end
    }

    var durationLabel: String {
        let minutes = Int(end.timeIntervalSince(start) / 60)
        return minutes == 0 ? "<1 min" : "\(minutes) min"
    }

    static func key(_ birth: Date) -> String {
        "awakeAttempts_v1_\(birth.timeIntervalSinceReferenceDate.bitPattern)"
    }

    static func read(_ store: any PrivateDataStore, birth: Date) throws -> [Self] {
        guard store.isAvailable else { throw SecureStorageFailure.unavailable }
        guard let raw = store.object(forKey: key(birth)) else { return [] }
        guard let data = raw as? Data, let items = try? JSONDecoder().decode([Self].self, from: data),
              Set(items.map(\.id)).count == items.count,
              items.allSatisfy({ $0.kind != .break && $0.start >= birth && $0.end > $0.start &&
                  Int(exactly: $0.end.timeIntervalSince($0.start).rounded(.down)) != nil }) else {
            throw SecureStorageFailure.corruptData
        }
        let ordered = items.sorted { $0.start < $1.start }
        guard zip(ordered, ordered.dropFirst()).allSatisfy({ $0.end <= $1.start }) else {
            throw SecureStorageFailure.corruptData
        }
        return ordered
    }

    func overlaps(_ record: SleepRecord) -> Bool {
        guard record.kind != .break else { return false }
        let lower = record.settling?.start(before: record.date) ?? record.date
        return lower < end && (record.observedEnd ?? .distantFuture) > start
    }

    func canAdd(to existing: [Self], records: [SleepRecord], now: Date, birth: Date) -> Bool {
        kind != .break && start >= birth && start < end && end <= now &&
        !existing.contains { $0.start < end && $0.end > start } &&
        !records.contains(where: overlaps)
    }

    @MainActor
    func save(stopping clock: SettlingClock? = nil, now: Date, store: SecureDataStore, generation: UUID) throws {
        guard store.generation == generation, let birth = PlanHistory.birthDate(in: store),
              try SettlingClock.read(store) == clock,
              clock == nil || clock == SettlingClock(kind: kind, started: start)
        else { throw SecureStorageFailure.staleOperation }
        let items = try Self.read(store, birth: birth)
        let records = SleepRecordPersistence(defaults: store).load()
        guard records != nil || store.object(forKey: "sleepRecords") == nil,
              canAdd(to: items, records: records ?? [], now: now, birth: birth)
        else { throw SecureStorageFailure.staleOperation }
        // A failed write must leave the active timer recoverable.
        try store.write([Self.key(birth): JSONEncoder().encode(items + [self])],
                        removing: clock == nil ? [] : [SettlingClock.key], ifGeneration: generation)
        NotificationCenter.default.post(name: .settlingAttemptsChanged, object: store)
    }

    @MainActor
    func updateReason(_ reason: Reason?, store: SecureDataStore, generation: UUID) throws {
        guard reason != self.reason else { return }
        var updated = self
        updated.reason = reason
        try replace(with: updated, store: store, generation: generation)
    }

    @MainActor
    func delete(store: SecureDataStore, generation: UUID) throws {
        try replace(with: nil, store: store, generation: generation)
    }

    @MainActor
    private func replace(with replacement: Self?, store: SecureDataStore, generation: UUID) throws {
        guard store.generation == generation, let birth = PlanHistory.birthDate(in: store) else {
            throw SecureStorageFailure.staleOperation
        }
        var items = try Self.read(store, birth: birth)
        guard let index = items.firstIndex(of: self) else { throw SecureStorageFailure.staleOperation }
        if let replacement { items[index] = replacement }
        else { items.remove(at: index) }
        try store.write([Self.key(birth): JSONEncoder().encode(items)], ifGeneration: generation)
        NotificationCenter.default.post(name: .settlingAttemptsChanged, object: store)
    }
}
