import Foundation

enum HomeNightAction {
    case begin, editWake, discard, backAsleep, endSleep, undoBreak, addEarlier, details
}

/// A wake timer has no end until the parent taps Back asleep. Nothing is sent
/// to storage or the planner while it is running.
struct HomeWakeTimer {
    let parent: SleepRecordVersion
    let nightStart: Date
    private(set) var start: Date
    private var retry: SleepRecord?
    var awaitingRetry: Bool { retry != nil }

    init(parent: SleepRecord, start: Date) {
        self.parent = SleepRecordVersion(parent)
        nightStart = parent.date
        self.start = start
    }

    func matches(_ record: SleepRecord) -> Bool {
        record.kind == .nightSleep && record.isOngoing && parent.matches(record)
    }

    mutating func move(to date: Date, records: [SleepRecord], now: Date) -> Bool {
        guard !awaitingRetry, date >= nightStart, date <= now,
              !records.contains(where: {
                  $0.kind == .break && $0.parentNapID == parent.id && ($0.observedEnd ?? .distantFuture) > date
              }) else { return false }
        start = date
        return true
    }

    func discard(using persistence: SleepRecordPersistence) -> Bool {
        guard let retry else { return true }
        ObservationStorage.lock.lock()
        defer { ObservationStorage.lock.unlock() }
        // A failed final acknowledgement can leave an already written break.
        // Complete that save first so the parent can use its normal Undo.
        guard let records = persistence.load(), !records.contains(where: { $0.id == retry.id }) else { return false }
        return retry.creationIntent?.abandon() == true
    }

    /// Use the same overlap, provenance and retry path as the full break editor.
    mutating func finish(at now: Date, using persistence: SleepRecordPersistence) -> Result<SleepRecord, Failure> {
        ObservationStorage.lock.lock()
        defer { ObservationStorage.lock.unlock() }
        guard let records = persistence.load(),
              let night = records.first(where: { $0.id == parent.id }), matches(night) else { return .failure(.changed) }
        if let retry {
            guard persistence.saveRecording(retry, now: now) else { return .failure(.save) }
            return .success(retry)
        }
        var draft = AwakeBreakDraft(parent: night, now: start)
        draft.start = start
        draft.end = now
        if let message = draft.validationMessage(existing: records, now: now) {
            return .failure(.invalid(message))
        }
        var submission = RecordingSubmission()
        var attempted: SleepRecord?
        submission.submit(draft: draft, existing: records, now: now, save: { record in
            attempted = record
            return persistence.saveRecording(record, now: now)
        }, dismiss: {})
        if submission.isSubmitted, let attempted { return .success(attempted) }
        retry = attempted
        return .failure(.save)
    }

    enum Failure: LocalizedError {
        case changed, invalid(String), save
        var errorDescription: String? {
            switch self {
            case .changed: return "This night has changed. Check its latest details before adding a wake."
            case .invalid(let message): return message
            case .save: return "The awake break could not be saved. Please try again."
            }
        }
    }
}

struct HomeNightSession {
    let record: SleepRecord
    let now: Date
    let breaks: [SleepRecord]
    let naps: [HomePlanPresentation.Event]
    let wakeStart: Date?
    let netMinutes: Int?
    let lastSaved: SleepRecord?
    let morning: Date?
    let babyName: String

    init?(plan: HomePlanPresentation, records: [SleepRecord], timer: HomeWakeTimer?,
          undo: HomeSleepUndo?, babyName: String) {
        guard plan.readable, !plan.isHistorical, let active = plan.assessment.active, active.elapsed != nil,
              active.record.kind == .nightSleep, active.record.isOngoing,
              plan.bedtime.recordID == active.record.id, plan.otherNights.isEmpty else { return nil }
        let night = active.record
        record = night
        now = plan.now
        self.babyName = babyName
        naps = plan.naps
        let intervals = records.filter { $0.kind == .break && $0.parentNapID == night.id }.sorted { $0.date < $1.date }
        breaks = intervals
        lastSaved = undo.flatMap { item in intervals.first { $0.id == item.recordID } }
        morning = plan.forecast.morningWake?.time ?? plan.evaluation.routine?.wake(after: night.date, calendar: plan.calendar)
        // A clock correction must leave Edit and Undo available for the original wake.
        let start = timer.flatMap { $0.matches(night) ? $0.start : nil }
        wakeStart = start
        let cutoff = start.map { min($0, plan.now) } ?? plan.now
        let accounting = SleepAccounting(records: records, now: cutoff, calendar: plan.calendar)
        let progress = accounting.recordedProgress(on: plan.day, kind: .nightSleep, active: night)
        netMinutes = progress.unavailableReason == .conflict || progress.unavailableReason == .unresolvedBreak
            ? nil : progress.minutes
    }
}
