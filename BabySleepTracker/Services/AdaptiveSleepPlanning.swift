import Foundation

/// First-nap review for the existing single-nap profile. A missing record
/// never establishes that a child skipped a nap.
struct AdaptiveSleepPlan: Equatable {
    enum Reason: String { case projectedAfterCutoff, cutoffReached }
    let reason: Reason
    let cutoff: Date
    let projectedStart: Date

    static func evaluate(ageMonths: Int, context: SleepPredictionContext,
                         daytime: DaytimePredictionAgent, cutoff: Date) -> Self? {
        let assessment = context.assessment
        let accounting = context.accounting
        let now = accounting.now
        let calendar = accounting.calendar
        guard (15...18).contains(ageMonths), case .wake(let wake) = assessment.anchor,
              assessment.recordedWake?.wakeTime == wake, wake <= now,
              calendar.isDate(wake, inSameDayAs: now),
              assessment.unresolvedRecords.isEmpty,
              daytime.source == .recordedEstimate, let target = daytime.nextNapTime,
              target > wake, calendar.isDate(cutoff, inSameDayAs: now),
              now >= cutoff || target >= cutoff,
              !accounting.records.contains(where: {
                  $0.kind == .dayNap && calendar.isDate($0.date, inSameDayAs: now)
              }) else { return nil }
        return Self(reason: now >= cutoff ? .cutoffReached : .projectedAfterCutoff,
                    cutoff: cutoff, projectedStart: target)
    }

    var explanation: String {
        switch reason {
        case .projectedAfterCutoff:
            return "I left the first nap out of the plan because the estimate falls outside the usual nap window. I don’t see a nap logged today."
        case .cutoffReached:
            return "The usual nap window has passed. I don’t see a nap logged today."
        }
    }

    // Product hypothesis for clinical review only. Never generate a sleep record,
    // alarm, bedtime shift or cloud instruction from this value.
    static let draftRescueMinutes = 30

    enum DraftOption: Equatable {
        case shortNap(minutes: Int)
        case earlyBedtime
    }

    // No timing is authorized until the pediatric review supplies both limits.
    func draftOptions(at now: Date, usualBedtime: Date?, latestStart: Date?,
                      minimumEveningMinutes: Int?) -> [DraftOption] {
        guard let bedtime = usualBedtime, bedtime > now else { return [] }
        guard let latestStart, let minimumEveningMinutes, minimumEveningMinutes > 0 else { return [] }
        let start = max(now, projectedStart)
        let end = start.addingTimeInterval(Double(Self.draftRescueMinutes) * 60)
        guard start <= latestStart, bedtime.timeIntervalSince(end) >= Double(minimumEveningMinutes) * 60
        else { return [.earlyBedtime] }
        return [.shortNap(minutes: Self.draftRescueMinutes), .earlyBedtime]
    }

    var interpretationPrompt: String {
        """
        Explain a fixed sleep planning decision. \(explanation)
        Choose one emphasis: "window" to explain the estimate limit or "records" to explain missing observations.
        Return only {"focus":"window"} or {"focus":"records"}. Never prescribe sleep or change the plan.
        """
    }

    // Only a presentation choice can cross the provider boundary.
    func interpretation(_ text: String) -> String? {
        guard let value = try? JSONDecoder().decode([String: String].self, from: Data(text.utf8)),
              value.count == 1 else { return nil }
        switch value["focus"] {
        case "window": return explanation + " The window is an estimate and may vary."
        case "records": return "I may be missing a nap entry. Add any sleep you observed to update the plan."
        default: return nil
        }
    }
}

/// Stays on device, separate from the provider snapshot and cache.
struct LocalPlanContext: Equatable {
    let review: AdaptiveSleepPlan?
    let checkInNote: String?
    let needsNapRecord: Bool
    let routineChanged: Bool

    init(review: AdaptiveSleepPlan?, checkIn: DailySleepCheckIn?, hasRecordedNap: Bool) {
        self.review = review
        let answers = checkIn?.answers
        routineChanged = answers?[.routine] == .differentDay
        needsNapRecord = !hasRecordedNap && (answers?[.outcome] != nil ||
            (answers?[.waking] != nil && answers?[.waking] != .noWake) ||
            answers?[.ending] != nil || answers?[.mood] != nil)
        checkInNote = needsNapRecord
            ? "Your check-in mentions a nap. If your baby slept, add the actual times in History to update the plan."
            : checkIn?.guidance
    }

    var message: String? {
        if needsNapRecord { return checkInNote }
        guard let review else { return routineChanged ? checkInNote : nil }
        if routineChanged { return review.explanation + " Your check-in also mentions a change in routine." }
        return review.explanation + " If your baby slept, add the actual times in History."
    }

    #if DEBUG
    func reviewPreview(at now: Date, usualBedtime: Date?, calendar: Calendar,
                       environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        guard environment["ADAPTIVE_PLAN_PREVIEW"] == "1",
              let review, !needsNapRecord, !routineChanged else { return nil }
        // Simulation inputs only. Neither limit has a clinical default.
        let latest = environment["DRAFT_LATEST_START_MINUTE"].flatMap(Int.init).flatMap { minute -> Date? in
            guard (0..<1440).contains(minute) else { return nil }
            return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: now)
        }
        let gap = environment["DRAFT_EVENING_GAP_MINUTES"].flatMap(Int.init)
        let options = review.draftOptions(at: now, usualBedtime: usualBedtime, latestStart: latest,
                                          minimumEveningMinutes: gap)
        let prefix = "Clinical review only · "
        guard !options.isEmpty else {
            return prefix + "Short nap (\(AdaptiveSleepPlan.draftRescueMinutes) min draft) and earlier bedtime need timing criteria."
        }
        return prefix + options.map { option in
            switch option {
            case .shortNap(let minutes): return "Short nap (\(minutes) min draft)"
            case .earlyBedtime: return "Earlier bedtime"
            }
        }.joined(separator: " or ")
    }
    #endif
}
