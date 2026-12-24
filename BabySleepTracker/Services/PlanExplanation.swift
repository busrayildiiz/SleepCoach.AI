import Foundation

/// Local evidence for a single plan decision.
struct PlanExplanation: Equatable, Codable {
    enum Rule: Equatable, Codable {
        case sleeping, cutoffReached, lateEstimate, napLimit(Int), nextNap
    }

    struct Record: Equatable, Codable {
        let id: UUID
        let kind: SleepKind
        let start: Date
        let end: Date?
    }

    struct Timing: Equatable, Codable {
        let wake: Date?
        let records: [Record]
        let anchor: Date?
        let anchorIsNap: Bool
        let projectedNap: Date?
        let napWindowStart: Date?
        let napWindowEnd: Date?
        let projectedBedtime: Date?
        let nap: Date?
        let bedtime: Date?
        let bedtimeEnd: Date?
        let routine: Date?
        let cutoff: Date
        let rule: Rule
        let age: Int
    }

    struct AnswerEffect: Equatable, Codable {
        let question: DailySleepCheckIn.Question
        let answer: DailySleepCheckIn.Answer
        let effects: [String]
    }

    let day: Date
    let calendar: Calendar
    fileprivate var generation: UUID?
    fileprivate let birthDate: Date
    let timing: Timing
    let previous: Timing?
    fileprivate(set) var answers: [AnswerEffect]
    fileprivate(set) var changedQuestions: [DailySleepCheckIn.Question]

    struct AnswerGroup: Identifiable {
        let id: DailySleepCheckIn.Question
        var items: [AnswerEffect]
        let effects: [String]
    }

    var answerGroups: [AnswerGroup] {
        var groups: [AnswerGroup] = []
        for item in answers {
            if let index = groups.firstIndex(where: { $0.effects == item.effects }) {
                groups[index].items.append(item)
            } else {
                groups.append(.init(id: item.question, items: [item], effects: item.effects))
            }
        }
        return groups
    }

    var hasChanges: Bool { previous != nil || !changedQuestions.isEmpty }

    init(snapshot: OrchestratedSnapshot, records: [SleepRecord], rule: Rule, cutoff: Date,
         checkIn: DailySleepCheckIn?, generation: UUID?, birthDate: Date, last: Self?) {
        let now = snapshot.generatedAt
        let calendar = snapshot.evaluationCalendar
        let day = calendar.startOfDay(for: now)
        self.day = day
        self.calendar = calendar
        self.generation = generation
        self.birthDate = birthDate
        let anchor = snapshot.sleepAssessment?.anchor
        let isNap: Bool
        if case .napEnd = anchor { isNap = true } else { isNap = false }
        let relevant = records.filter {
            calendar.isDate($0.date, inSameDayAs: day) ||
                ($0.completedEnd(at: now).map { calendar.isDate($0, inSameDayAs: day) } ?? false)
        }.sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date < $1.date }
        let candidate = snapshot.daytime.source == .recordedEstimate ? snapshot.daytime.nextNapTime : nil
        let night = snapshot.night
        let predictedNight = night.source == .recordedEstimate ? night.recommendation.value.flatMap {
            (night.optimalBedtimeEnd ?? $0) >= now ? $0 : nil
        } : nil
        let current = Timing(wake: snapshot.evaluationWake, records: relevant.map {
            Record(id: $0.id, kind: $0.kind, start: $0.date, end: $0.completedEnd(at: now))
        }, anchor: anchor?.date, anchorIsNap: isNap, projectedNap: candidate,
        napWindowStart: candidate == nil ? nil : snapshot.daytime.windowStart,
        napWindowEnd: candidate == nil ? nil : snapshot.daytime.windowEnd,
        projectedBedtime: night.source == .recordedEstimate ? night.recommendation.value : nil,
        nap: rule == .nextNap ? candidate.flatMap { $0 >= now ? $0 : nil } : nil,
        bedtime: predictedNight, bedtimeEnd: predictedNight == nil ? nil : night.optimalBedtimeEnd,
        routine: night.source == .routine ? night.recommendation.value : nil,
        cutoff: cutoff, rule: rule, age: snapshot.ageMonths)
        timing = current
        let effects = anchor == nil ? [] : checkIn?.planEffects(hasNap: relevant.contains {
            $0.kind == .dayNap && calendar.isDate($0.date, inSameDayAs: day)
        }) ?? []
        answers = effects
        if let last, last.day == day, last.calendar.identifier == calendar.identifier, last.calendar.timeZone == calendar.timeZone, last.generation == generation,
           last.birthDate == birthDate {
            let edits = DailySleepCheckIn.Question.allCases.filter { question in
                last.answers.first { $0.question == question }?.answer != effects.first { $0.question == question }?.answer
            }
            if last.timing != current {
                previous = last.timing
                changedQuestions = edits
            } else if !edits.isEmpty {
                // A new journal note must not appear to have moved an earlier estimate.
                previous = nil
                changedQuestions = edits
            } else {
                previous = last.previous
                changedQuestions = last.changedQuestions
            }
        } else {
            previous = nil
            changedQuestions = []
        }
    }

    func time(_ value: Date) -> String {
        String(format: "%02d:%02d", calendar.component(.hour, from: value), calendar.component(.minute, from: value))
    }

    var recordLines: [String] {
        var lines: [String] = []
        if previous?.wake != timing.wake, let old = previous?.wake {
            lines.append("Morning wake · "+time(old)+" → "+(timing.wake.map(time) ?? "removed"))
        } else if let wake = timing.wake {
            lines.append("Morning wake · "+time(wake))
        }
        func label(_ record: Record) -> String {
            let name = record.kind == .nightSleep ? "Night sleep" : record.kind == .dayNap ? "Nap" : "Awake break"
            let prefix = record.start < day ? "yesterday " : ""
            return name+" · "+prefix+time(record.start)+"–"+(record.end.map(time) ?? "end unconfirmed")
        }
        for record in timing.records {
            let old = previous?.records.first { $0.id == record.id }
            if let old, old != record {
                lines.append(label(old)+" → "+label(record))
            } else if record.end == timing.anchor || old == nil || record.end == nil || record.end == timing.wake {
                lines.append(label(record))
            }
        }
        for old in previous?.records ?? [] where !timing.records.contains(where: { $0.id == old.id }) {
            lines.append("No longer in today’s plan · "+label(old))
        }
        return lines
    }

    var ruleLines: [String] {
        var lines: [String] = []
        if let previous, previous.nap != timing.nap, let old = previous.nap {
            lines.append("Next nap · "+time(old)+" → "+(timing.nap.map(time) ?? "no estimate shown"))
        }
        if let previous, previous.bedtime != timing.bedtime, let old = previous.bedtime {
            lines.append("Bedtime · "+time(old)+" → "+(timing.bedtime.map(time) ?? "no estimate shown"))
        }
        if let start = timing.anchor, let projected = timing.projectedNap,
           projected > start, timing.rule == .nextNap || timing.rule == .lateEstimate {
            let minutes = Int(projected.timeIntervalSince(start) / 60)
            let source = timing.anchorIsNap ? "last nap end" : "last recorded wake"
            lines.append("At \(timing.age) months, I added \(TimeFormat.minutes(minutes)) to the \(source). \(time(start)) + \(TimeFormat.minutes(minutes)) = \(time(projected)).")
        }
        switch timing.rule {
        case .sleeping:
            lines.append("Sleep is in progress. I’ll use the recorded end when you save it.")
        case .lateEstimate:
            let action = previous?.nap == nil ? "I left this nap out of the plan" : "I removed the nap suggestion"
            lines.append("\(action) because the estimate reached or passed the \(time(timing.cutoff)) cutoff. I’m now looking ahead to bedtime.")
        case .cutoffReached:
            lines.append("The \(time(timing.cutoff)) nap cutoff has passed, so I’m now focusing on bedtime.")
        case .napLimit(let count):
            lines.append("The recorded nap count (\(count)) meets the age-based limit. I’m showing bedtime next.")
        case .nextNap:
            if timing.nap == nil {
                lines.append("I don’t have an upcoming nap estimate from recorded sleep right now.")
            } else {
                lines.append("I included this estimate because it falls before the \(time(timing.cutoff)) nap cutoff.")
            }
        }
        if let start = timing.bedtime, let end = timing.bedtimeEnd, timing.anchorIsNap, let anchor = timing.anchor {
            lines.append("The last nap ended at \(time(anchor)). I used the age-based evening window to estimate bedtime at \(time(start))–\(time(end)).")
        } else if let routine = timing.routine {
            lines.append("\(time(routine)) is the bedtime I found in your saved routine.")
        } else if timing.rule != .sleeping && timing.bedtime == nil {
            lines.append("I don’t have an upcoming bedtime estimate from recorded sleep.")
        }
        return lines
    }
}

extension DailySleepCheckIn {
    /// Re-evaluate the actual rules without each answer. A combined note can
    /// depend on several answers. A suppressed answer has no current effect.
    func planEffects(hasNap: Bool) -> [PlanExplanation.AnswerEffect] {
        let context = LocalPlanContext(review: nil, checkIn: self, hasRecordedNap: hasNap)
        let notes = planningNotes
        return questions.compactMap { question in
            guard let answer = answers[question] else { return nil }
            var reduced = self
            reduced.set(nil, for: question)
            let effects: [String]
            if context.needsNapRecord {
                let mentionsNap = [.outcome, .mood, .ending, .waking].contains(question) && answer != .noWake
                effects = mentionsNap ? [context.checkInNote].compactMap { $0 } : []
            } else {
                let remaining = reduced.planningNotes
                effects = notes.filter { !remaining.contains($0) }
            }
            return .init(question: question, answer: answer, effects: effects)
        }
    }
}

/// Only these non-identifying sentence choices are sent. Times, answer text
/// and record identifiers stay local. Free-form advice cannot reach the UI.
struct PlanNarrative: Hashable {
    let observation: [String]
    let result: [String]

    private let localValues: [String: String]
    private let localNote: String

    init(_ plan: PlanExplanation) {
        let current = plan.timing
        var values = ["{cutoff}": plan.time(current.cutoff)]
        values["{wake}"] = current.wake.map(plan.time)
        values["{old}"] = plan.previous?.wake.map(plan.time)
        values["{end}"] = current.anchor.map(plan.time)
        values["{nap}"] = current.projectedNap.map(plan.time)
        values["{bed}"] = current.bedtime.map(plan.time)
        localValues = values
        let contributors = plan.answers.filter { !$0.effects.isEmpty }.map { $0.question.label }
        if !contributors.isEmpty {
            localNote = " Your answers about " + contributors.joined(separator: ", ") +
                " shaped the coaching note. The sleep times stayed independent of those answers."
        } else if !plan.changedQuestions.isEmpty {
            localNote = " The check-in update left the timing calculation unchanged."
        } else {
            localNote = ""
        }
        if current.rule == .sleeping {
            observation = ["Sleep is still in progress.", "This sleep hasn’t ended yet."]
        } else if current.anchorIsNap {
            observation = ["The last nap ended at {end}, so I counted awake time from there.", "I now count awake time from {end}, when the last nap ended."]
        } else if let old = plan.previous?.wake, let wake = current.wake, old != wake, current.anchor == wake {
            let direction = wake > old ? "later" : "earlier"
            observation = ["The day started \(direction) than first logged, at {wake} instead of {old}.",
                           "The wake moved from {old} to {wake}, so I counted awake time again."]
        } else if current.anchor != nil {
            observation = ["I used the last recorded wake.", "Awake time starts at the most recent recorded wake."]
        } else {
            observation = ["The starting time is uncertain.", "The records don’t give a clear start to awake time."]
        }
        switch current.rule {
        case .lateEstimate:
            let action = plan.previous?.nap == nil ? "I left out" : "I removed"
            result = current.projectedNap == nil
                ? ["My nap estimate reaches the {cutoff} cutoff.", "I leave out naps starting at or after {cutoff}."]
                : ["\(action) the {nap} estimate because the nap window ends at {cutoff}.",
                   "\(action) the {nap} estimate because I only show naps before {cutoff}."]
        case .cutoffReached:
            result = ["The usual nap window has passed. I’m now looking ahead to bedtime.",
                      "I focus on bedtime once the nap cutoff passes."]
        case .napLimit:
            result = current.bedtime == nil
                ? ["I’m showing bedtime next because the recorded naps meet the age-based count.",
                   "I’ve counted the expected naps for this age and I’m now looking ahead to bedtime."]
                : ["I’ve counted the expected naps for this age and I estimate bedtime from {bed}.",
                   "Based on the nap count, I estimate bedtime starts at {bed}."]
        case .sleeping:
            result = ["I’ll use the recorded end for my next estimate.", "I’ll update the plan when you log the end."]
        case .nextNap:
            result = current.nap == nil
                ? ["I don’t have an upcoming nap estimate from recorded sleep yet.", "I need more information for a new nap estimate."]
                : ["I used the usual awake time for this age.", "I use an age-based window to estimate the next nap."]
        }
    }

    var prompt: String {
        """
        Compose a brief, reassuring explanation of a fixed plan for a parent.
        Choose the clearest pairing, avoiding repetition. Copy one sentence from each group verbatim, keeping placeholders unchanged.
        Observation: \(observation.joined(separator: " | "))
        Result: \(result.joined(separator: " | "))
        Return JSON only {"observation":"...","result":"..."}. Do not add advice.
        """
    }

    func render(_ text: String) -> String? {
        guard let fields = try? JSONDecoder().decode([String: String].self, from: Data(text.utf8)),
              fields.count == 2, let first = fields["observation"], observation.contains(first),
              let second = fields["result"], result.contains(second) else { return nil }
        return localValues.reduce(first + " " + second) { text, entry in
            text.replacingOccurrences(of: entry.key, with: entry.value)
        } + localNote
    }
}

/// Only generation-checked stores may persist plan evidence.
protocol PlanHistoryStore: PrivateDataStore {
    func saveHistory(_ data: Data, key: String, generation: UUID?) throws
}

extension SecureDataStore: PlanHistoryStore {
    func saveHistory(_ data: Data, key: String, generation: UUID?) throws {
        try write([key: data], ifGeneration: generation)
    }
}

struct PlanHistory: Codable {
    struct Entry: Codable, Identifiable {
        let id: UUID
        let date: Date
        var plan: PlanExplanation
        let records: [String]
        let rules: [String]
        enum Kind: String, Codable {
            case initial, checkIn, wake, records, other
        }
        let kind: Kind
        var title: String {
            switch kind {
            case .initial: return "Initial plan"
            case .checkIn: return "Check-in updated"
            case .wake: return "Morning wake updated"
            case .records: return "Sleep records updated"
            case .other: return "Plan updated"
            }
        }
    }

    private(set) var entries: [Entry] = []

    static func birthDate(in store: any PrivateDataStore) -> Date? {
        let value = store.object(forKey: "babyBirthDate")
        if let timestamp = value as? Double { return Date(timeIntervalSince1970: timestamp) }
        return value as? Date
    }

    static func key(day: Date, calendar: Calendar, birthDate: Date) -> String {
        let date = CheckInSession.storageKey(day: day, calendar: calendar)
        return "planHistory_v1_\(birthDate.timeIntervalSinceReferenceDate.bitPattern)_\(date)"
    }

    static func load(day: Date, calendar: Calendar, birthDate: Date, store: any PrivateDataStore) throws -> Self {
        guard store.isAvailable else { throw SecureStorageFailure.unavailable }
        let key = key(day: day, calendar: calendar, birthDate: birthDate)
        guard let raw = store.object(forKey: key) else { return Self() }
        guard let data = raw as? Data,
              let history = try? JSONDecoder().decode(Self.self, from: data),
              history.entries.allSatisfy({
                  $0.plan.birthDate == birthDate &&
                  Self.key(day: $0.date, calendar: $0.plan.calendar, birthDate: birthDate) == key
              }) else { throw SecureStorageFailure.corruptData }
        return history
    }

    /// Vault generations are process-local. Restore only after reading the current vault.
    func latest(generation: UUID?) -> PlanExplanation? {
        var plan = entries.last?.plan
        plan?.generation = generation
        return plan
    }

    mutating func record(_ plan: PlanExplanation, at date: Date, store: any PlanHistoryStore) throws {
        let last = entries.last?.plan
        if last?.timing == plan.timing, last?.answers == plan.answers,
           last?.day == plan.day, last?.calendar.timeZone == plan.calendar.timeZone,
           last?.calendar.identifier == plan.calendar.identifier { return }
        let kind: Entry.Kind
        if !plan.hasChanges { kind = .initial }
        else if last?.timing == plan.timing { kind = .checkIn }
        else if last?.timing.wake != plan.timing.wake { kind = .wake }
        else if last?.timing.records != plan.timing.records { kind = .records }
        else { kind = .other }
        var copy = plan
        copy.generation = nil
        entries.append(Entry(id: UUID(), date: date, plan: copy, records: plan.recordLines,
                             rules: plan.ruleLines, kind: kind))
        try store.saveHistory(JSONEncoder().encode(self),
            key: Self.key(day: date, calendar: plan.calendar, birthDate: plan.birthDate),
            generation: plan.generation)
    }

    /// Remove check-in evidence in the same transaction as clearing the journal.
    static func clearingAnswers(day: Date, calendar: Calendar, store: any PrivateDataStore) throws -> [String: Any] {
        guard let birth = birthDate(in: store) else { return [:] }
        var history = try load(day: day, calendar: calendar, birthDate: birth, store: store)
        guard !history.entries.isEmpty else { return [:] }
        for index in history.entries.indices {
            history.entries[index].plan.answers = []
            history.entries[index].plan.changedQuestions = []
        }
        history.entries.removeAll { $0.kind == .checkIn }
        return [key(day: day, calendar: calendar, birthDate: birth): try JSONEncoder().encode(history)]
    }
}
