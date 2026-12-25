import Foundation

struct ScopedSleepGuidance {
    struct Profile: Equatable {
        let generation: UUID?
        let babyName: String?
        let birthDate: Date?

        init(_ store: any PrivateDataStore) {
            generation = store.generationToken
            babyName = store.string(forKey: "babyName")
            birthDate = store.object(forKey: "babyBirthDate") as? Date
        }
    }

    enum Scope: Equatable {
        case sleep(eventID: String)
        case day
        case period(HistoryComparison)
    }

    // Sensitive local context only. Never logged, persisted or sent to the cloud.
    struct Key: Equatable {
        let profile: Profile
        let day: Date
        let calendar: Calendar
        let scope: Scope
        let evidence: String
        let forecast: HomePlanForecast
        let currentEvent: HomePlanPresentation.State?
        let overview: HomeSleepOverview?
    }

    struct Request {
        let key: Key
        let plan: HomePlanPresentation
        let event: HomePlanPresentation.Event?
        let hasLinkedWake: Bool

        init(plan: HomePlanPresentation, evidence: LearningEvidenceSnapshot, profile: Profile,
             event: HomePlanPresentation.Event? = nil) {
            key = Key(profile: profile, day: plan.day, calendar: plan.calendar,
                      scope: event.map { .sleep(eventID: $0.id) } ?? .day,
                      evidence: Self.revision(evidence), forecast: plan.forecast, currentEvent: event?.state,
                      overview: event == nil ? plan.overview : nil)
            self.plan = plan
            self.event = event
            hasLinkedWake = event?.recordID.map { id in
                evidence.wakes.contains { $0.completedNightID == id && $0.source == .verifiedObservation }
            } ?? false
        }

        init(plan: HomePlanPresentation, evidence: LearningEvidenceSnapshot, profile: Profile,
             comparison: HistoryComparison) {
            key = Key(profile: profile, day: plan.day, calendar: plan.calendar, scope: .period(comparison),
                      evidence: Self.revision(evidence), forecast: plan.forecast, currentEvent: nil, overview: nil)
            self.plan = plan
            event = nil
            hasLinkedWake = false
        }

        static func revision(_ evidence: LearningEvidenceSnapshot) -> String {
            let sleeps = evidence.sleeps.map {
                LearningEvidenceIdentity.pack([LearningEvidenceIdentity.sleep($0), $0.record.persistedRevision?.uuidString ?? ""])
            }.sorted()
            let wakes = evidence.wakes.map {
                LearningEvidenceIdentity.pack([LearningEvidenceIdentity.wake($0), $0.record.persistedRevision?.uuidString ?? ""])
            }.sorted()
            let reviews = evidence.daytime.map {
                LearningEvidenceIdentity.pack([$0.coverage.rawValue, $0.confirmedEvidenceIdentity ?? ""])
            }.sorted()
            return LearningEvidenceIdentity.pack([
                String(evidence.storageIsReadable), LearningEvidenceIdentity.pack(sleeps),
                LearningEvidenceIdentity.pack(wakes), LearningEvidenceIdentity.pack(reviews)
            ])
        }
    }

    enum Result: Equatable {
        case guidance(interpretation: String, nextStep: String)
        case insufficient(String)
        case unavailable
        case stale
    }

    struct Summary {
        enum Value: Equatable {
            case time(Date)
            case interval(Date, Date)
            case duration(Int)
            case message(String)
        }

        enum Badge: Equatable {
            case forecast(SleepPlanningSource)
            case verified
            case inProgress
            case endUnconfirmed

            var label: String {
                switch self {
                case .verified: return String(localized: "Verified")
                case .inProgress: return String(localized: "In progress")
                case .endUnconfirmed: return String(localized: "End unconfirmed")
                case .forecast(let source):
                    switch source {
                    case .ageGuidance: return String(localized: "Age-based")
                    case .recordedEstimate: return String(localized: "Age and records")
                    case .activityEstimate: return String(localized: "Age and current sleep")
                    case .routine: return String(localized: "Routine-based")
                    case .recorded, .currentActivity: return String(localized: "Estimate")
                    }
                }
            }
        }

        let label: String
        let value: Value
        var detail: String? = nil
        var badge: Badge? = nil
        let basis: String
    }
}

extension ScopedSleepGuidance.Request {
    private typealias Summary = ScopedSleepGuidance.Summary

    // Read local context separately from generated text and its cache. A day's
    // answers must never describe an individual past recording or a whole period.
    func checkInGuidance(store: SecureDataStore) -> String? {
        guard key.profile.generation == store.generation, store.isAvailable else { return nil }
        switch key.scope {
        case .period: return nil
        case .sleep:
            guard selectedEstimate != nil, key.calendar.isDate(key.day, inSameDayAs: plan.now),
                  event?.kind == .nap || event?.kind == .night else { return nil }
        case .day: break
        }
        guard let input = try? CheckInSession(day: key.day, calendar: key.calendar, store: store).saved,
              !input.answers.isEmpty else { return nil }
        guard key.calendar.isDate(key.day, inSameDayAs: plan.now) else { return input.recap }
        let yesterday = key.calendar.date(byAdding: .day, value: -1, to: key.day).flatMap {
            try? CheckInSession(day: $0, calendar: key.calendar, store: store).saved
        }
        return input.guidance(comparedWith: yesterday)
    }

    var selectedEstimate: HomePlanForecast.Estimate? {
        guard let event, event.state == .expected, event.recordID == nil, let estimate = event.estimate,
              [.ageGuidance, .recordedEstimate, .activityEstimate, .routine].contains(estimate.source),
              estimate.time.timeIntervalSinceReferenceDate.isFinite else { return nil }
        if let window = estimate.window {
            guard window.lowerBound.timeIntervalSinceReferenceDate.isFinite,
                  window.upperBound.timeIntervalSinceReferenceDate.isFinite,
                  window.upperBound >= plan.now else { return nil }
        } else if estimate.time < plan.now {
            return nil
        }
        return estimate
    }

    var summary: ScopedSleepGuidance.Summary {
        if case .period(let comparison) = key.scope {
            let prior = comparison.label(comparison.previousDates, calendar: key.calendar)
            let detail = comparison.previous.map {
                "Previously \(TimeFormat.minutes($0.total)) per day · \($0.count) days"
            }
            return Summary(label: "Recorded sleep per day · \(comparison.current.count) days",
                           value: .duration(comparison.current.total), detail: detail,
                           basis: "Earlier period: \(prior). Only measurable recorded days are included. Missing entries may affect these averages.")
        }
        guard let event else { return daySummary }
        switch event.state {
        case .expected:
            return forecastSummary(for: event.kind)
        case .missing:
            let label = event.kind == .wake ? String(localized: "Morning wake") : String(localized: "Sleep record")
            return Summary(label: label, value: .message(String(localized: "Not recorded")),
                           basis: String(localized: "No observed time is available for this selection."))
        case .active, .review:
            let started = event.kind == .night ? String(localized: "Night sleep started") : String(localized: "Nap started")
            let value = event.start.map(Summary.Value.time) ?? .message(String(localized: "Start time unavailable"))
            let isActive = event.state == .active
            let elapsed = isActive ? event.elapsed.map { String(localized: "\(TimeFormat.minutes($0)) elapsed since start") } : nil
            return Summary(label: started, value: value, detail: elapsed,
                           badge: isActive ? .inProgress : .endUnconfirmed,
                           basis: String(localized: "Based on the recorded start time."))
        case .recorded:
            return recordedSummary(for: event)
        }
    }

    private func recordedSummary(for event: HomePlanPresentation.Event) -> Summary {
        let label: String
        switch event.kind {
        case .nap: label = String(localized: "Recorded nap")
        case .night: label = String(localized: "Recorded night sleep")
        case .wake: label = String(localized: "Recorded morning wake")
        }
        guard let start = event.start else {
            return Summary(label: label, value: .message(String(localized: "Start time unavailable")),
                           basis: String(localized: "No observed time is available for this selection."))
        }
        let verified: Summary.Badge? = event.verified ? .verified : nil
        if event.kind == .wake {
            return Summary(label: label, value: .time(start), badge: verified,
                           basis: String(localized: "Based on the recorded morning wake."))
        }
        guard let end = event.end else {
            return Summary(label: label, value: .time(start), badge: .endUnconfirmed,
                           basis: String(localized: "Based on the recorded start time."))
        }
        let net = event.minutes.map { String(localized: "\(TimeFormat.minutes($0)) net sleep") }
        let basis = net == nil ? String(localized: "Based on the recorded start and end times.") :
            String(localized: "Based on recorded sleep times and any recorded awake breaks.")
        return Summary(label: label, value: .interval(start, end),
                       detail: net ?? String(localized: "Net sleep unavailable"), badge: verified, basis: basis)
    }

    private func forecastSummary(for kind: HomePlanPresentation.Kind) -> Summary {
        let estimate = selectedEstimate
        let label: String
        switch kind {
        case .night: label = estimate?.window == nil ? String(localized: "Suggested bedtime") : String(localized: "Suggested bedtime window")
        case .nap: label = estimate?.window == nil ? String(localized: "Suggested nap time") : String(localized: "Suggested nap window")
        case .wake: label = estimate?.window == nil ? String(localized: "Expected wake time") : String(localized: "Expected wake window")
        }
        guard let estimate else {
            return Summary(label: label, value: .message(String(localized: "Estimate unavailable")),
                           basis: String(localized: "No current estimate is available for this selection."))
        }
        let value = estimate.window.map { Summary.Value.interval($0.lowerBound, $0.upperBound) } ?? .time(estimate.time)
        let basis: String
        switch estimate.source {
        case .ageGuidance: basis = String(localized: "Based on age guidance.")
        case .recordedEstimate: basis = String(localized: "Based on age guidance and the recorded sleep or wake.")
        case .activityEstimate: basis = String(localized: "Based on age guidance and the current sleep.")
        case .routine: basis = String(localized: "Based on the saved sleep routine.")
        case .recorded, .currentActivity: basis = String(localized: "Based on the current planning estimate.")
        }
        return Summary(label: label, value: value, badge: .forecast(estimate.source), basis: basis)
    }

    private var daySummary: Summary {
        let overview = plan.overview
        let label = overview.includesElapsedSleep ? String(localized: "Recorded sleep so far") : String(localized: "Recorded sleep")
        let value = overview.recordedMinutes.map(Summary.Value.duration) ?? .message(String(localized: "Total unavailable"))
        let hasObservations = overview.wake != nil || overview.napCount > 0 || overview.hasNight
        return Summary(label: label, value: value, basis: hasObservations
            ? String(localized: "Based on the observations recorded for this sleep day.")
            : String(localized: "No sleep or wake observations are available for this day."))
    }
}

extension InsightAgentProtocol {
    /// Scoped interpretation uses the same on-device coaching boundary as the main Coach.
    /// Historical requests have their own observations and no present-day estimates.
    func scopedGuidance(for request: ScopedSleepGuidance.Request) -> ScopedSleepGuidance.Result {
        let plan = request.plan
        guard plan.readable else { return .unavailable }
        if case .period(let comparison) = request.key.scope {
            return .guidance(interpretation: comparison.interpretation, nextStep: comparison.nextStep)
        }
        guard let event = request.event else { return dayGuidance(plan.overview) }
        if event.recordID == nil, plan.isMissingNightContext(.event(event.id)) {
            let context: String
            if let minutes = plan.overview.recordedMinutes {
                let total = TimeFormat.minutes(minutes)
                context = String(localized: "The daytime log shows \(total) of recorded sleep. Without the night’s actual start, its duration and the full sleep day are unknown.")
            } else if plan.overview.napCount > 0 {
                context = String(localized: "This day has recorded naps, and the night’s start is still unknown. Guidance for the whole sleep day needs the actual night record.")
            } else {
                context = String(localized: "This day has a recorded morning wake. The night’s start is still unknown, so the app can’t measure the full sleep day.")
            }
            return .guidance(interpretation: context,
                nextStep: String(localized: "Record the night’s actual start if you observed it. If the night has ended, add the end you observed too."))
        }
        if let estimate = request.selectedEstimate {
            let context: String
            switch estimate.source {
            case .recordedEstimate:
                context = String(localized: "This estimate combines general age guidance with the most recent recorded wake or sleep end on this day.")
            case .activityEstimate:
                context = String(localized: "This age-based estimate depends on when the current sleep ends. It can change after the actual end is recorded.")
            default:
                context = String(localized: "The estimated window is a planning reference. Sleep cues and new observations can change the plan.")
            }
            return .guidance(
                interpretation: context,
                nextStep: String(localized: "Watch for your baby’s sleep cues. Record the actual start when this sleep begins.")
            )
        }
        switch event.state {
        case .active:
            if event.elapsed == nil {
                return .guidance(
                    interpretation: String(localized: "This sleep is open, but there is a gap in the timing. The app cannot establish its full elapsed duration."),
                    nextStep: String(localized: "Review the start and record the actual end when your baby wakes.")
                )
            }
            return .guidance(
                interpretation: String(localized: "The recorded start anchors this ongoing sleep. The final net duration will use the observed end and any recorded awake breaks."),
                nextStep: String(localized: "Log awake breaks if they occur and record the end when your baby wakes.")
            )
        case .review:
            return .guidance(
                interpretation: String(localized: "The start of this sleep is recorded. Its end needs confirmation before the interval can contribute a net duration."),
                nextStep: String(localized: "Review this sleep in Day Detail and enter the end time if you observed it.")
            )
        case .recorded:
            return recordedGuidance(event, linkedWake: request.hasLinkedWake)
        case .missing, .expected:
            return .insufficient(String(localized: "A recorded observation or a current estimate is needed to review this sleep."))
        }
    }

    private func recordedGuidance(_ event: HomePlanPresentation.Event, linkedWake: Bool) -> ScopedSleepGuidance.Result {
        if event.kind == .wake {
            return .guidance(
                interpretation: String(localized: "This morning wake anchors the selected sleep day and gives the first awake stretch a recorded starting point."),
                nextStep: String(localized: "Use Day Detail to check the first nap against this wake. If the wake time was entered incorrectly, edit the recorded wake.")
            )
        }
        guard let minutes = event.minutes, let end = event.end, let start = event.start else {
            return .guidance(
                interpretation: String(localized: "The interval is recorded, but some of the sleep and awake time cannot be separated reliably."),
                nextStep: String(localized: "Review overlapping records and any unfinished awake breaks in Day Detail.")
            )
        }
        let net = TimeFormat.minutes(minutes)
        let awakeMinutes = Int(end.timeIntervalSince(start) / 60) - minutes
        if event.kind == .night {
            let detail = linkedWake
                ? String(localized: "The recorded night contains \(net) of net sleep and ends at its linked morning wake.")
                : String(localized: "The recorded night contains \(net) of net sleep. Check the following morning entry to review the wake boundary.")
            return .guidance(
                interpretation: detail,
                nextStep: String(localized: "Check the night and its awake breaks together in Day Detail when reviewing this sleep day.")
            )
        }
        if awakeMinutes > 0 {
            return .guidance(
                interpretation: String(localized: "Awake time reduced this nap’s net sleep to \(net). The recorded end still gives the next awake stretch a starting point."),
                nextStep: String(localized: "Keep recording the start and end of any breaks so the app can distinguish time awake from time asleep.")
            )
        }
        return .guidance(
            interpretation: String(localized: "This nap contributed \(net) of recorded sleep. Its observed end anchors the following awake stretch within this day."),
            nextStep: String(localized: "Use this nap’s recorded end to review the following awake stretch in Day Detail.")
        )
    }

    private func dayGuidance(_ overview: HomeSleepOverview) -> ScopedSleepGuidance.Result {
        guard overview.wake != nil || overview.napCount > 0 || overview.hasNight else {
            return .insufficient(String(localized: "Record an observed wake or sleep for this day to get guidance."))
        }
        let total = overview.recordedMinutes.map {
            String(localized: "\(TimeFormat.minutes($0)) of net sleep was measured")
        } ?? String(localized: "Net sleep could not be measured yet")
        let naps = overview.napCount == 1 ? String(localized: "one recorded nap") :
            String(localized: "\(overview.napCount) recorded naps")
        let breaks = overview.breakMinutes.map {
            String(localized: "\(TimeFormat.minutes($0)) of recorded awake breaks")
        } ?? String(localized: "no measured awake breaks")
        let night = overview.nightMinutes.map {
            String(localized: "\(TimeFormat.minutes($0)) of recorded night sleep")
        } ?? String(localized: "night duration unconfirmed")
        let interpretation = String(localized: "\(total). The day has \(naps), \(breaks), and \(night).")
        let next: String
        if overview.wake == nil || overview.followingWake == nil {
            next = String(localized: "Check both morning wakes to establish the day’s wake-to-wake scope. Only enter a time you observed.")
        } else if overview.limitation == .conflict || overview.limitation == .unresolvedBreak || overview.limitation == .unresolved {
            next = String(localized: "Review the sleep ends and awake breaks in Day Detail before comparing this day with others.")
        } else if overview.coverage != .confirmedComplete {
            next = String(localized: "Use the daytime recording review to confirm whether any naps or breaks are missing before using this day to look for patterns.")
        } else {
            next = String(localized: "Daytime coverage was reviewed. Check the recorded wakes and night alongside the daytime log when comparing this day with others.")
        }
        return .guidance(interpretation: interpretation, nextStep: next)
    }
}
