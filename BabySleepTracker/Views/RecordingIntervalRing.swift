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
    let start: Date
    let format: HomeDateFormat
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
        case .completed(let result, let end):
            VStack(spacing: 3) {
                let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                              : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Text("Net sleep after saving").homeFont(15, weight: .semibold)
                        .foregroundStyle(HomeColor.heading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HomeDuration(RecordingFormat.duration(result.netMinutes), number: 23, unit: 16)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("recording.resultingNetSleep")
                }
                if !type.isAccessibilitySize {
                    VStack(spacing: 8) {
                        timeline(result)
                        HStack {
                            Text(format.time(start))
                            Spacer(minLength: 4)
                            if result.segments.contains(where: { $0.kind == .awake }) {
                                HStack(spacing: 5) {
                                    Circle().fill(CoachColor.sun).frame(width: 8, height: 8)
                                    Text("This break")
                                }
                                Spacer(minLength: 4)
                                HStack(spacing: 5) {
                                    Circle().fill(previousBreakColor).frame(width: 7, height: 7)
                                    Text("Other breaks")
                                }
                                Spacer(minLength: 4)
                            }
                            Text(format.time(end))
                        }
                        .monospacedDigit().homeFont(12, weight: .medium, relativeTo: .caption)
                        .foregroundStyle(HomeColor.muted)
                    }
                    .accessibilityHidden(true)
                }
            }
            .padding(16)
            .modifier(HomeCardSurface(overview: true))
        }
    }

    private var previousBreakColor: Color { HomeColor.warm.opacity(0.70) }

    private func timeline(_ result: RecordingIntervalPresentation) -> some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let center = proxy.size.height - 6
            ZStack {
                Capsule().fill(HomeColor.ribbon.opacity(0.14)).frame(height: 12).position(x: width / 2, y: center)
                Capsule().fill(LinearGradient(colors: [HomeColor.ribbon, HomeColor.accent.opacity(0.85), HomeColor.ribbon],
                                              startPoint: .leading, endPoint: .trailing))
                    .frame(height: 6).position(x: width / 2, y: center)
                ForEach(result.segments) { part in
                    if part.kind != .sleep {
                        let x = width * CGFloat((part.startFraction + part.endFraction) / 2)
                        // The center remains exact. Widen subpixel breaks just enough to be seen.
                        let length = width * CGFloat(part.endFraction - part.startFraction)
                        Capsule()
                            .fill(part.kind == .awake ? previousBreakColor : CoachColor.sun)
                            .frame(width: max(6, length), height: part.kind == .awake ? 6 : 8)
                            .background(Capsule().fill(HomeColor.card).padding(-1.5))
                            .position(x: x, y: center)
                            .zIndex(part.kind == .proposedAwake ? 1 : 0)
                    }
                }
                // Draw the wake illustration once, above all segments, even for a very short break.
                if let selected = result.segments.first(where: { $0.kind == .proposedAwake }) {
                    let x = width * CGFloat((selected.startFraction + selected.endFraction) / 2)
                    HomeArt.morningWake.image(size: 34)
                        .shadow(color: CoachColor.sun.opacity(0.24), radius: 5, y: 2)
                        .position(x: x, y: center - 19)
                }
            }
            .frame(width: width, height: proxy.size.height)
        }
        .frame(height: 43)
        .allowsHitTesting(false)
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
