import SwiftUI

/// Presentation geometry only. The accounting engine remains the source of net intervals.
struct RecordingIntervalPresentation {
    enum Kind: Equatable { case sleep, awake, proposedAwake }
    struct Segment: Identifiable {
        let id: Int
        let startFraction: Double
        let endFraction: Double
        let kind: Kind
    }

    let segments: [Segment]
    let netMinutes: Int

    init?(parent: SleepRecord, existing: [SleepRecord], proposed: SleepRecord?,
          editingID: UUID? = nil, records: [SleepRecord]? = nil, now: Date, calendar: Calendar = .current) {
        guard parent.kind != .break, let end = parent.completedEnd(at: now) else { return nil }
        let window = DateInterval(start: parent.date, end: end)
        let candidate = proposed.flatMap { record -> SleepRecord? in
            guard record.kind == .break, record.parentNapID == parent.id,
                  record.completedEnd(at: now) != nil else { return nil }
            return record
        }
        let stored = records ?? ([parent] + existing)
        let measured = candidate.map { proposed in
            stored.filter { $0.id != editingID && $0.id != proposed.id } + [proposed]
        } ?? stored
        let accounting = SleepAccounting(records: measured, now: now, calendar: calendar)
        guard let minutes = accounting.completedMinutes(sleepIDs: [parent.id]) else { return nil }
        let sleeps = accounting.completedIntervals(sleepIDs: [parent.id])
        netMinutes = minutes

        var selected: DateInterval?
        if let candidate, let candidateEnd = candidate.observedEnd {
            let low = max(candidate.date, window.start)
            let high = min(candidateEnd, window.end)
            if high > low { selected = DateInterval(start: low, end: high) }
        }
        var boundaries = Set([window.start, window.end])
        for interval in sleeps {
            boundaries.insert(interval.start)
            boundaries.insert(interval.end)
        }
        if let selected {
            boundaries.insert(selected.start)
            boundaries.insert(selected.end)
        }
        let ordered = boundaries.sorted()
        segments = zip(ordered, ordered.dropFirst()).enumerated().map { index, pair in
            let midpoint = pair.0.addingTimeInterval(pair.1.timeIntervalSince(pair.0) / 2)
            let kind: Kind
            if selected?.contains(midpoint) == true { kind = .proposedAwake }
            else if sleeps.contains(where: { $0.contains(midpoint) }) { kind = .sleep }
            else { kind = .awake }
            return Segment(id: index,
                           startFraction: pair.0.timeIntervalSince(window.start) / window.duration,
                           endFraction: pair.1.timeIntervalSince(window.start) / window.duration,
                           kind: kind)
        }
    }
}

/// Never show the stored total as if it included an invalid or unresolved break.
enum AwakeBreakPreview {
    case invalid(String)
    case pending
    case unavailable
    case completed(RecordingIntervalPresentation, end: Date)

    init(draft: AwakeBreakDraft, existing: [SleepRecord], records: [SleepRecord],
         now: Date, calendar: Calendar) {
        if let message = draft.validationMessage(existing: existing, now: now) {
            self = .invalid(message)
        } else if let end = draft.parent.completedEnd(at: now) {
            guard let candidate = draft.record(existing: existing, now: now),
                  let result = RecordingIntervalPresentation(parent: draft.parent, existing: existing,
                      proposed: candidate, editingID: draft.editing?.id, records: records,
                      now: now, calendar: calendar) else {
                self = .unavailable
                return
            }
            self = .completed(result, end: end)
        } else {
            self = .pending
        }
    }

    // Moving the start past the old end is allowed, but the first minute must fit
    // in the parent session and be free of other breaks. Never change the real draft.
    static func startValidation(_ draft: AwakeBreakDraft, existing: [SleepRecord], now: Date) -> String? {
        var probe = draft
        probe.end = probe.start.addingTimeInterval(60)
        return probe.validationMessage(existing: existing, now: now)
    }
}

struct AwakeBreakSummary: View {
    let preview: AwakeBreakPreview
    @Environment(\.dynamicTypeSize) private var type

    @ViewBuilder var body: some View {
        switch preview {
        case .invalid(let message):
            RecordingValidation(message: message).padding(.horizontal, 4)
        case .pending:
            notice("Sleep end unconfirmed", "Saving this break keeps the session open. Confirm the end later to see net sleep.")
                .accessibilityIdentifier("recording.break.pending")
        case .unavailable:
            notice("Net sleep unavailable", "Check the recorded times for this sleep session.")
        case .completed(let result, _):
            let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                          : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Label {
                    Text("Net sleep").homeFont(14, weight: .medium).foregroundStyle(HomeColor.muted)
                } icon: {
                    Image(systemName: "moon.stars").foregroundStyle(HomeColor.accent)
                }
                .accessibilityLabel("Net sleep after saving")
                .frame(maxWidth: .infinity, alignment: .leading)
                HomeDuration(RecordingFormat.duration(result.netMinutes), number: 19, unit: 13)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("recording.resultingNetSleep")
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
        }
    }

    private func notice(_ title: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            if !type.isAccessibilitySize {
                Image(systemName: "clock").homeFont(22).foregroundStyle(HomeColor.warm).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(title).homeFont(15, weight: .semibold).foregroundStyle(HomeColor.heading)
                Text(detail).homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(HomeColor.coach, in: RoundedRectangle(cornerRadius: 21))
        .overlay { RoundedRectangle(cornerRadius: 21).strokeBorder(HomeColor.coachLine) }
        .accessibilityElement(children: .combine)
    }
}
