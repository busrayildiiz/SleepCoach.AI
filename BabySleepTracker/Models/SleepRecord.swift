//
//  SleepRecord.swift
//  SleepTracker
//

import Foundation

/// Optional observation. A missing value is distinct from falling asleep immediately.
enum SettlingTime: Codable, Equatable {
    case live(started: Date)
    case manual(minutes: Int)

    func start(before onset: Date) -> Date? {
        switch self {
        case .live(let started): return started <= onset ? started : nil
        case .manual(let minutes):
            guard minutes >= 0, minutes <= Int(Int32.max) else { return nil }
            return onset.addingTimeInterval(-Double(minutes) * 60)
        }
    }

    func minutes(before onset: Date) -> Int? {
        guard let start = start(before: onset) else { return nil }
        return Int(exactly: (onset.timeIntervalSince(start) / 60).rounded(.down))
    }
}

struct SleepRecord: Identifiable, Codable {
    let id: UUID
    let date: Date
    let duration: Int
    let kind: SleepKind
    let parentNapID: UUID?
    let isOngoing: Bool
    let createdAt: Date
    /// Exact user-entered end; legacy records retain their duration-based end.
    let endDate: Date?
    let settling: SettlingTime?
    var settlingBaseline: SettlingTime? = nil
    /// Transient capability from the audited recording submission; never decoded from disk.
    var observationCapture: SleepObservationCapture? = nil
    var recordingBaseline: String? = nil
    var recordingDraft = false
    var parentBaseline: String? = nil
    var parentRevision: UUID? = nil
    var persistedRevision: UUID? = nil
    var recordingRevision: UUID? = nil
    var creationIntent: ObservationCreationIntent? = nil
    /// End Sleep route capability, transient and excluded from serialization.
    var nightCompletionIntent: ObservationCreationIntent? = nil
    var recordingCalendar: Calendar? = nil

    init(
        id: UUID = UUID(),
        date: Date,
        duration: Int,
        kind: SleepKind = .dayNap,
        parentNapID: UUID? = nil,
        isOngoing: Bool = false,
        createdAt: Date = Date(),
        endDate: Date? = nil, settling: SettlingTime? = nil
    ) {
        self.id = id
        self.date = date
        self.duration = duration
        self.kind = kind
        self.parentNapID = parentNapID
        self.isOngoing = isOngoing
        self.createdAt = createdAt
        self.endDate = endDate
        self.settling = kind == .break ? nil : settling
    }

    // Eski kayıtlarda isOngoing/createdAt alanı yok — geriye dönük uyumluluk için
    enum CodingKeys: String, CodingKey {
        case id, date, duration, kind, parentNapID, isOngoing, createdAt, endDate, settling
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id          = try c.decode(UUID.self, forKey: .id)
        date        = try c.decode(Date.self, forKey: .date)
        duration    = try c.decode(Int.self, forKey: .duration)
        kind        = try c.decode(SleepKind.self, forKey: .kind)
        parentNapID = try c.decodeIfPresent(UUID.self, forKey: .parentNapID)
        isOngoing   = try c.decodeIfPresent(Bool.self, forKey: .isOngoing) ?? false
        createdAt   = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? date
        endDate     = try c.decodeIfPresent(Date.self, forKey: .endDate)
        settling = kind == .break ? nil : try c.decodeIfPresent(SettlingTime.self, forKey: .settling)
    }

    /// Devam eden uyku için canlı süre, bitmiş uyku için kayıtlı süre
    var effectiveDuration: Int {
        isOngoing ? max(0, Int(Date().timeIntervalSince(date) / 60)) : max(0, Int((observedEnd ?? date).timeIntervalSince(date) / 60))
    }

    /// Nil means there is no observed end, not that the session ended at a typical time.
    var observedEnd: Date? {
        guard !isOngoing else { return nil }
        if let endDate { return endDate > date ? endDate : nil }
        guard duration > 0 else { return nil }
        return date.addingTimeInterval(Double(duration) * 60)
    }

    func completedEnd(at now: Date) -> Date? {
        guard let end = observedEnd, date.timeIntervalSinceReferenceDate.isFinite,
              end.timeIntervalSinceReferenceDate.isFinite, end <= now else { return nil }
        return end
    }

    func needsEndReview(at now: Date) -> Bool {
        date.timeIntervalSinceReferenceDate.isFinite && date <= now && completedEnd(at: now) == nil
    }

    func totalMinutes(breaks: [SleepRecord], at referenceDate: Date) -> Int {
        SleepAccounting.netMinutes(records: [self] + breaks.filter { $0.kind == .break }, now: referenceDate)
    }

    // UI compatibility. Domain calculators must pass their reference date explicitly.
    func totalMinutes(breaks: [SleepRecord]) -> Int {
        totalMinutes(breaks: breaks, at: observedEnd ?? Date())
    }

    var formattedDuration: String {
        let m = effectiveDuration
        let hours = m / 60
        let minutes = m % 60
        return "\(hours) h \(minutes)m"
    }

    var displayDate: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}
