import Foundation

struct HistoryPeriod {
    let calendar: Calendar
    let today: Date

    init(now: Date, calendar: Calendar) {
        self.calendar = calendar
        today = calendar.startOfDay(for: now)
    }

    func shift(_ date: Date, _ days: Int) -> Date {
        // A midnight clock change can make 01:00 the start of just one day.
        calendar.startOfDay(for: calendar.date(byAdding: .day, value: days, to: date) ?? date)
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

/// Descriptive colour bands on the monthly map, independent of age targets or coaching.
enum HistoryMapMetric: String, CaseIterable {
    case total = "Total", night = "Night", naps = "Naps"

    enum Tone: Int, CaseIterable { case light, middle, deep }

    var field: KeyPath<HistorySample, Int> {
        switch self {
        case .total: return \.total
        case .night: return \.night
        case .naps: return \.naps
        }
    }

    private var cutoffs: (lower: Int, upper: Int) {
        switch self {
        case .total: return (780, 840)
        case .night: return (690, 720)
        case .naps: return (90, 110)
        }
    }

    func tone(for sample: HistorySample) -> Tone {
        let minutes = sample[keyPath: field]
        if minutes < cutoffs.lower { return .light }
        return minutes < cutoffs.upper ? .middle : .deep
    }

    func legend(_ tone: Tone) -> String {
        let low = TimeFormat.minutes(cutoffs.lower)
        let high = TimeFormat.minutes(cutoffs.upper)
        switch tone {
        case .light: return "< \(low)"
        case .middle: return "\(low)–\(high)"
        case .deep: return "\(high)+"
        }
    }
}

/// A visual projection of the selected sleep day. Clipping a bar never changes
/// the recorded duration, day ownership or the sample used for an average.
struct HistoryStripSegment: Identifiable {
    let id: UUID
    let kind: SleepKind
    let owner: SleepKind
    let start: Double
    let end: Double

    // Clock positions relative to 6 am. The last tick is 8 am the following day.
    static let ticks = [0, 6, 12, 18, 26]

    static func segments(day: HistoryDay, calendar: Calendar, now: Date) -> [Self] {
        guard day.status != .conflict, day.status != .awake, day.status != .unavailable,
              let tomorrow = calendar.date(byAdding: .day, value: 1, to: day.id) else { return [] }
        let anchors = ticks.compactMap { offset in
            calendar.date(bySettingHour: (6 + offset) % 24, minute: 0, second: 0,
                          of: offset < 18 ? day.id : tomorrow)
        }
        guard anchors.count == ticks.count, let first = anchors.first, let last = anchors.last else { return [] }

        // Interpolate between local clock ticks so a short or long night at a
        // daylight-saving transition stays continuous and ends at the right tick.
        func position(_ date: Date) -> Double {
            if date <= first { return 0 }
            if date >= last { return 1 }
            for index in 1..<anchors.count where date <= anchors[index] {
                let lower = anchors[index - 1]
                let fraction = date.timeIntervalSince(lower) / anchors[index].timeIntervalSince(lower)
                let hours = Double(ticks[index - 1]) + fraction * Double(ticks[index] - ticks[index - 1])
                return hours / 26
            }
            return 1
        }

        return (day.sleeps + day.breaks).compactMap { record in
            let stop = record.completedEnd(at: now) ?? (day.active?.id == record.id ? now : nil)
            guard let stop, stop > record.date, record.date < last, stop > first else { return nil }
            let owner: SleepKind
            if record.kind == .break {
                guard let parent = day.sleeps.first(where: { $0.id == record.parentNapID }),
                      let parentEnd = parent.completedEnd(at: now) ?? (day.active?.id == parent.id ? now : nil),
                      record.date >= parent.date, stop <= parentEnd else { return nil }
                owner = parent.kind
            } else {
                owner = record.kind
            }
            return Self(id: record.id, kind: record.kind, owner: owner,
                        start: position(record.date), end: position(stop))
        }
    }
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
        case unavailable, empty, overnight, recorded, inProgress, conflict, wake, night, nightEnd, napEnd, awake, coverage, unverified

        var explanation: String {
            switch self {
            case .unavailable: return "Records are unavailable. Unlock your device and try again."
            case .empty: return "No records for this day."
            case .overnight: return "Night sleep from the previous day"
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
    enum RecordOption: String { case wake, nap, night }
    let recordOptions: [RecordOption]
    let verifiedWake: Bool
    let verifiedBedtime: Bool
    let sleeps: [SleepRecord]
    let breaks: [SleepRecord]
    let active: SleepRecord?
    let overnight: SleepAccounting.Overnight?
    var showsLiveProgress: Bool { active != nil || overnight?.record.isOngoing == true }
    let activeNapMinutes: Int?
    let total: Int?
    let daytime: Int?
    let night: Int?
    let awake: Int?
    let sample: HistorySample?
    let linkedWake: DailyWakeRecord?
    var naps: [SleepRecord] { sleeps.filter { $0.kind == .dayNap } }
    var bedtime: SleepRecord? { sleeps.first { $0.kind == .nightSleep } }
    var nightEndTitle: String {
        guard let wake = linkedWake, wake.wakeTime == bedtime?.observedEnd else { return "Night end" }
        return "Morning wake"
    }

    struct NapSegment: Identifiable {
        let record: SleepRecord
        let minutes: Int
        let range: ClosedRange<Double>
        var id: UUID { record.id }
    }

    func napSegments(accounting: SleepAccounting) -> [NapSegment] {
        guard status != .conflict, status != .awake else { return [] }
        let sessions = naps
        return sessions.enumerated().compactMap { index, nap in
            let live = nap.id == active?.id
            guard let minutes = live ? activeNapMinutes : accounting.completedMinutes(sleepIDs: [nap.id]),
                  let end = live ? accounting.now : nap.completedEnd(at: accounting.now) else { return nil }
            let range: ClosedRange<Double>
            if let wake, let bed = bedtime?.date {
                guard bed > wake, nap.date >= wake, end <= bed else { return nil }
                let span = bed.timeIntervalSince(wake)
                range = (nap.date.timeIntervalSince(wake) / span)...(end.timeIntervalSince(wake) / span)
            } else {
                // Use Home's event order without inventing a bedtime or a nap end.
                range = HomePlanArcLayout.orderedPosition(index: index, count: sessions.count).segment
            }
            return NapSegment(record: nap, minutes: minutes, range: range)
        }
    }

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
        overnight = snapshot.storageIsReadable ? accounting.overnight(on: day, activeID: activeID) : nil
        let owned = snapshot.storageIsReadable ? accounting.records(on: day).filter { $0.date <= now }
            .sorted { $0.date < $1.date } : []
        let sessions = owned.filter { $0.kind != .break }
        sleeps = sessions
        let pauses = owned.filter { $0.kind == .break }
        breaks = pauses
        let nights = sessions.filter { $0.kind == .nightSleep }
        // Ambiguous wakes and unfinished nights need review, not another record.
        var options: [RecordOption] = []
        if snapshot.storageIsReadable {
            if morning == .missing { options.append(.wake) }
            options.append(.nap)
            if nights.isEmpty { options.append(.night) }
        }
        recordOptions = options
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
        if reliable, let live, live.kind == .dayNap {
            activeNapMinutes = live.totalMinutes(breaks: pauses.filter { $0.parentNapID == live.id }, at: now)
        } else {
            activeNapMinutes = nil
        }
        daytime = reliable ? (zero ? 0 : accounting.recordedProgress(on: day, kind: .dayNap, active: live).minutes) : nil
        night = reliable ? accounting.recordedProgress(on: day, kind: .nightSleep, active: live).minutes : nil
        total = reliable ? summary.minutes : nil

        if !snapshot.storageIsReadable { status = .unavailable }
        else if conflict { status = .conflict }
        else if sessions.isEmpty && start == nil { status = overnight == nil ? .empty : .overnight }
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

/// Descriptive History comparisons only. These thresholds never qualify a LearningDay.
struct HistoryComparison: Equatable {
    enum Kind: Equatable {
        case week, month

        var minimum: Int { self == .week ? 4 : 14 }
        var title: String { self == .week ? "Coach for this week" : "Coach for this month" }

        func previousDates(for dates: [Date], period: HistoryPeriod) -> [Date] {
            guard let first = dates.first else { return [] }
            if self == .week { return dates.map { period.shift($0, -7) } }
            let prior = period.month(period.shift(first, -1))
            // Compare a month in progress with the same elapsed part of the previous month.
            return dates.count == period.month(first).count ? prior : Array(prior.prefix(dates.count))
        }
    }

    struct Metrics: Equatable {
        let count: Int
        let total: Int
        let night: Int
        let naps: Int
        let durationSpread: Int
        let bedtimeSpread: Int?

        init?(_ samples: [HistorySample], kind: Kind, calendar: Calendar) {
            let values = HistoryWeek(samples: samples, calendar: calendar)
            guard samples.count >= kind.minimum, let total = values.average(\.total),
                  let night = values.average(\.night), let naps = values.average(\.naps) else { return nil }
            count = samples.count
            self.total = total
            self.night = night
            self.naps = naps
            let deviations = samples.map { abs($0.total - total) }
            durationSpread = Int((Double(deviations.reduce(0, +)) / Double(samples.count)).rounded())
            // Mean absolute clock distance to the circular mean, including midnight crossings.
            bedtimeSpread = values.clock(\.bedtime).map { center in
                let distances = samples.map { sample -> Int in
                    let clock = calendar.component(.hour, from: sample.bedtime) * 60 +
                        calendar.component(.minute, from: sample.bedtime)
                    let distance = abs(clock - center)
                    return min(distance, 1440 - distance)
                }
                return Int((Double(distances.reduce(0, +)) / Double(samples.count)).rounded())
            }
        }
    }

    let kind: Kind
    let dates: ClosedRange<Date>
    let previousDates: ClosedRange<Date>
    let current: Metrics
    let previous: Metrics?
    let previousCount: Int
    let ageMonths: Int?
    let ageWeeks: Int?

    init?(kind: Kind, days: [HistoryDay], evidence: LearningEvidenceSnapshot,
          accounting: SleepAccounting, birthDate: Date?) {
        let calendar = accounting.calendar
        let period = HistoryPeriod(now: accounting.now, calendar: calendar)
        let elapsed = days.filter { $0.id < period.today }
        let prior = kind.previousDates(for: elapsed.map(\.id), period: period)
        let birth = birthDate.flatMap { $0.timeIntervalSinceReferenceDate.isFinite ? calendar.startOfDay(for: $0) : nil }
        guard evidence.storageIsReadable, let first = elapsed.first, let last = elapsed.last,
              let start = prior.first, let end = prior.last,
              let current = Metrics(elapsed.filter { $0.id >= (birth ?? .distantPast) }.compactMap(\.sample),
                                    kind: kind, calendar: calendar) else { return nil }
        let previousSamples = prior.filter { $0 >= (birth ?? .distantPast) }.compactMap {
            HistoryDay(day: $0, snapshot: evidence, accounting: accounting, activeID: nil).sample
        }
        self.kind = kind
        dates = first.id...last.id
        previousDates = start...end
        self.current = current
        previousCount = previousSamples.count
        previous = Metrics(previousSamples, kind: kind, calendar: calendar)
        ageWeeks = birth.flatMap { calendar.dateComponents([.day], from: $0, to: last.id).day }.map { $0 / 7 }
        ageMonths = birth.map { DefaultBabyAgeCalculator(calendar: calendar).ageInMonths(birthDate: $0, on: last.id) }
    }

    func label(_ range: ClosedRange<Date>, calendar: Calendar) -> String {
        let formatter = DateIntervalFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateTemplate = "dMMMy"
        return formatter.string(from: range.lowerBound, to: range.upperBound)
    }

    var interpretation: String {
        guard let previous else {
            return "Recorded sleep averaged \(TimeFormat.minutes(current.night)) at night and \(TimeFormat.minutes(current.naps)) in naps per day. The earlier period has \(previousCount) of the \(kind.minimum) days needed for a comparison."
        }
        func change(_ delta: Int) -> String {
            if delta == 0 { return "unchanged" }
            return "\(TimeFormat.minutes(abs(delta))) \(delta < 0 ? "less" : "more")"
        }
        let total = current.total - previous.total
        var text = total == 0 ? "Average recorded sleep stayed the same." :
            "You logged \(change(total)) sleep per day on average."
        text += " Night sleep: \(change(current.night - previous.night)). Naps: \(change(current.naps - previous.naps))."
        if current.durationSpread != previous.durationSpread {
            let steadier = current.durationSpread < previous.durationSpread
            let direction = steadier ? "more consistent" : "less consistent"
            text += "\n\nDaily sleep duration was \(direction). It varied from the average by \(current.durationSpread) min, compared with \(previous.durationSpread) min before."
        }
        if let spread = current.bedtimeSpread, let old = previous.bedtimeSpread {
            let direction = spread < old ? "more consistent" : (spread > old ? "more variable" : "about as consistent")
            text += "\n\nBedtimes were \(direction). The average distance from the usual bedtime went from \(old) to \(spread) minutes."
        }
        return text
    }

    var nextStep: String {
        guard let previous else {
            return "Keep recording naps, night sleep and awake breaks. Add earlier times only if you observed them."
        }
        let lessSleep = current.total < previous.total
        let lessRegular: Bool
        if let currentSpread = current.bedtimeSpread, let priorSpread = previous.bedtimeSpread {
            lessRegular = currentSpread > priorSpread
        } else {
            lessRegular = false
        }
        let action: String
        if lessRegular {
            action = "Try the same short wind-down routine for a few evenings and follow sleepy cues."
        } else if current.naps < previous.naps && lessSleep {
            action = "Watch for tired cues before naps and note whether shorter naps coincide with harder evenings."
        } else if current.night < previous.night {
            action = "Track awake breaks alongside bedtime to see whether shorter nights and longer breaks occur together."
        } else {
            action = "Keep the parts of your routine that work and note how rested your baby seems on waking."
        }
        guard lessSleep || lessRegular || current.durationSpread > previous.durationSpread,
              let age = ageMonths, let weeks = ageWeeks, (0...24).contains(age) else { return action }
        let context: String
        switch age {
        case 0...3: context = "In the early months, sleep rhythms are still developing."
        case 4...5: context = "At \(age) months, sleep patterns can shift as sleep cycles mature."
        case 6...11: context = "At \(age) months, new skills or separation anxiety may coincide with unsettled sleep."
        default: context = "At \(age) months, nap transitions can change how sleep is split between day and night."
        }
        let ageNote = kind == .week && age < 12 ? "Age at the end of this period: \(weeks) weeks. " : ""
        return "\(ageNote)\(context) Growth can coincide with changes in sleep, but sleep records alone can’t identify a growth spurt or explain the change.\n\n\(action)"
    }
}
