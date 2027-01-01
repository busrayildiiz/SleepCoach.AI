import Foundation

/// A local view of the verified evidence. It never authorizes predictions or consumes an entitlement.
struct LearningReport {
    static let policy = LearningEligibilityPolicy.engineeringV01

    struct Day: Identifiable {
        let result: DailyDataQualityResult
        let morning: Date?
        let following: Date?
        let sleeps: [SleepRecord]
        var id: Date { result.day.id }
        var naps: [SleepRecord] { sleeps.filter { $0.kind == .dayNap } }
        var needsWake: Bool { result.findings.contains { $0.reason == .missingMorningWake } }

        var note: String {
            if result.qualifies { return "Counted" }
            let reasons = result.findings.map(\.reason)
            if reasons.contains(.duplicateIdentity) { return "Check records" }
            if reasons.contains(.unsupportedHistoricalAge) { return "Outside age range" }
            if needsWake { return "Add wake time" }
            if reasons.contains(.missingNightOnset) { return "Night missing" }
            if reasons.contains(.missingFollowingWake) { return "Next wake missing" }
            if reasons.contains(.missingCompletedEnd) { return "End time missing" }
            if reasons.contains(.unverifiedNightWakeLink) { return "Check night and wake" }
            if reasons.contains(.staleNapConfirmation) || reasons.contains(.incompleteNapCoverage)
                || reasons.contains(.unknownNapCoverage) { return "Review daytime" }
            if reasons.contains(.unverifiedSource) { return "Unverified record" }
            return "Check records"
        }
    }

    let calendar: Calendar
    let logs: [Day]
    let count: Int
    let recentCount: Int
    let unsupportedAge: Bool
    let letter: Letter?
    var target: Int { Self.policy.minimumQualifyingDays }
    var progress: Double { Double(min(count, target)) / Double(target) }

    var heading: String {
        if unsupportedAge { return "About this summary" }
        if count >= target, letter == nil { return "More recent days needed" }
        return "\(min(count, target)) of \(target) days"
    }

    var message: String {
        let policy = Self.policy
        if unsupportedAge {
            return "This summary covers ages \(policy.supportedAgeMonths.lowerBound)–\(policy.supportedAgeMonths.upperBound) months. You can keep recording sleep."
        }
        if letter != nil { return "Your first free sleep summary is ready." }
        if count < target {
            return "For your free summary, log \(target) complete days in the last \(policy.historicalDayCount). Include at least \(policy.minimumRecentQualifyingDays) in the last \(policy.recentDayCount) and one in the last \(policy.maximumLatestDayAge)."
        }
        if recentCount < policy.minimumRecentQualifyingDays {
            return "We need \(policy.minimumRecentQualifyingDays) complete days in the last \(policy.recentDayCount). You have \(recentCount)."
        }
        return "We need a complete day in the last \(policy.maximumLatestDayAge) days."
    }

    init?(evidence: LearningEvidenceSnapshot, birth: Date, now: Date, calendar: Calendar) {
        let result = LearningEligibilityEvaluator(calendar: calendar, timeZone: calendar.timeZone)
            .evaluate(evidence, birthDate: birth, now: now, policy: Self.policy)
        switch result.status {
        case .unavailable, .eligibleUnderPolicy, .unsupportedAge: break
        case .unconfiguredPolicy, .invalidPolicy, .invalidEvidence: return nil
        }
        self.calendar = calendar
        count = result.qualifyingDayCount
        recentCount = result.recentQualifyingDayCount
        unsupportedAge = result.status == .unsupportedAge
        let records = evidence.sleeps.map(\.record)
        logs = result.dailyResults.reversed().compactMap { daily in
            // A repeated identifier can refer to records on different days. Keep the
            // affected day visible for review without assigning it either record.
            let duplicates = Set(daily.findings.filter { $0.reason == .duplicateIdentity }.flatMap(\.observationIDs))
            let ids = Set(daily.observationIDs).subtracting(duplicates)
            let sleeps = records.filter { ids.contains($0.id) }.sorted { $0.date < $1.date }
            // A following wake alone belongs to the next day, not an empty entry here.
            guard !sleeps.isEmpty || evidence.wakes.contains(where: {
                calendar.isDate($0.record.day, inSameDayAs: daily.day.id)
            }) || records.contains(where: {
                duplicates.contains($0.id) && calendar.isDate($0.date, inSameDayAs: daily.day.id)
            }) else { return nil }
            let start = evidence.wakes.first { $0.record.id == daily.day.morningWakeID && ids.contains($0.record.id) }
            let end = evidence.wakes.first { $0.record.id == daily.day.followingWakeID && ids.contains($0.record.id) }
            return Day(result: daily, morning: start?.record.wakeTime, following: end?.record.wakeTime,
                       sleeps: sleeps)
        }
        if result.status == .eligibleUnderPolicy {
            let days = logs.filter { $0.result.qualifies }.prefix(Self.policy.minimumQualifyingDays)
            guard days.count == Self.policy.minimumQualifyingDays,
                  days.allSatisfy({ $0.result.netSleepSeconds != nil }) else { return nil }
            letter = Letter(days: Array(days.reversed()), records: records, now: now, calendar: calendar)
        } else {
            letter = nil
        }
    }

    struct Letter {
        let days: [Day]
        let napAverage: Int
        let nightAverage: Int
        let totalAverage: Int
        let firstNaps: [Date: Int]

        fileprivate init(days: [Day], records: [SleepRecord], now: Date, calendar: Calendar) {
            self.days = days
            let selected = Set(days.flatMap { $0.sleeps.map(\.id) })
            let nap = SleepAccounting.netIntervals(records: records, now: now, kind: .dayNap,
                                                    sleepIDs: selected).reduce(0) { $0 + $1.duration }
            let total = days.compactMap { $0.result.netSleepSeconds }.reduce(0, +)
            let divisor = Double(days.count) * 60
            napAverage = Int((nap / divisor).rounded())
            nightAverage = Int(((total - nap) / divisor).rounded())
            totalAverage = Int((total / divisor).rounded())
            var times: [Date: Int] = [:]
            for day in days {
                if let date = day.naps.first?.date {
                    times[day.id] = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
                }
            }
            firstNaps = times
        }

        /// The illustrated half-hour band describes logged wall-clock times only.
        /// Ties favor the earlier cluster. A confirmed no-nap day never gets a synthetic dot.
        var band: ClosedRange<Int>? {
            let times = firstNaps.values.sorted()
            var best: [Int] = []
            for start in times {
                let cluster = times.filter { (start...(start + 30)).contains($0) }
                if cluster.count > best.count { best = cluster }
            }
            guard let start = best.first, let end = best.last else { return nil }
            return start...end
        }

        var observation: String {
            guard let band else { return "There were no naps on these \(days.count) days." }
            let n = firstNaps.values.filter(band.contains).count
            if n == 1 { return "A first nap was recorded on \(firstNaps.count) of \(days.count) days." }
            let low = Self.clock(band.lowerBound)
            let when = band.lowerBound == band.upperBound ? "at \(low)" : "between \(low) and \(Self.clock(band.upperBound))"
            return "On \(n) of \(days.count) days, the first nap started \(when)."
        }

        static func clock(_ minutes: Int) -> String {
            let hour = minutes / 60
            return String(format: "%d:%02d %@", (hour + 11) % 12 + 1, minutes % 60, hour >= 12 ? "PM" : "AM")
        }
    }
}
