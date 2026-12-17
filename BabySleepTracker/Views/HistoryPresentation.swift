import Foundation

struct HistoryPeriod {
    let calendar: Calendar
    let today: Date

    init(now: Date, calendar: Calendar) {
        self.calendar = calendar
        today = calendar.startOfDay(for: now)
    }

    func shift(_ date: Date, _ days: Int) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date
    }

    func seven(ending date: Date) -> [Date] {
        (-6...0).map { shift(date, $0) }
    }

    func month(_ date: Date) -> [Date] {
        guard let start = calendar.dateInterval(of: .month, for: date)?.start,
              let days = calendar.range(of: .day, in: .month, for: start) else { return [] }
        return days.map { shift(start, $0 - 1) }
    }

    func leadingSpaces(_ first: Date) -> Int {
        (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
    }
}

struct HistorySample {
    let total: Int
    let naps: Int
    let night: Int
    let wake: Date
    let bedtime: Date
}

struct HistoryWeek {
    let samples: [HistorySample]
    let calendar: Calendar

    func average(_ field: KeyPath<HistorySample, Int>) -> Int? {
        guard !samples.isEmpty else { return nil }
        return Int((samples.reduce(0.0) { $0 + Double($1[keyPath: field]) } / Double(samples.count)).rounded())
    }

    func clock(_ field: KeyPath<HistorySample, Date>) -> Int? {
        let angles = samples.map { sample -> Double in
            let date = sample[keyPath: field]
            return Double(calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)) * .pi / 720
        }
        let x = angles.map { cos($0) }.reduce(0, +)
        let y = angles.map { sin($0) }.reduce(0, +)
        guard hypot(x, y) > 0.001 else { return nil }
        return (Int((atan2(y, x) * 720 / .pi).rounded()) + 1440) % 1440
    }
}

/// A descriptive view of recorded sessions. Never used as evidence of Sleep Day coverage.
struct HistoryDay: Identifiable {
    enum Status: Equatable {
        case unavailable, empty, recorded, inProgress, conflict, wake, night, nightEnd, napEnd, awake, coverage, unverified

        var explanation: String {
            switch self {
            case .unavailable: return "Records are unavailable. Unlock your device and try again."
            case .empty: return "No records for this day."
            case .recorded: return "Recorded sleep"
            case .inProgress: return "Day in progress"
            case .conflict: return "Review conflicting records."
            case .wake: return "Check the morning wake time."
            case .night: return "No night sleep recorded."
            case .nightEnd: return "Night sleep has no confirmed end."
            case .napEnd: return "Confirm when the nap ended."
            case .awake: return "Check the awake break."
            case .coverage: return "Review daytime sleep coverage."
            case .unverified: return "Some observations are unverified."
            }
        }

        var review: Bool {
            switch self {
            case .wake, .nightEnd, .napEnd, .awake, .conflict, .coverage, .night: return true
            default: return false
            }
        }
    }

    let id: Date
    let status: Status
    let wake: Date?
    let verifiedWake: Bool
    let verifiedBedtime: Bool
    let sleeps: [SleepRecord]
    let breaks: [SleepRecord]
    let active: SleepRecord?
    let total: Int?
    let daytime: Int?
    let night: Int?
    let awake: Int?
    let sample: HistorySample?
    let linkedWake: DailyWakeRecord?
    var naps: [SleepRecord] { sleeps.filter { $0.kind == .dayNap } }
    var bedtime: SleepRecord? { sleeps.first { $0.kind == .nightSleep } }

    init(day: Date, snapshot: LearningEvidenceSnapshot, accounting: SleepAccounting, activeID: UUID?) {
        id = day
        let cal = accounting.calendar
        let now = accounting.now
        let past = day < cal.startOfDay(for: now)
        let observations = DayDetailObservationProjection(snapshot: snapshot)
        let morning = observations.wake(on: day, at: now, calendar: cal)
        let start: Date?
        if case let .recorded(time, verified) = morning {
            start = time
            verifiedWake = verified
        } else {
            start = nil
            verifiedWake = false
        }
        wake = start
        let owned = snapshot.storageIsReadable ? accounting.records(on: day).filter { $0.date <= now }
            .sorted { $0.date < $1.date } : []
        let sessions = owned.filter { $0.kind != .break }
        sleeps = sessions
        let pauses = owned.filter { $0.kind == .break }
        breaks = pauses
        let nights = sessions.filter { $0.kind == .nightSleep }
        let naps = sessions.filter { $0.kind == .dayNap }
        let links = snapshot.wakes.filter { evidence in
            guard let id = evidence.completedNightID else { return false }
            return nights.contains { $0.id == id && $0.completedEnd(at: now) == evidence.record.wakeTime }
        }
        linkedWake = links.count == 1 ? links.first?.record : nil
        verifiedBedtime = nights.count == 1 && nights.first.map(observations.isVerified) == true
        let live = sessions.first { $0.id == activeID && $0.isOngoing }
        active = live
        let summary = accounting.recordedProgress(on: day, active: live)
        let gap = sessions.first { $0.id != live?.id && $0.completedEnd(at: now) == nil }
        let overlap = zip(sessions, sessions.dropFirst()).contains { pair in
            (pair.0.completedEnd(at: now) ?? now) > pair.1.date
        }
        let conflict = summary.unavailableReason == .conflict || overlap || morning == .ambiguous ||
            Set(owned.map(\.id)).count != owned.count || nights.count > 1
        let pauseSummary = accounting.recordedBreaks(on: day, active: live)
        let badBreak = pauses.contains { pause in
            guard let end = pause.completedEnd(at: now),
                  let parent = sessions.first(where: { $0.id == pause.parentNapID }) else { return true }
            return pause.date < parent.date || end > (parent.completedEnd(at: now) ?? now)
        } ||
            summary.unavailableReason == .unresolvedBreak || (gap == nil && pauseSummary.count != pauses.count)
        awake = badBreak || conflict ? nil : pauseSummary.minutes

        let wakes = snapshot.wakes.map(\.record)
        let next = cal.date(byAdding: .day, value: 1, to: day) ?? day
        let first = DailyWakeRecord.uniqueObservation(in: wakes, on: day, at: now, calendar: cal)
        let following = DailyWakeRecord.uniqueObservation(in: wakes, on: next, at: now, calendar: cal)
        let reviews = snapshot.daytime.filter {
            $0.morningWakeID == first?.id && $0.followingWakeID == following?.id && $0.source == .verifiedObservation
        }
        let zero = naps.isEmpty && reviews.count == 1 && reviews.first.map { review in
            guard review.coverage == .confirmedComplete, review.napIDs.isEmpty,
                  let a = snapshot.wakes.first(where: { $0.record.id == review.morningWakeID }),
                  let b = snapshot.wakes.first(where: { $0.record.id == review.followingWakeID }),
                  a.source == .verifiedObservation, b.source == .verifiedObservation else { return false }
            return review.confirmedEvidenceIdentity == LearningDaytimeEvidence.identity(morning: a, following: b, naps: [])
        } == true
        let reliable = snapshot.storageIsReadable && !conflict && !badBreak
        daytime = reliable ? (zero ? 0 : accounting.recordedProgress(on: day, kind: .dayNap, active: live).minutes) : nil
        night = reliable ? accounting.recordedProgress(on: day, kind: .nightSleep, active: live).minutes : nil
        total = reliable ? summary.minutes : nil

        if !snapshot.storageIsReadable { status = .unavailable }
        else if conflict { status = .conflict }
        else if sessions.isEmpty && start == nil { status = .empty }
        else if badBreak { status = .awake }
        else if let gap { status = gap.kind == .nightSleep ? .nightEnd : .napEnd }
        else if live != nil || !past { status = .inProgress }
        else if start == nil { status = .wake }
        else if nights.isEmpty { status = .night }
        else if daytime == nil || reviews.contains(where: { $0.coverage == .incomplete }) { status = .coverage }
        else if let start, sessions.contains(where: { $0.date < start }) { status = .wake }
        else if !verifiedWake || !owned.allSatisfy(observations.isVerified) { status = .unverified }
        else { status = .recorded }

        if status == .recorded, let total, let daytime, let night, let start, let bed = nights.first {
            sample = HistorySample(total: total, naps: daytime, night: night, wake: start, bedtime: bed.date)
        } else {
            sample = nil
        }
    }
}

// Validate edits against the latest store before handing them to the recording command.
// A stale open session has no measured end. Block starts inside the submitted interval
// without extending that old session through every subsequent calendar day.
enum HistoryEdit {
    static func fits(_ proposed: SleepRecord, records: [SleepRecord], now: Date) -> Bool {
        guard proposed.kind != .break else { return true } // AwakeBreakDraft validates these.
        let end = proposed.observedEnd ?? now
        return !records.contains { existing in
            if existing.kind == .break {
                guard existing.parentNapID == proposed.id else { return false }
                return existing.date < proposed.date || existing.date >= end ||
                    (existing.observedEnd.map { $0 > end } ?? false)
            }
            guard existing.id != proposed.id else { return false }
            if existing.date == proposed.date { return true }
            if existing.date > proposed.date { return existing.date < end }
            return existing.observedEnd.map { $0 > proposed.date } ?? false
        }
    }
}
