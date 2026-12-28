import Foundation

/// Subjective context only. No choice creates a sleep, a break, or a coverage confirmation.
struct DailySleepCheckIn: Codable, Equatable {
    enum Question: String, CaseIterable, Codable {
        case settling, feeding, closeness, practice, routine, waking, outcome
        // Keep the previous form readable and editable without reinterpreting its answers.
        case cues, mood, ending

        static let daily: [Question] = [.settling, .feeding, .closeness, .practice, .routine, .waking, .outcome]

        var label: String {
            switch self {
            case .settling: return "Falling asleep"
            case .feeding: return "Feeding frequency"
            case .closeness: return "Closeness"
            case .practice: return "New skills"
            case .outcome: return "Last nap"
            case .cues: return "Sleepy cues"
            case .routine: return "Daily routine"
            case .waking: return "Waking during naps"
            case .mood: return "After waking"
            case .ending: return "End of the nap"
            }
        }

        var prompt: String {
            switch self {
            case .settling: return "How easily did your baby fall asleep today?"
            case .feeding: return "How often did your baby feed today?"
            case .closeness: return "Did your baby seek more comfort than usual?"
            case .practice: return "Did your baby practice a new skill today?"
            case .outcome: return "How did the last nap end?"
            case .cues: return "When did you notice sleepy cues today?"
            case .routine: return "How close was today to your usual routine?"
            case .waking: return "Did your baby wake around 45 minutes into a nap?"
            case .mood: return "How did your baby seem after the last nap?"
            case .ending: return "What ended the last nap?"
            }
        }

        var hint: String {
            switch self {
            case .settling: return "Think about the most recent time you tried."
            case .feeding: return "Compare with a typical day by this time. Include milk and meals."
            case .closeness: return "Think about wanting to be held or needing you nearby."
            case .practice: return "Think of rolling, standing, new sounds or gestures."
            case .outcome: return "If something woke your baby, choose that option first."
            case .cues: return "Think of yawning, rubbing eyes or looking away."
            case .routine: return "Think about outings, travel or a new sleep setting."
            case .waking: return "A rough estimate is enough. Skip if you’re unsure."
            case .mood: return "Think about the first few minutes after waking."
            case .ending: return "Choose what you noticed, even if the nap was short."
            }
        }

        var options: [Answer] {
            switch self {
            case .settling: return [.easy, .usualEffort, .difficult, .didNotSettle]
            case .feeding: return [.moreFeeds, .sameFeeds, .fewerFeeds]
            case .closeness: return [.extraAtSleep, .extraAllDay, .usualComfort, .lessComfort]
            case .practice: return [.movement, .communication, .bothSkills, .noNewSkill]
            case .outcome: return [.wokeContent, .wokeTired, .wokeUpset, .cutShort]
            case .cues: return [.early, .onTime, .late, .unclear]
            case .routine: return [.normalDay, .smallChange, .differentDay]
            case .waking: return [.noWake, .resettled, .napEnded, .varied]
            case .mood: return [.rested, .sleepy, .upset]
            case .ending: return [.spontaneous, .interrupted, .woken]
            }
        }
    }

    enum Answer: String, Codable {
        case moreFeeds, sameFeeds, fewerFeeds
        case extraAtSleep, extraAllDay, usualComfort, lessComfort
        case movement, communication, bothSkills, noNewSkill
        case wokeContent, wokeTired, wokeUpset, cutShort
        case easy, usualEffort, difficult, didNotSettle
        case early, onTime, late, unclear
        case normalDay, smallChange, differentDay
        case noWake, resettled, napEnded, varied
        case rested, sleepy, upset
        case spontaneous, interrupted, woken

        var title: String {
            switch self {
            case .moreFeeds: return "More often than usual"
            case .sameFeeds: return "About as often as usual"
            case .fewerFeeds: return "Less often than usual"
            case .extraAtSleep: return "More, mainly at sleep time"
            case .extraAllDay: return "More throughout the day"
            case .usualComfort: return "About the same as usual"
            case .lessComfort: return "Less than usual"
            case .movement: return "A new movement"
            case .communication: return "A new sound, word or gesture"
            case .bothSkills: return "Both"
            case .noNewSkill: return "I didn’t notice a new skill"
            case .wokeContent: return "Woke up content"
            case .wokeTired: return "Woke up still sleepy"
            case .wokeUpset: return "Woke up upset"
            case .cutShort: return "Someone or something woke my baby"
            case .easy: return "Easily"
            case .usualEffort: return "About the same as usual"
            case .difficult: return "It took more effort"
            case .didNotSettle: return "Didn’t fall asleep"
            case .early: return "Earlier than usual"
            case .onTime: return "At the usual time"
            case .late: return "Later than usual"
            case .unclear: return "No clear cues"
            case .normalDay: return "Just like usual"
            case .smallChange: return "A little different"
            case .differentDay: return "Very different"
            case .noWake: return "I didn’t notice a wake"
            case .resettled: return "Yes, then back to sleep"
            case .napEnded: return "Yes, and the nap ended"
            case .varied: return "It varied between naps"
            case .rested: return "Alert and content"
            case .sleepy: return "Still sleepy"
            case .upset: return "Upset or unsettled"
            case .spontaneous: return "Woke up naturally"
            case .interrupted: return "Noise or another interruption"
            case .woken: return "Someone woke my baby"
            }
        }
    }

    private(set) var answers: [Question: Answer] = [:]

    mutating func set(_ answer: Answer?, for question: Question) {
        guard answer.map(question.options.contains) ?? true else { return }
        answers[question] = answer
    }

    var questions: [Question] {
        if answers[.cues] != nil || answers[.mood] != nil || answers[.ending] != nil {
            return [.settling, .cues, .routine, .waking, .mood, .ending]
        }
        return Question.daily
    }

    var recap: String? {
        guard !answers.isEmpty else { return nil }
        return Question.allCases.compactMap { item in
            answers[item].map { item.label + ": " + $0.title }
        }.joined(separator: " · ")
    }

    // Describe co-occurrence only. Neither feed frequency nor an age in weeks
    // establishes the cause of harder settling.
    private var extraComfort: Bool {
        answers[.closeness] == .extraAtSleep || answers[.closeness] == .extraAllDay
    }

    private var newSkill: Bool {
        guard let practice = answers[.practice] else { return false }
        return practice != .noNewSkill
    }

    private var harderSettling: Bool {
        answers[.settling] == .difficult || answers[.settling] == .didNotSettle
    }

    private var developmentNote: String? {
        if newSkill && extraComfort && harderSettling {
            return "Your baby practiced new skills, wanted more comfort and had trouble settling. See if these changes continue tomorrow."
        }
        if newSkill && extraComfort {
            return "You noticed new skills and more need for closeness today. Watch how settling goes over the next few days."
        }
        if extraComfort {
            return "Your baby wanted more closeness today. Leave room for extra comfort at wind-down."
        }
        if newSkill {
            return "You noticed a new skill today. See whether settling changes on days with more practice."
        }
        return nil
    }

    private var feedingNote: String? {
        switch answers[.feeding] {
        case .moreFeeds: return "Feeds were more frequent today. Notice whether they also cluster around sleep."
        case .fewerFeeds: return "Feeds were less frequent today. Check feeding cues separately from sleepy cues."
        default: return nil
        }
    }

    func guidance(comparedWith yesterday: DailySleepCheckIn?) -> String? {
        guard let yesterday, newSkill, extraComfort, harderSettling,
              yesterday.newSkill, yesterday.extraComfort, yesterday.harderSettling else { return guidance }
        return notes(development: "Yesterday and today, your baby practiced new skills, wanted more comfort and had trouble settling. Keep the bedtime routine familiar as you watch for changes.")
    }

    /// Interpret timing and nap quality separately. An interruption takes precedence
    /// over any inference about the duration the baby would have slept.
    var guidance: String? { notes(development: developmentNote) }

    private func notes(development: String?) -> String? {
        guard !answers.isEmpty else { return nil }
        let notes = noteParts(development: development)
        return notes.isEmpty ? "Use the next estimate alongside your baby’s cues. Your check-in doesn’t change the recorded times." :
            notes.joined(separator: " ")
    }

    var planningNotes: [String] { noteParts(development: developmentNote) }

    private func noteParts(development: String?) -> [String] {
        let timing: String?
        switch (answers[.routine], answers[.cues], answers[.settling]) {
        case (.differentDay, _, _):
            timing = "Today’s routine was unusual. The usual sleep window may be a less useful guide today."
        case (_, .early, _):
            timing = "You noticed earlier sleepy cues. Watch for them before the next estimated window."
        case (_, .late, _):
            timing = "Sleepy cues came later today. Check for them again as the estimated window approaches."
        case (_, _, .difficult) where !extraComfort, (_, _, .didNotSettle) where !extraComfort:
            timing = "Settling was harder today. Allow a little more time for winding down before the next sleep."
        case (_, .unclear, _):
            timing = "Sleepy cues were hard to spot today. Use the estimate as a reminder to check in."
        case (.smallChange, _, _):
            timing = "Today’s routine changed a little. Compare the next estimate with your baby’s cues."
        default: timing = nil
        }
        let nap: String?
        let mood: Answer?
        switch answers[.outcome] {
        case .wokeContent: mood = .rested
        case .wokeTired: mood = .sleepy
        case .wokeUpset: mood = .upset
        default: mood = answers[.mood]
        }
        switch (answers[.outcome] ?? answers[.ending], answers[.waking], mood) {
        case (.cutShort, _, _), (.interrupted, _, _), (.woken, _, _):
            nap = "The last nap was interrupted. Its length may not reflect how long your baby would have slept."
        case (_, .napEnded, .sleepy):
            nap = "You noticed a nap ending around 45 minutes and sleepiness after waking. Look for returning sleepy cues."
        case (_, .resettled, _):
            nap = "You noticed a wake followed by more sleep. Log an awake break only if you know its timing."
        case (_, _, .sleepy), (_, _, .upset):
            nap = "Your baby didn’t seem fully settled after the last nap. Check how they’re doing before the next sleep."
        case (_, .napEnded, _), (_, .varied, _):
            nap = "Compare how your baby woke across naps before treating a wake around 45 minutes as a pattern."
        case (_, _, .rested):
            nap = "Your baby seemed content after the last nap. Consider that alongside its length."
        default: nap = nil
        }
        return [development, feedingNote, timing, nap].compactMap { $0 }
    }
}

struct CheckInFlow {
    typealias Question = DailySleepCheckIn.Question
    let questions: [Question]
    let original: DailySleepCheckIn
    private(set) var draft: DailySleepCheckIn
    private(set) var index: Int
    private(set) var isEditing = false

    init(_ saved: DailySleepCheckIn = .init()) {
        questions = saved.questions
        original = saved
        draft = saved
        index = saved.answers.isEmpty ? 0 : questions.count
    }

    var question: Question? {
        questions.indices.contains(index) ? questions[index] : nil
    }

    mutating func answer(_ choice: DailySleepCheckIn.Answer?) {
        guard let question, choice.map(question.options.contains) ?? true else { return }
        draft.set(choice, for: question)
        index = isEditing ? questions.count : index + 1
        isEditing = false
    }

    mutating func back() {
        index = isEditing ? questions.count : max(0, index - 1)
        isEditing = false
    }

    mutating func edit(_ item: Question) {
        guard question == nil, let position = questions.firstIndex(of: item) else { return }
        index = position
        isEditing = true
    }

    mutating func skipNaps() {
        guard question == .waking, !isEditing else { return }
        for item in [Question.waking, .outcome, .mood, .ending] { draft.set(nil, for: item) }
        index = questions.count
    }

    var canSkipNaps: Bool { question == .waking && !isEditing }
}

extension Notification.Name {
    static let dailyCheckInDidChange = Notification.Name("dailyCheckInDidChange")
}

/// One encrypted entry per local calendar date. A draft never survives a vault reset.
struct CheckInSession: Identifiable {
    let id = UUID()
    let day: Date
    let generation: UUID
    let saved: DailySleepCheckIn
    private let key: String
    private let original: Data?

    init(day: Date, calendar: Calendar, store: SecureDataStore) throws {
        generation = store.generation
        guard store.isAvailable else { throw SecureStorageFailure.unavailable }
        self.day = calendar.startOfDay(for: day)
        key = Self.storageKey(day: day, calendar: calendar)
        let entry = try Self.read(key: key, store: store)
        original = entry.data
        saved = entry.saved
    }

    static func storageKey(day: Date, calendar: Calendar) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: day)
        return "dailySleepCheckIn_v1_\(parts.year ?? 0)_\(parts.month ?? 0)_\(parts.day ?? 0)"
    }

    static func planningInput(day: Date, calendar: Calendar, store: any PrivateDataStore) -> DailySleepCheckIn? {
        guard store.isAvailable else { return nil }
        return try? read(key: storageKey(day: day, calendar: calendar), store: store).saved
    }

    private static func read(key: String, store: any PrivateDataStore) throws -> (data: Data?, saved: DailySleepCheckIn) {
        if let value = store.object(forKey: key) {
            guard let data = value as? Data,
                  let decoded = try? JSONDecoder().decode(DailySleepCheckIn.self, from: data),
                  decoded.answers.allSatisfy({ $0.key.options.contains($0.value) }) else {
                throw SecureStorageFailure.corruptData
            }
            return (data, decoded)
        }
        return (nil, .init())
    }

    @MainActor
    func save(_ draft: DailySleepCheckIn, now: Date, calendar: Calendar, store: SecureDataStore) throws {
        guard day == calendar.startOfDay(for: now),
              generation == store.generation, store.isAvailable,
              try CheckInSession(day: now, calendar: calendar, store: store).original == original
        else { throw SecureStorageFailure.staleOperation }
        guard saved != draft else { return }
        if draft.answers.isEmpty {
            let updates = try PlanHistory.clearingAnswers(day: day, calendar: calendar, store: store)
            try store.write(updates, removing: [key], ifGeneration: generation)
        } else {
            try store.write([key: JSONEncoder().encode(draft)], ifGeneration: generation)
        }
        NotificationCenter.default.post(name: .dailyCheckInDidChange, object: store)
    }
}
