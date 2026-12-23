import Foundation

/// Display values from the existing planning service. No observation is created here.
struct HomePlanForecast: Equatable {
    struct Estimate: Equatable {
        let time: Date
        var window: ClosedRange<Date>? = nil
        let source: SleepPlanningSource
    }

    var nextNap: Estimate? = nil
    var bedtime: Estimate? = nil
    var routineBedtime: Date? = nil
    var napEnd: Date? = nil
    var morningWake: Estimate? = nil
    var nextIsBedtime = false
    var unavailability: SleepPlanningUnavailable? = nil
}

struct HomePlanPresentation {
    enum Kind { case wake, nap, night }
    enum State: Equatable { case recorded, active, review, expected, missing }
    enum Selection: Equatable {
        case summary, now, event(String), awake(NapRecordingWindow)

        var isAwakeWindow: Bool {
            if case .awake = self { return true }
            return false
        }
    }
    enum Action: Equatable {
        case addNap, addNapInWindow(NapRecordingWindow), addHistoricalSleep, recordNight
        case finishNap(UUID), addBreak(UUID), endNight(UUID, review: Bool)
        case editNap(UUID), editWake(UUID), confirmWake, recordWake, stillAwake, details(Date)
    }

    struct Event: Identifiable {
        let id: String
        let kind: Kind
        let state: State
        var recordID: UUID? = nil
        var start: Date? = nil
        var end: Date? = nil
        var minutes: Int? = nil
        var elapsed: Int? = nil
        var number: Int? = nil
        var verified = false
        var estimate: HomePlanForecast.Estimate? = nil
    }

    let day: Date
    let today: Date
    let evaluation: SleepEvaluation
    let assessment: SleepStateAssessment
    let forecast: HomePlanForecast
    let overview: HomeSleepOverview
    let readable: Bool
    let hasWakeConflict: Bool
    let isEmptyDay: Bool
    let wake: Event
    let bedtime: Event
    let naps: [Event]
    let otherNights: [Event]
    let awakeWindows: [NapRecordingWindow]
    let nextNap: Event?
    let defaultSelection: Selection
    let liveNapNumber: Int?

    var now: Date { evaluation.now }
    var calendar: Calendar { evaluation.calendar }
    var isHistorical: Bool { day != today }
    var needsNightRecord: Bool { assessment.dayBoundary == .missingNight(day) }
    var isPastCalendarDay: Bool { day < calendar.startOfDay(for: now) }
    var isEmptyHistoricalDay: Bool { isEmptyDay && isHistorical }
    var isEmptyToday: Bool { isEmptyDay && !isHistorical }
    var isEmpty: Bool { wake.start == nil && naps.isEmpty && bedtime.recordID == nil }
    var hasIncompleteNight: Bool {
        needsNightRecord || (isPastCalendarDay && !isEmpty && bedtime.state == .missing)
    }
    var lastRecordedDaytimeEvent: Event? {
        ([wake] + naps).filter { $0.state == .recorded }.max {
            ($0.end ?? $0.start ?? .distantPast) < ($1.end ?? $1.start ?? .distantPast)
        }
    }
    var events: [Event] {
        [wake] + (naps + [nextNap, bedtime].compactMap { $0 } + otherNights).sorted {
            ($0.start ?? .distantFuture, $0.id) < ($1.start ?? .distantFuture, $1.id)
        }
    }
    var domain: ClosedRange<Date>? {
        guard let start = wake.start, let end = bedtime.start, start < end,
              end.timeIntervalSince(start).isFinite else { return nil }
        return start...end
    }

    init(evidence: LearningEvidenceSnapshot, evaluation: SleepEvaluation, selectedDay: Date?,
         forecast: HomePlanForecast = .init()) {
        self.evaluation = evaluation
        readable = evidence.storageIsReadable
        let now = evaluation.now
        let calendar = evaluation.calendar
        let records = evidence.sleeps.map(\.record)
        let wakes = evidence.wakes.map(\.record)
        let state = SleepStateCalculator.assess(records: records, wakes: wakes, evaluation: evaluation)
        assessment = state
        let current: SleepRecord?
        if case .unconfirmed = state.state, state.dayBoundary != .morningWake {
            current = state.reviewRecord
        } else {
            current = state.active?.record
        }
        let currentDay: Date
        if case .missingNight(let owner) = state.dayBoundary {
            currentDay = owner
        } else {
            currentDay = calendar.startOfDay(for: current?.date ?? now)
        }
        let day = selectedDay.map { calendar.startOfDay(for: min($0, now)) } ?? currentDay
        self.day = day
        today = currentDay
        let carriesCurrentNight = current?.kind == .nightSleep && state.active != nil
        let showsCurrentForecast = day == currentDay && (calendar.isDate(day, inSameDayAs: now) || carriesCurrentNight)
        let missingNight = state.dayBoundary == .missingNight(day)
        var dayForecast = showsCurrentForecast && !missingNight ? forecast : .init()
        if showsCurrentForecast, missingNight, let estimate = forecast.bedtime,
           estimate.time >= now || estimate.window.map({ $0.upperBound >= now }) == true {
            dayForecast.bedtime = estimate
        }
        if showsCurrentForecast, !missingNight, dayForecast.routineBedtime == nil, let routine = evaluation.routine {
            dayForecast.routineBedtime = routine.bedtime(on: day, calendar: calendar)
        }
        self.forecast = dayForecast
        let observedWake = DailyWakeRecord.uniqueObservation(in: wakes, on: day, at: now, calendar: calendar)
        let dayWakes = wakes.filter {
            $0.day.timeIntervalSinceReferenceDate.isFinite && calendar.isDate($0.day, inSameDayAs: day)
        }
        hasWakeConflict = dayWakes.count > 1
        func verified(_ id: UUID, sources: [(UUID, LearningEvidenceSource)], otherIDs: [UUID]) -> Bool {
            let matches = sources.filter { $0.0 == id }
            return matches.count == 1 && matches.first?.1 == .verifiedObservation && !otherIDs.contains(id)
        }
        let sleepSources = evidence.sleeps.map { ($0.record.id, $0.source) }
        let wakeSources = evidence.wakes.map { ($0.record.id, $0.source) }
        wake = Event(id: observedWake.map { "record:\($0.id.uuidString)" } ?? "morningWake",
                     kind: .wake, state: observedWake == nil ? .missing : .recorded,
                     recordID: observedWake?.id, start: observedWake?.wakeTime,
                     verified: observedWake.map { verified($0.id, sources: wakeSources, otherIDs: records.map(\.id)) } ?? false)
        let accounting = SleepAccounting(records: records, now: now, calendar: calendar)
        isEmptyDay = evidence.storageIsReadable && (day == currentDay || day < calendar.startOfDay(for: now)) &&
            state.dayBoundary != .missingNight(day) && dayWakes.isEmpty && accounting.records(on: day).isEmpty
        let items = SleepTimelineCalculator(records: records, wakeRecord: observedWake, now: now,
                                            calendar: calendar, day: day, assessment: state).calculate()
        var recordedNaps: [Event] = []
        var recordedNights: [Event] = []
        var seen: Set<UUID> = []
        for item in items {
            guard case .recorded(let id) = item.source, item.sleepDay == day,
                  let start = item.time, start.timeIntervalSinceReferenceDate.isFinite, start <= now,
                  seen.insert(id).inserted else { continue }
            let status: State = item.isActive ? .active : (item.observedEnd == nil ? .review : .recorded)
            let isVerified = verified(id, sources: sleepSources, otherIDs: wakes.map(\.id))
            switch item.kind {
            case .nap:
                recordedNaps.append(Event(id: item.id, kind: .nap, state: status, recordID: id,
                    start: start, end: item.observedEnd, minutes: item.durationMinutes,
                    elapsed: item.elapsedMinutes, number: recordedNaps.count + 1, verified: isVerified))
            case .bedtime:
                recordedNights.append(Event(id: item.id, kind: .night, state: status, recordID: id,
                    start: start, end: item.observedEnd, minutes: item.durationMinutes,
                    elapsed: item.elapsedMinutes, verified: isVerified))
            case .wake, .plan: break
            }
        }
        naps = recordedNaps
        let bedtimeEstimate = dayForecast.bedtime.flatMap { estimate in
            (observedWake.map { $0.wakeTime < estimate.time } ?? true) ? estimate : nil
        }
        let night = recordedNights.first ?? Event(id: "bedtime", kind: .night,
            state: bedtimeEstimate == nil ? .missing : .expected, start: bedtimeEstimate?.time, estimate: bedtimeEstimate)
        bedtime = night
        awakeWindows = readable && !hasWakeConflict && recordedNights.count <= 1
            ? Self.windows(wake: wake, naps: recordedNaps, night: recordedNights.first,
                           day: day, accounting: accounting, assessment: state)
            : []
        otherNights = Array(recordedNights.dropFirst())
        if recordedNights.isEmpty, let estimate = dayForecast.nextNap,
           bedtimeEstimate.map({ estimate.time < $0.time }) ?? true {
            nextNap = Event(id: "nextNap", kind: .nap, state: .expected, start: estimate.time,
                            number: recordedNaps.count + 1, estimate: estimate)
        } else {
            nextNap = nil
        }
        liveNapNumber = state.active.flatMap { active in
            let owned = accounting.records(on: active.record.date)
                .filter { $0.kind == .dayNap && $0.date <= now }
                .sorted { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }
            return owned.firstIndex { $0.id == active.record.id }.map { $0 + 1 }
        }

        let followingDay = calendar.date(byAdding: .day, value: 1, to: day)
        let following = followingDay.flatMap { DailyWakeRecord.uniqueObservation(in: wakes, on: $0, at: now, calendar: calendar) }
        let review = evidence.daytime.first {
            $0.morningWakeID == observedWake?.id && $0.followingWakeID == following?.id && $0.source == .verifiedObservation
        }
        let activeID = state.active.flatMap { $0.elapsed == nil ? nil : $0.record.id }
        overview = HomeSleepOverview(accounting: accounting, day: day, activeID: activeID,
                                     wake: observedWake?.wakeTime, followingWake: following?.wakeTime,
                                     coverage: review?.coverage ?? .unknown)
        if day != currentDay || !readable {
            defaultSelection = .summary
        } else if let current, let event = (recordedNaps + recordedNights).first(where: { $0.recordID == current.id }) {
            defaultSelection = .event(event.id)
        } else if night.state == .recorded {
            defaultSelection = .event(night.id)
        } else if state.dayBoundary == .missingNight(day) {
            defaultSelection = .now
        } else if isEmptyDay || state.dayBoundary == .morningWake {
            defaultSelection = .event(wake.id)
        } else if dayForecast.nextIsBedtime && bedtimeEstimate != nil {
            defaultSelection = .event(night.id)
        } else {
            defaultSelection = .now
        }
    }

    /// Forecasts never establish the end of an observed awake interval.
    private static func windows(wake: Event, naps: [Event], night: Event?, day: Date,
                                accounting: SleepAccounting, assessment: SleepStateAssessment) -> [NapRecordingWindow] {
        let now = accounting.now
        let calendar = DaytimeReviewWindow.capture(accounting.calendar)
        let today = calendar.isDate(day, inSameDayAs: now)
        if today, case .conflicting = assessment.state { return [] }
        let boundaries = [wake] + naps
        var result: [NapRecordingWindow] = []
        for (index, previous) in boundaries.enumerated() {
            let next = index < naps.count ? naps[index] : night
            guard let start = previous.kind == .wake ? previous.start : previous.end,
                  calendar.isDate(start, inSameDayAs: day) else { continue }
            if next == nil {
                guard today, assessment.anchor?.date == start else { continue }
            }
            let end = next?.start ?? now
            guard let minutes = accounting.recordedAwakeMinutes(from: start, until: end), minutes >= 1 else { continue }
            result.append(NapRecordingWindow(calendar: calendar, start: start, nextSleep: next?.start,
                                             afterID: previous.id, beforeID: next?.id))
        }
        return result
    }

    func selection(_ requested: Selection?) -> Selection {
        if let requested, case .awake(let window) = requested, awakeWindows.contains(window) { return requested }
        if let requested, case .event(let id) = requested, event(id: id) != nil { return requested }
        return defaultSelection
    }

    func event(id: String) -> Event? { events.first { $0.id == id } }

    func event(for selection: Selection) -> Event? {
        guard case .event(let id) = selection else { return nil }
        return event(id: id)
    }

    func isMissingNightContext(_ selection: Selection) -> Bool {
        needsNightRecord && (selection == .now || selection == .event(bedtime.id))
    }

    func coachEvent(for selection: Selection) -> Event? {
        if isMissingNightContext(selection) { return bedtime }
        if let event = event(for: selection), event.state != .missing { return event }
        return selection == .now ? nextNap : nil
    }

    func recordingAction(forEndpoint event: Event) -> Action? {
        guard readable else { return nil }
        if isEmptyDay, event.id == wake.id {
            return !isHistorical && assessment.dayBoundary == .morningWake ? .confirmWake : .recordWake
        }
        guard event.id == bedtime.id else { return nil }
        if isEmptyDay { return .recordNight }
        guard event.state == .missing, actions(for: .event(event.id)).contains(.recordNight) else { return nil }
        return .recordNight
    }

    func actions(for selection: Selection) -> [Action] {
        let details: Action = .details(day)
        guard readable else { return [details] }
        if isEmptyHistoricalDay { return [.recordWake, .addHistoricalSleep] }
        if isMissingNightContext(selection) { return [.recordNight, .stillAwake] }
        switch selection {
        case .awake(let window):
            return awakeWindows.contains(window) ? [.addNapInWindow(window)] : []
        case .summary:
            if !isPastCalendarDay, wake.start == nil, !hasWakeConflict, assessment.active == nil {
                return [.recordWake, details]
            }
            return [details]
        case .now:
            if isHistorical { return [details] }
            if isEmpty && !hasWakeConflict { return [.addNap, .recordWake] }
            if case .observed = assessment.state, actions(for: .event(bedtime.id)).contains(.recordNight) {
                return [.addNap, .recordNight]
            }
            return [.addNap]
        case .event: break
        }
        guard let event = event(for: selection) else { return [details] }
        switch event.kind {
        case .wake:
            if let id = event.recordID { return [.editWake(id)] }
            guard !isHistorical, !hasWakeConflict, !isPastCalendarDay, assessment.active == nil else { return [details] }
            return assessment.dayBoundary == .morningWake ? [.confirmWake, .addNap] : [.recordWake, .addNap]
        case .nap:
            if let id = event.recordID {
                return !isHistorical && event.state == .active ? [.finishNap(id), .addBreak(id)] : [.editNap(id), details]
            }
            return isHistorical ? [details] : [.addNap]
        case .night:
            if let id = event.recordID {
                if !isHistorical && event.state == .active { return [.endNight(id, review: false), details] }
                if !isHistorical && event.state == .review { return [.endNight(id, review: true), details] }
                return [details]
            }
            if isPastCalendarDay, !isEmpty {
                return [.recordNight, details]
            }
            guard !isHistorical, assessment.active == nil, assessment.reviewRecord == nil,
                  assessment.dayBoundary != .morningWake, !hasWakeConflict else { return [details] }
            return [.recordNight]
        }
    }
}

extension NapRecordingWindow {
    /// The gap may have been split or its wake corrected while the sheet was open.
    /// Revalidate the same neighbors under the recording lock before creating a nap.
    func saveNap(_ record: SleepRecord, using persistence: SleepRecordPersistence, evaluation: SleepEvaluation) -> Bool {
        ObservationStorage.lock.lock()
        defer { ObservationStorage.lock.unlock() }
        guard record.kind == .dayNap, record.recordingDraft, record.recordingBaseline == nil else { return false }
        if record.isOngoing {
            guard allowsLiveStart(record.date, now: evaluation.now) else { return false }
        } else {
            guard let end = record.completedEnd(at: evaluation.now),
                  contains(start: record.date, end: end, now: evaluation.now) else { return false }
        }
        let latest = TrustedObservationAdapter(defaults: persistence.defaults).snapshot(includeDaytime: false, calendar: calendar)
        guard latest.storageIsReadable else { return false }
        // A retry after a partial write still belongs to the original creation intent.
        if !latest.sleeps.contains(where: { $0.record.id == record.id }) {
            let plan = HomePlanPresentation(evidence: latest, evaluation: evaluation, selectedDay: start)
            guard plan.awakeWindows.contains(self) else { return false }
        }
        return persistence.saveRecording(record, now: evaluation.now)
    }
}

/// Projects the same observed interval into both its ribbon and its label's anchor.
struct HomePlanArcLayout {
    struct Marker {
        let event: HomePlanPresentation.Event
        let center: Double?
        let segment: ClosedRange<Double>?
    }

    let domain: ClosedRange<Date>?
    let usesEventOrder: Bool
    let markers: [Marker]

    init(plan: HomePlanPresentation) {
        let events = (plan.naps + plan.otherNights).sorted {
            ($0.start ?? .distantFuture, $0.id) < ($1.start ?? .distantFuture, $1.id)
        }
        let intervals = events.map { event -> ClosedRange<Date>? in
            let end = event.end ?? (event.state == .active && event.elapsed != nil ? plan.now : nil)
            guard event.kind == .nap, let start = event.start, let end, end > start,
                  end.timeIntervalSince(start).isFinite else { return nil }
            return start...end
        }
        // If a boundary can't contain the observed naps, showing them in order keeps all observations visible.
        let scale: ClosedRange<Date>? = plan.domain.flatMap { bounds in
            intervals.compactMap { $0 }.allSatisfy { bounds.contains($0.lowerBound) && bounds.contains($0.upperBound) }
                ? bounds : nil
        }
        domain = scale
        usesEventOrder = scale == nil && (!events.isEmpty || plan.needsNightRecord)
        markers = zip(events, intervals).enumerated().map { index, item in
            let (event, interval) = item
            if let scale {
                let segment = interval.map { Self.fraction($0.lowerBound, in: scale)...Self.fraction($0.upperBound, in: scale) }
                let center = segment.map { ($0.lowerBound + $0.upperBound) / 2 } ?? event.start.map {
                    let end = event.end ?? (event.state == .active && event.elapsed != nil ? plan.now : $0)
                    return Self.fraction($0.addingTimeInterval(end.timeIntervalSince($0) / 2), in: scale)
                }
                return Marker(event: event, center: center, segment: segment)
            }

            let position = Self.orderedPosition(index: index, count: events.count)
            return Marker(event: event, center: position.center, segment: interval.map { _ in position.segment })
        }
    }

    static func orderedPosition(index: Int, count: Int) -> (center: Double, segment: ClosedRange<Double>) {
        let step = 0.88 / Double(count)
        let center = 0.06 + step * (Double(index) + 0.5)
        let halfWidth = min(0.055, 0.20 / Double(count))
        return (center, (center - halfWidth)...(center + halfWidth))
    }

    // Use the visible ribbons, including their not-to-scale positions when bedtime is unknown.
    func awakeRange(_ window: NapRecordingWindow) -> ClosedRange<Double>? {
        let left = markers.first { $0.event.id == window.afterID }?.segment?.upperBound ?? 0
        let next = markers.first { $0.event.id == window.beforeID }
        let right = next?.segment?.lowerBound ?? next?.center ?? 1
        guard left < right, left >= 0, right <= 1 else { return nil }
        return left...right
    }

    func fraction(at date: Date) -> Double? { domain.map { Self.fraction(date, in: $0) } }

    private static func fraction(_ date: Date, in domain: ClosedRange<Date>) -> Double {
        date.timeIntervalSince(domain.lowerBound) / domain.upperBound.timeIntervalSince(domain.lowerBound)
    }
}

enum HomeGreeting {
    enum DayPart: Equatable { case morning, afternoon, evening }

    static func dayPart(at date: Date, calendar: Calendar) -> DayPart {
        switch calendar.component(.hour, from: date) {
        case 5..<12: return .morning
        case 12..<18: return .afternoon
        default: return .evening
        }
    }

    static func text(name: String, at date: Date, calendar: Calendar) -> String {
        switch dayPart(at: date, calendar: calendar) {
        case .morning:
            return name.isEmpty ? String(localized: "Good morning") : String(localized: "Good morning, \(name)")
        case .afternoon:
            return name.isEmpty ? String(localized: "Good afternoon") : String(localized: "Good afternoon, \(name)")
        case .evening:
            return name.isEmpty ? String(localized: "Good evening") : String(localized: "Good evening, \(name)")
        }
    }
}

struct HomeSleepOverview: Equatable {
    let recordedMinutes: Int?
    let napCount: Int
    let ongoingNap: Bool
    let breakCount: Int
    let breakMinutes: Int?
    let nightMinutes: Int?
    let hasNight: Bool
    let ongoingNight: Bool
    let wake: Date?
    let followingWake: Date?
    let coverage: LearningNapCoverage
    let limitation: SleepPlanningUnavailable?
    var includesElapsedSleep: Bool { ongoingNap || ongoingNight }

    init(accounting: SleepAccounting, day: Date, activeID: UUID?, wake: Date?, followingWake: Date?,
         coverage: LearningNapCoverage) {
        self.wake = wake
        self.followingWake = followingWake
        self.coverage = coverage
        let records = accounting.records(on: day).filter {
            $0.date.timeIntervalSinceReferenceDate.isFinite && $0.date <= accounting.now
        }
        let naps = records.filter { $0.kind == .dayNap }
        let nights = records.filter { $0.kind == .nightSleep }
        napCount = Set(naps.map(\.id)).count
        let active = (naps + nights).first { $0.id == activeID && $0.isOngoing }
        ongoingNap = active?.kind == .dayNap
        ongoingNight = active?.kind == .nightSleep
        hasNight = !nights.isEmpty
        let total = accounting.recordedProgress(on: day, active: active)
        recordedMinutes = total.minutes
        limitation = total.unavailableReason
        nightMinutes = accounting.recordedProgress(on: day, kind: .nightSleep, active: active).minutes
        let breaks = accounting.recordedBreaks(on: day, active: active)
        breakCount = breaks.count
        breakMinutes = breaks.minutes
    }
}

struct HomePlanUpdate: Identifiable {
    enum Surface: Equatable { case home, dayDetail }
    enum Subject: Equatable { case sleep(SleepKind), morningWake, deletion }
    enum Result {
        case complete([HomePlanChange], guidanceNeedsRefresh: Bool)
        case unavailable(canRetry: Bool)
    }

    let id: UUID
    let surface: Surface
    let subject: Subject
    let days: [Date]
    let calendar: Calendar
    var result: Result? = nil

    /// One day is already named in the header. Adjacent-day changes retain their ownership in each row.
    var includesChangeDates: Bool {
        var affectedDays = days
        if case .some(.complete(let changes, _)) = result {
            affectedDays += changes.map(\.day)
        }
        return Set(affectedDays.map { calendar.startOfDay(for: $0) }).count > 1
    }
}

/// Differences between the actual Home projections at a shared evaluation time.
struct HomePlanChange: Equatable {
    enum Field: Equatable {
        case napStart, napEnd, nightStart, nightEnd, recordedSleep, morningWake, followingWake, daytimeCoverage
        case nextNap, bedtime, expectedMorningWake, estimatedNapEnd
    }

    enum Value: Equatable {
        case time(Date)
        case duration(Int)
        case estimate(HomePlanForecast.Estimate)
        case coverage(LearningNapCoverage)
        case timeUnconfirmed
        case durationUnavailable(SleepPlanningUnavailable?)
        case estimateUnavailable

        var hasComparableValue: Bool {
            switch self {
            case .time, .duration, .estimate: return true
            default: return false
            }
        }
    }

    let day: Date
    let field: Field
    let before: Value?
    let after: Value

    static func changes(from before: HomePlanPresentation, to after: HomePlanPresentation) -> [Self] {
        var changes: [Self] = []
        func add(_ field: Field, _ previous: Value?, _ current: Value?) {
            guard previous != current, let current else { return }
            let baseline = previous?.hasComparableValue == true && current.hasComparableValue ? previous : nil
            changes.append(.init(day: after.day, field: field, before: baseline, after: current))
        }

        let previousSleeps = before.naps + [before.bedtime] + before.otherNights
        for event in after.naps + [after.bedtime] + after.otherNights {
            guard let id = event.recordID else { continue }
            let previous = previousSleeps.first { $0.recordID == id }
            let isNight = event.kind == .night
            add(isNight ? .nightStart : .napStart, previous?.start.map(Value.time), event.start.map(Value.time))
            let previousEnd = previous?.end.map(Value.time)
            add(isNight ? .nightEnd : .napEnd, previousEnd,
                event.end.map(Value.time) ?? (previousEnd == nil ? nil : .timeUnconfirmed))
        }

        func total(_ overview: HomeSleepOverview) -> Value {
            overview.recordedMinutes.map(Value.duration) ?? .durationUnavailable(overview.limitation)
        }
        add(.recordedSleep, total(before.overview), total(after.overview))
        add(.morningWake, before.overview.wake.map(Value.time) ?? .timeUnconfirmed,
            after.overview.wake.map(Value.time) ?? .timeUnconfirmed)
        add(.followingWake, before.overview.followingWake.map(Value.time) ?? .timeUnconfirmed,
            after.overview.followingWake.map(Value.time) ?? .timeUnconfirmed)
        add(.daytimeCoverage, .coverage(before.overview.coverage), .coverage(after.overview.coverage))

        add(.nextNap, before.nextNap?.estimate.map(Value.estimate) ?? .estimateUnavailable,
            after.nextNap?.estimate.map(Value.estimate) ?? .estimateUnavailable)
        add(.bedtime, before.bedtime.estimate.map(Value.estimate) ?? .estimateUnavailable,
            after.bedtime.estimate.map(Value.estimate) ?? .estimateUnavailable)
        add(.expectedMorningWake, before.forecast.morningWake.map(Value.estimate) ?? .estimateUnavailable,
            after.forecast.morningWake.map(Value.estimate) ?? .estimateUnavailable)
        add(.estimatedNapEnd, before.forecast.napEnd.map(Value.time) ?? .estimateUnavailable,
            after.forecast.napEnd.map(Value.time) ?? .estimateUnavailable)
        return changes
    }
}

/// Separates a changed value from its estimate window, source and availability explanation.
/// A window-only or source-only change must not become an identical-time arrow.
struct HomePlanChangePresentation {
    struct Comparison: Equatable {
        let previous: String?
        let current: String

        init(previous: String? = nil, current: String) {
            self.previous = previous == current ? nil : previous
            self.current = current
        }
    }

    let title: String
    let symbol: String
    let value: Comparison
    let window: Comparison?
    let source: Comparison?
    let explanation: String?
    let isUnavailable: Bool

    init(change: HomePlanChange, format: HomeDateFormat, includesDay: Bool) {
        let name = change.field.updateTitle
        title = includesDay ? String(localized: "\(name) · \(format.day(change.day))") : name
        symbol = change.field.updateSymbol

        func text(_ value: HomePlanChange.Value) -> String {
            switch value {
            case .time(let time): return format.end(time, after: change.day)
            case .duration(let minutes): return TimeFormat.minutes(minutes)
            case .estimate(let estimate): return format.end(estimate.time, after: change.day)
            case .coverage(.confirmedComplete): return String(localized: "Daytime recording reviewed")
            case .coverage(.incomplete): return String(localized: "Daytime recording marked incomplete")
            case .coverage(.unknown): return String(localized: "Daytime recording needs review")
            case .timeUnconfirmed: return String(localized: "Time unconfirmed")
            case .durationUnavailable(.missing): return String(localized: "No recorded sleep")
            case .durationUnavailable: return String(localized: "Total unavailable")
            case .estimateUnavailable: return String(localized: "Estimate unavailable")
            }
        }
        let previous = change.before.flatMap { before in
            before.hasComparableValue && change.after.hasComparableValue ? text(before) : nil
        }
        value = Comparison(previous: previous, current: text(change.after))

        func windowText(_ range: ClosedRange<Date>) -> String {
            "\(format.end(range.lowerBound, after: change.day))–\(format.end(range.upperBound, after: change.day))"
        }
        if case .estimate(let estimate) = change.after {
            let previousEstimate: HomePlanForecast.Estimate?
            if case .some(.estimate(let old)) = change.before { previousEstimate = old }
            else { previousEstimate = nil }

            if let range = estimate.window {
                window = Comparison(previous: previousEstimate?.window.map(windowText), current: windowText(range))
            } else if let oldRange = previousEstimate?.window {
                window = Comparison(previous: windowText(oldRange), current: String(localized: "Window unavailable"))
            } else {
                window = nil
            }
            source = Comparison(previous: previousEstimate?.source.updateExplanation,
                                current: estimate.source.updateExplanation)
        } else {
            window = nil
            source = nil
        }

        switch change.after {
        case .durationUnavailable(let reason):
            isUnavailable = true
            switch reason {
            case .missing: explanation = String(localized: "A total will appear when sleep duration is recorded.")
            case .unresolved: explanation = String(localized: "Confirm the sleep end to update this total.")
            case .unresolvedBreak: explanation = String(localized: "Confirm the awake break end to update this total.")
            case .conflict: explanation = String(localized: "Some sleep records overlap.")
            case .incomplete: explanation = String(localized: "Some sleep durations need confirmation.")
            case nil: explanation = String(localized: "Recorded sleep could not be totaled.")
            }
        case .timeUnconfirmed, .estimateUnavailable:
            isUnavailable = true
            explanation = nil
        default:
            isUnavailable = false
            explanation = nil
        }
    }
}

private extension HomePlanChange.Field {
    var updateTitle: String {
        switch self {
        case .napStart: return String(localized: "Nap start")
        case .napEnd: return String(localized: "Nap end")
        case .nightStart: return String(localized: "Night sleep start")
        case .nightEnd: return String(localized: "Night sleep end")
        case .recordedSleep: return String(localized: "Recorded sleep")
        case .morningWake: return String(localized: "Morning wake")
        case .followingWake: return String(localized: "Wake ending this sleep day")
        case .daytimeCoverage: return String(localized: "Daytime review")
        case .nextNap: return String(localized: "Next nap")
        case .bedtime: return String(localized: "Expected bedtime")
        case .expectedMorningWake: return String(localized: "Expected morning wake")
        case .estimatedNapEnd: return String(localized: "Estimated nap end")
        }
    }

    var updateSymbol: String {
        switch self {
        case .napStart, .nextNap: return "bed.double"
        case .napEnd: return "sun.max"
        case .nightStart, .nightEnd, .bedtime: return "moon"
        case .morningWake, .followingWake, .expectedMorningWake: return "sunrise"
        case .recordedSleep: return "clock"
        case .estimatedNapEnd: return "alarm"
        case .daytimeCoverage: return "checklist"
        }
    }
}

private extension SleepPlanningSource {
    var updateExplanation: String {
        switch self {
        case .ageGuidance: return String(localized: "Based on age guidance.")
        case .recordedEstimate: return String(localized: "Based on age and recorded sleep.")
        case .activityEstimate: return String(localized: "Based on age and the current sleep.")
        case .routine: return String(localized: "From your saved routine.")
        case .recorded: return String(localized: "From a recorded sleep.")
        case .currentActivity: return String(localized: "Based on the current sleep.")
        }
    }
}

extension SleepPlanningSource {
    var homeLabel: String {
        switch self {
        case .ageGuidance: return String(localized: "Age-based guidance")
        case .recordedEstimate: return String(localized: "Age-based · Recorded sleep")
        case .activityEstimate: return String(localized: "Age-based · Ongoing sleep")
        case .routine: return String(localized: "Routine reference")
        case .recorded: return String(localized: "Recorded")
        case .currentActivity: return String(localized: "Current sleep")
        }
    }
}
