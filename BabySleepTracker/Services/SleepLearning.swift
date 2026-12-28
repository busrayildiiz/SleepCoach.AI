import Foundation

/// Descriptive, device-local observations. Never used as prediction inputs.
/// Rebuild from the archive and current records so edits and deletions take effect.
struct SleepLearning {
    struct Match {
        let entryID: UUID
        let issued: Date
        let target: Date
        let window: ClosedRange<Date>?
        let onset: Date
        let attempt: Date?

        var offsetMinutes: Int { Int(onset.timeIntervalSince(target) / 60) }
        var inWindow: Bool? { window?.contains(onset) }
    }

    struct Outcome: Identifiable {
        let id: UUID
        let kind: SleepKind
        let onset: Date
        let netMinutes: Int
        let recordedBreaks: Int
        let settlingMinutes: Int?
        let awakeMinutes: Int?
        let match: Match?
        let routineChanged: Bool
        var followsAwakeAttempt = false
    }

    struct Summary: Identifiable {
        let kind: SleepKind
        let samples: [Outcome]
        var id: SleepKind { kind }
        var matches: [Match] { samples.compactMap(\.match) }
        var measured: [Int] { samples.compactMap(\.settlingMinutes) }
        var windows: [Bool] { matches.compactMap(\.inWindow) }
        var averageAwake: Int? { Self.average(samples.compactMap(\.awakeMinutes)) }
        var averageSleep: Int? { Self.average(samples.map(\.netMinutes)) }
        var averageSettling: Int? { Self.average(measured) }

        static func average(_ minutes: [Int]) -> Int? {
            guard !minutes.isEmpty else { return nil }
            return Int((minutes.map(Double.init).reduce(0, +) / Double(minutes.count)).rounded())
        }

        /// Compare adjacent, equally sized samples of matched observations.
        /// No success threshold or causal verdict is inferred.
        var comparison: String? {
            let paired = samples.filter {
                $0.match != nil && !$0.routineChanged && !$0.followsAwakeAttempt && $0.settlingMinutes != nil
            }
            let count = paired.count / 2
            guard count > 0,
                  let earlier = Self.average(paired.prefix(count).compactMap(\.settlingMinutes)),
                  let recent = Self.average(paired.suffix(count).compactMap(\.settlingMinutes)),
                  let oldSleep = Self.average(paired.prefix(count).map(\.netMinutes)),
                  let newSleep = Self.average(paired.suffix(count).map(\.netMinutes)) else { return nil }
            return "I compared the latest \(count) with the previous \(count) matched sleeps with settling times, excluding retries and reported routine changes. Average time to fall asleep: \(earlier) → \(recent) min. Average sleep: \(oldSleep) → \(newSleep) min."
        }
    }

    struct AttemptReview: Identifiable {
        let attempt: AwakeAttempt
        let conflict: Bool
        let retryStart: Date?
        let sleepOnset: Date?
        var id: UUID { attempt.id }

        var retryNote: String? {
            guard let retryStart, let sleepOnset else { return nil }
            let pause = Int(retryStart.timeIntervalSince(attempt.end) / 60)
            let latency = Int(sleepOnset.timeIntervalSince(retryStart) / 60)
            return "I counted the \(attempt.durationLabel) attempt separately. After a \(pause) min pause, your baby fell asleep \(latency) min into the next attempt."
        }
    }

    var attempts: [AttemptReview] = []

    func attemptNote(for kind: SleepKind) -> String? {
        let items = attempts.filter { !$0.conflict && $0.attempt.kind == kind }
        guard !items.isEmpty else { return nil }
        let label = kind == .dayNap ? "nap" : "bedtime"
        let count = items.count
        var lines = ["I found \(count) \(label) \(count == 1 ? "attempt" : "attempts") that ended without sleep."]
        if let reason = items.last?.attempt.reason { lines.append(reason.coachContext) }
        if let last = items.last {
            if let note = last.retryNote { lines.append(note) }
            else { lines.append("I kept the latest attempt (\(last.attempt.durationLabel)) out of sleep totals and time-to-sleep averages.") }
        }
        return lines.joined(separator: " ")
    }

    // Pair only the last observed attempt with the immediately following sleep.
    // Without an observed settling start we cannot separate a pause from settling.
    private static func reviews(_ items: [AwakeAttempt], sleeps: [SleepRecord], wakes: [DailyWakeRecord],
                                calendar: Calendar, now: Date) -> [AttemptReview] {
        items.indices.map { index in
            let item = items[index]
            let conflict = sleeps.contains(where: item.overlaps)
            let next = sleeps.filter { $0.date >= item.end }.min { $0.date < $1.date }
            if !conflict, let next, next.kind == item.kind,
               next.isOngoing || next.completedEnd(at: now) != nil,
               let start = next.settling?.start(before: next.date), start >= item.end,
               calendar.isDate(item.end, inSameDayAs: start),
               (index + 1 == items.count || items[index + 1].start > next.date),
               !wakes.contains(where: { $0.wakeTime > item.end && $0.wakeTime <= next.date }),
               !sleeps.contains(where: { $0.id != next.id && $0.date == next.date }) {
                return AttemptReview(attempt: item, conflict: false, retryStart: start, sleepOnset: next.date)
            }
            return AttemptReview(attempt: item, conflict: conflict, retryStart: nil, sleepOnset: nil)
        }
    }

    var outcomes: [Outcome] = []
    var unavailable = false
    var summaries: [Summary] {
        [SleepKind.dayNap, .nightSleep].compactMap { kind in
            let samples = outcomes.filter { $0.kind == kind }
            return samples.isEmpty ? nil : Summary(kind: kind, samples: samples)
        }
    }

    // The display period mirrors the existing recording activity card.
    // It is not an eligibility gate for personalized recommendations.
    static func recent(records: [SleepRecord], wakes: [DailyWakeRecord], now: Date,
                       calendar: Calendar, birth: Date, store: any PrivateDataStore, selectedDay: Date? = nil) -> Self {
        guard store.isAvailable, store.object(forKey: ObservationCompletionPending.key) == nil,
              store.object(forKey: StandaloneWakePending.key) == nil,
              let first = calendar.date(byAdding: .day, value: -13, to: calendar.startOfDay(for: now))
        else { return Self(unavailable: true) }
        let sleeps = records.filter { $0.kind != .break && $0.date <= now }
        let relevant = sleeps.filter { record in
            record.date >= birth && (selectedDay.map { calendar.isDate(record.date, inSameDayAs: $0) } ?? (record.date >= first))
        }
        let counts = Dictionary(grouping: records, by: \.id)
        let breaks = records.filter { $0.kind == .break }
        let accounting = SleepAccounting(records: records, now: now, calendar: calendar)
        var days: [Date: PlanHistory] = [:]
        var report = Self()
        do {
            let items = try AwakeAttempt.read(store, birth: birth).filter { item in
                item.end <= now && (selectedDay.map { calendar.isDate(item.start, inSameDayAs: $0) } ?? (item.start >= first))
            }
            report.attempts = reviews(items, sleeps: sleeps, wakes: wakes, calendar: calendar, now: now)
        } catch {
            report.unavailable = true
        }
        for record in relevant.sorted(by: { $0.date < $1.date }) {
            guard counts[record.id]?.count == 1, let end = record.completedEnd(at: now),
                  !sleeps.contains(where: {
                      $0.id != record.id && $0.date < end && ($0.observedEnd ?? now) > record.date
                  }) else { continue }
            let attached = breaks.filter { $0.parentNapID == record.id }
            guard attached.allSatisfy({ item in
                counts[item.id]?.count == 1 && item.date >= record.date &&
                    item.completedEnd(at: now).map { $0 <= end } == true
            }), let net = accounting.completedMinutes(sleepIDs: [record.id]), net > 0 else { continue }

            let day = calendar.startOfDay(for: record.date)
            if days[day] == nil {
                do {
                    days[day] = try PlanHistory.load(day: day, calendar: calendar, birthDate: birth, store: store)
                } catch {
                    report.unavailable = true
                    days[day] = PlanHistory()
                }
            }
            let previous = sleeps.filter { $0.date < record.date }.max { $0.date < $1.date }
            let wake = DailyWakeRecord.uniqueObservation(in: wakes, on: day, at: record.date, calendar: calendar)
            let anchor = [previous?.completedEnd(at: now), wake?.wakeTime].compactMap { $0 }.max()
            let awake = anchor.flatMap { start -> Int? in
                guard calendar.isDate(start, inSameDayAs: record.date),
                      start == wake?.wakeTime || previous?.kind == .dayNap else { return nil }
                return Int(record.date.timeIntervalSince(start) / 60)
            }
            let attempt = record.settling?.start(before: record.date).flatMap {
                $0 >= (anchor ?? birth) ? $0 : nil
            }
            let usable = (record.settling == nil || attempt != nil) &&
                !report.attempts.contains { $0.attempt.overlaps(record) }
            let match = usable ? match(record, attempt: attempt, anchor: anchor,
                                       entries: days[day]?.entries ?? [], calendar: calendar) : nil
            let checkIn = CheckInSession.planningInput(day: day, calendar: calendar, store: store)
            report.outcomes.append(Outcome(id: record.id, kind: record.kind, onset: record.date,
                netMinutes: net, recordedBreaks: attached.count,
                settlingMinutes: usable ? record.settling?.minutes(before: record.date) : nil,
                awakeMinutes: awake, match: match, routineChanged: checkIn?.answers[.routine] == .differentDay,
                followsAwakeAttempt: report.attempts.contains { $0.sleepOnset == record.date }))
        }
        return report
    }

    private static func match(_ record: SleepRecord, attempt: Date?, anchor: Date?,
                              entries: [PlanHistory.Entry], calendar: Calendar) -> Match? {
        guard let anchor else { return nil }
        let deadline = min(attempt ?? record.date, record.createdAt)
        // Never attribute a later revision, another sleep's plan or a hidden estimate.
        let earlier = entries.prefix { $0.date <= deadline }
        guard let latest = earlier.last, latest.plan.calendar.timeZone == calendar.timeZone,
              latest.plan.timing.anchor == anchor, latest.date >= anchor,
              !latest.plan.timing.records.contains(where: { $0.id == record.id }) else { return nil }
        let nap = record.kind == .dayNap
        let last = latest.plan.timing
        let projection = nap ? last.projectedNap : last.projectedBedtime ?? last.bedtime
        guard let target = projection, target > anchor,
              calendar.isDate(target, inSameDayAs: record.date) else { return nil }
        // An estimate can expire while the parent is settling the baby.
        for entry in earlier.reversed() {
            let timing = entry.plan.timing
            guard timing.anchor == anchor, entry.date >= anchor, timing.rule != .sleeping,
                  (nap ? timing.projectedNap : timing.projectedBedtime ?? timing.bedtime) == target,
                  !timing.records.contains(where: { $0.id == record.id }) else { return nil }
            if nap && timing.rule != .nextNap && timing.rule != .cutoffReached { return nil }
            guard (nap ? timing.nap : timing.bedtime) == target else { continue }
            let lower = nap ? timing.napWindowStart : target
            let upper = nap ? timing.napWindowEnd : timing.bedtimeEnd
            let window = lower.flatMap { start in upper.flatMap { $0 >= start ? start...$0 : nil } }
            return Match(entryID: entry.id, issued: entry.date, target: target,
                         window: window, onset: record.date, attempt: attempt)
        }
        return nil
    }
}
