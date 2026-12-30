import SwiftUI

extension AwakeBreakDraft {
    enum DurationChange {
        case preset(Int)
        case step(Int)
    }

    /// Move both endpoints together. Keeping the exact interval avoids losing
    /// seconds from an existing break or changing its length across midnight.
    func movingStart(to date: Date) -> Self {
        guard date != start else { return self }
        var copy = self
        copy.start = date
        copy.end = date.addingTimeInterval(end.timeIntervalSince(start))
        return copy
    }

    func changingDuration(_ change: DurationChange, existing: [SleepRecord], now: Date) -> Self? {
        var copy = self
        switch change {
        case .preset(let minutes): copy.end = start.addingTimeInterval(TimeInterval(minutes) * 60)
        case .step(let minutes): copy.end = end.addingTimeInterval(TimeInterval(minutes) * 60)
        }
        return copy.validationMessage(existing: existing, now: now) == nil ? copy : nil
    }
}

struct AddBreakView: View {
    let existingBreaks: [SleepRecord]
    let records: [SleepRecord]
    let onSave: (SleepRecord) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var draft: AwakeBreakDraft
    @State private var confirmedEndOrDuration = false
    @State private var submission = RecordingSubmission()
    @State private var saveFailed = false
    @State private var cancellationFailed = false
    @State private var showsParent = false

    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var endpoint: RecordingEndpoint?

    init(parent: SleepRecord, editingBreak: SleepRecord? = nil, existingBreaks: [SleepRecord] = [],
         records: [SleepRecord]? = nil, onSave: @escaping (SleepRecord) -> Bool) {
        self.existingBreaks = existingBreaks
        self.records = records ?? ([parent] + existingBreaks)
        self.onSave = onSave
        _draft = State(initialValue: AwakeBreakDraft(parent: parent, editing: editingBreak))
    }

    private var format: HomeDateFormat { HomeDateFormat(calendar: calendar, locale: locale) }
    private var parentTitle: String { draft.parent.kind == .nightSleep ? "Night Sleep" : "Nap" }

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { _ in
                form(now: Date())
            }
            .sheet(item: $endpoint) { timeEditor($0) }
            .sheet(isPresented: $showsParent) {
                SleepSessionSheet(parent: draft.parent, records: records) { showsParent = false }
            }
            .alert(cancellationFailed ? "Could Not Cancel" : "Could Not Save", isPresented: $saveFailed) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(cancellationFailed
                     ? "Cancellation could not be saved. Your entry is still open; try Cancel again."
                     : "The sleep session may have changed or this interval is already recorded. Your changes are still here; review the record and try again.")
            }
        }
        .tint(HomeColor.accent)
        .presentationDetents(type >= .xxLarge || verticalSizeClass == .compact ? [.large] : [.height(604), .large])
        .presentationDragIndicator(.visible)
        .onDisappear { if !showsParent && endpoint == nil { _ = draft.abandon() } }
        .interactiveDismissDisabled(draft.requiresExplicitCancellation)
    }

    private func cancel() {
        if draft.abandon() { dismiss() } else { cancellationFailed = true; saveFailed = true }
    }

    private func form(now: Date) -> some View {
        let result = AwakeBreakPreview(draft: draft, existing: existingBreaks, records: records, now: now, calendar: calendar)
        return RecordingScreen(
            title: draft.editing == nil ? "Add Awake Break" : "Edit Awake Break",
            saveTitle: draft.editing == nil ? "Save Awake Break" : "Save Changes",
            saveEnabled: !submission.isSubmitted && draft.validationMessage(existing: existingBreaks, now: now) == nil,
            onCancel: cancel, onSave: save, spacing: 12
        ) {
            parentButton(now: now)
            VStack(spacing: 0) {
                timeButton(.start)
                Divider()
                BreakDurationControls(draft: $draft, confirmed: $confirmedEndOrDuration, existing: existingBreaks, now: now)
                Divider()
                timeButton(.end)
            }
            .padding(.horizontal, 16)
            .background(HomeColor.card, in: RoundedRectangle(cornerRadius: 23))
            .overlay { RoundedRectangle(cornerRadius: 23).strokeBorder(HomeColor.line).allowsHitTesting(false) }
            .shadow(color: HomeColor.shadow.opacity(0.4), radius: 9, y: 4)
            AwakeBreakSummary(preview: result)
        }
    }

    private func clock(_ date: Date) -> String {
        RecordingFormat.clock(date, calendar: calendar, locale: locale)
    }

    private func timeButton(_ field: RecordingEndpoint) -> some View {
        let title = field == .start ? "Woke up" : "Fell back asleep"
        let date = field == .start ? draft.start : draft.end
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) :
            AnyLayout(HStackLayout(spacing: 8))
        return Button { endpoint = field } label: {
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).homeFont(15, weight: .semibold).foregroundStyle(HomeColor.heading)
                    Text(format.day(date)).homeFont(12, relativeTo: .caption).foregroundStyle(HomeColor.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    Text(clock(date)).homeFont(21, weight: .semibold, relativeTo: .title3)
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    Image(systemName: "pencil").homeFont(14, weight: .medium)
                }
                .foregroundStyle(HomeColor.accent).layoutPriority(1)
            }
            .padding(.vertical, 12)
            .frame(minHeight: 82)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(RecordingFormat.timestamp(date, calendar: calendar))
        .accessibilityHint(field == .start ? "Moves both times and keeps the duration." : "Changes the end of this break.")
        .accessibilityIdentifier("recording.\(field.rawValue).edit")
    }

    private func parentButton(now: Date) -> some View {
        let dates = interval(draft.parent, now: now)
        return Button { showsParent = true } label: {
            HStack(spacing: 10) {
                if !type.isAccessibilitySize {
                    (draft.parent.kind == .nightSleep ? RecordingArt.night : RecordingArt.nap).image(size: 46)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(parentTitle).homeFont(16, weight: .semibold).foregroundStyle(HomeColor.heading)
                    Text(dates).homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").homeFont(12, weight: .semibold).foregroundStyle(HomeColor.muted)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(minHeight: 84)
            .background { RecordingHorizon(height: 90) }
            .background(HomeColor.card)
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(HomeColor.line).allowsHitTesting(false) }
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(parentTitle), \(dates)")
        .accessibilityHint("Shows the sleep session and saved awake breaks")
        .accessibilityIdentifier("recording.parent")
    }

    private func interval(_ record: SleepRecord, now: Date) -> String {
        let start = format.day(record.date) + ", " + clock(record.date)
        guard let end = record.completedEnd(at: now) else { return start + " · end unconfirmed" }
        let day = calendar.isDate(record.date, inSameDayAs: end) ? "" : format.day(end) + ", "
        return start + " – " + day + clock(end)
    }

    private func timeEditor(_ endpoint: RecordingEndpoint) -> some View {
        func candidate(_ value: Date) -> AwakeBreakDraft {
            if endpoint == .start { return draft.movingStart(to: value) }
            var copy = draft
            copy.end = value
            return copy
        }
        return RecordingTimeEditor(
            title: endpoint == .start ? "Woke up" : "Fell back asleep",
            identifier: "recording.\(endpoint.rawValue)",
            initialValue: endpoint == .start ? draft.start : draft.end,
            fixedCalendar: calendar,
            newEntry: endpoint, onStillSleeping: nil, isBreak: true,
            feedback: { value in
                let proposed = candidate(value)
                if endpoint == .start, proposed.validationMessage(existing: existingBreaks, now: Date()) == nil {
                    return "Fell back asleep · " + format.day(proposed.end) + ", " + clock(proposed.end)
                }
                return feedback(proposed, now: Date())
            },
            validation: { value in
                let now = Date()
                if endpoint == .start {
                    return AwakeBreakPreview.startValidation(candidate(value), existing: existingBreaks, now: now)
                }
                return candidate(value).validationMessage(existing: existingBreaks, now: now)
            },
            onDone: { selection in
                if endpoint == .end && selection.hasChanged { confirmedEndOrDuration = true }
                draft = candidate(selection.value)
            }
        )
        .presentationDetents(type.isAccessibilitySize || verticalSizeClass == .compact ? [.large] : [.height(450), .large])
        .presentationDragIndicator(.visible)
    }

    private func feedback(_ candidate: AwakeBreakDraft, now: Date) -> String {
        guard candidate.validationMessage(existing: existingBreaks, now: now) == nil else {
            return "Next, choose when your baby fell back asleep."
        }
        let minutes = Int(candidate.end.timeIntervalSince(candidate.start) / 60)
        let awake = "Awake \(TimeFormat.minutes(minutes))"
        guard candidate.parent.completedEnd(at: now) != nil else { return awake }
        let net = candidate.netMinutes(existing: existingBreaks, records: records, now: now, calendar: calendar)
        return net.map { awake + " · Net sleep \(TimeFormat.minutes($0))" } ?? awake
    }

    private func save() {
        cancellationFailed = false
        submission.submit(draft: draft, existing: existingBreaks, now: Date(),
                          confirmedEndOrDuration: confirmedEndOrDuration, save: { record in
            let saved = onSave(record)
            saveFailed = !saved
            return saved
        }, dismiss: { dismiss() })
    }
}

private struct BreakDurationControls: View {
    @Binding var draft: AwakeBreakDraft
    @Binding var confirmed: Bool
    let existing: [SleepRecord]
    let now: Date
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .title2) private var numberSize: CGFloat = 24
    @ScaledMetric(relativeTo: .footnote) private var unitSize: CGFloat = 15

    private var duration: TimeInterval { draft.end.timeIntervalSince(draft.start) }

    private func apply(_ change: AwakeBreakDraft.DurationChange) {
        guard let next = draft.changingDuration(change, existing: existing, now: Date()) else { return }
        draft = next
        confirmed = true
    }

    var body: some View {
        let stacked = type >= .xxLarge
        let row = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5)) :
            AnyLayout(HStackLayout(spacing: 4))
        return VStack(spacing: 3) {
            row {
                HStack(spacing: 7) {
                    Circle().fill(CoachColor.sun).frame(width: 6, height: 6).accessibilityHidden(true)
                    Text("Time awake")
                        .homeFont(13, weight: .medium, relativeTo: .footnote)
                        .foregroundStyle(HomeColor.muted)
                        .accessibilityIdentifier("recording.duration.caption")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    stepButton(-1)
                    amount.frame(minWidth: 52, maxWidth: stacked ? .infinity : nil)
                    stepButton(1)
                }
                .layoutPriority(1)
            }
            let columns = Array(repeating: GridItem(.flexible(), spacing: 7),
                                count: type.isAccessibilitySize ? 2 : (stacked ? 3 : 5))
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach([5, 10, 15, 20, 30], id: \.self) { presetButton($0) }
            }
        }
        .padding(.vertical, 10)
        .buttonStyle(.plain)
    }

    private var amount: some View {
        let minutes = max(0, Int(duration / 60))
        let label = minutes > 0 ? RecordingFormat.duration(minutes) : "–"
        let digits = Font.system(size: numberSize, weight: .semibold, design: .rounded)
        let unit = Font.system(size: unitSize, weight: .medium, design: .rounded)
        var value = Text(minutes > 0 ? "" : "–")
        if minutes >= 60 {
            value = Text("\(minutes / 60)").font(digits) + Text("h").font(unit)
        }
        if minutes % 60 != 0 {
            let space = minutes >= 60 ? " " : ""
            value = value + Text("\(space)\(minutes % 60)").font(digits) + Text("m").font(unit)
        }
        return value.monospacedDigit().foregroundStyle(HomeColor.warm)
            .lineLimit(1).minimumScaleFactor(0.65)
            .accessibilityLabel(label)
            .accessibilityIdentifier("recording.awakeDuration")
    }

    private func stepButton(_ delta: Int) -> some View {
        let increase = delta > 0
        let enabled = draft.changingDuration(.step(delta), existing: existing, now: now) != nil
        return Button {
            apply(.step(delta))
        } label: {
            Image(systemName: increase ? "plus" : "minus")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(HomeColor.warm)
                .frame(width: 32, height: 32)
                .background(HomeColor.coach, in: Circle())
                .overlay { Circle().strokeBorder(HomeColor.coachLine) }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityLabel(increase ? "Add one minute" : "Subtract one minute")
        .accessibilityIdentifier(increase ? "recording.break.increase" : "recording.break.decrease")
    }

    private func presetButton(_ minutes: Int) -> some View {
        let selected = duration == TimeInterval(minutes * 60)
        let enabled = draft.changingDuration(.preset(minutes), existing: existing, now: now) != nil
        let shape = RoundedRectangle(cornerRadius: 13)
        return Button {
            apply(.preset(minutes))
        } label: {
            Text("\(minutes)m")
                .homeFont(13, weight: .semibold, relativeTo: .footnote)
                .foregroundStyle(selected ? HomeColor.warm : HomeColor.value)
                .lineLimit(1).minimumScaleFactor(0.72)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(selected ? HomeColor.coach : HomeColor.inset.opacity(0.65), in: shape)
                .overlay { shape.strokeBorder(selected ? HomeColor.warm : HomeColor.line) }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityLabel("\(minutes) minutes awake")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("recording.break.preset.\(minutes)")
    }
}

/// Only the stored session is shown here. The draft belongs to the underlying editor.
struct SavedSleepSession {
    let parent: SleepRecord
    let now: Date
    let end: Date?
    let elapsed: Int?
    let net: Int?
    let breaks: [SleepRecord]

    init(parent: SleepRecord, records: [SleepRecord], now: Date, calendar: Calendar) {
        self.parent = parent
        self.now = now
        breaks = records.filter { $0.kind == .break && $0.parentNapID == parent.id }
            .sorted { $0.date < $1.date }
        end = parent.completedEnd(at: now)
        if end != nil {
            net = SleepAccounting(records: records, now: now, calendar: calendar)
                .completedMinutes(sleepIDs: [parent.id])
            elapsed = nil
        } else {
            net = nil
            let active = SleepStateCalculator.assess(records: records, wakes: [],
                evaluation: .init(now: now, calendar: calendar)).active
            if parent.isOngoing, let active, active.record.id == parent.id, active.record.date == parent.date {
                elapsed = active.elapsed
            } else {
                elapsed = nil
            }
        }
    }
}

private struct SleepSessionSheet: View {
    let parent: SleepRecord
    let records: [SleepRecord]
    let done: () -> Void
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var heightClass
    @State private var contentHeight: CGFloat = 290

    var body: some View {
        NavigationStack {
            ScrollView {
                TimelineView(.everyMinute) { _ in
                    SleepSessionContent(session: SavedSleepSession(parent: parent, records: records,
                        now: Date(), calendar: calendar), format: HomeDateFormat(calendar: calendar, locale: locale))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { height in
                    if height > 0 { contentHeight = height }
                }
            }
            .background(HomeColor.stage.ignoresSafeArea())
            .navigationTitle("Sleep Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: done).accessibilityIdentifier("recording.parent.done")
                }
            }
        }
        .tint(HomeColor.accent)
        .presentationDetents(type.isAccessibilitySize || heightClass == .compact ? [.large] :
            [.height(min(560, contentHeight + 76)), .large])
        .presentationDragIndicator(.visible)
    }
}

private struct SleepSessionContent: View {
    let session: SavedSleepSession
    let format: HomeDateFormat
    @Environment(\.dynamicTypeSize) private var type

    private var night: Bool { session.parent.kind == .nightSleep }
    private var stacked: Bool { type >= .xxLarge }
    private var open: Bool { session.end == nil }
    private var lastTime: Date? { session.end ?? (session.elapsed == nil ? nil : session.now) }
    private var crossesMidnight: Bool {
        guard let lastTime else { return false }
        return !format.calendar.isDate(lastTime, inSameDayAs: session.parent.date)
    }

    var body: some View {
        VStack(spacing: 14) {
            HistoryCard(hero: true) {
                header
                if lastTime == nil {
                    HStack {
                        Text("Started").homeFont(14).foregroundStyle(HomeColor.muted)
                        Spacer()
                        Text(format.time(session.parent.date)).homeFont(19, weight: .semibold)
                            .monospacedDigit().foregroundStyle(HomeColor.heading)
                    }
                    .accessibilityElement(children: .combine)
                } else if stacked {
                    metric
                    clockRow
                } else {
                    metric.background { connectors }
                    clockRow.padding(.top, -10)
                }
            }
            savedBreaks
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var header: some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                             : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            HStack(spacing: 10) {
                (night ? RecordingArt.night : RecordingArt.nap).image(size: 54)
                VStack(alignment: .leading, spacing: 3) {
                    Text(night ? "Night Sleep" : "Nap").homeFont(18, weight: .semibold)
                        .foregroundStyle(HomeColor.heading)
                    ViewThatFits(in: .horizontal) {
                        Text(format.fullDay(session.parent.date)).fixedSize()
                        Text(session.parent.date.formatted(format.base.day().month(.abbreviated).year()))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Label(open ? "End pending" : "Completed", systemImage: open ? "clock" : "checkmark.circle.fill")
                .homeFont(12, weight: .semibold, relativeTo: .caption)
                .foregroundStyle(open ? HomeColor.warm : HomeColor.live)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(open ? HomeColor.breakTile : HomeColor.liveBackground, in: Capsule())
                .fixedSize(horizontal: !stacked, vertical: true)
                .accessibilityIdentifier("recording.session.status")
        }
    }

    private var metric: some View {
        VStack(spacing: 3) {
            HomeDuration((session.elapsed ?? session.net).map(RecordingFormat.duration) ?? "—", number: 35, unit: 20)
                .monospacedDigit()
                .accessibilityIdentifier("recording.session.duration")
            Text(session.elapsed != nil ? "Time since start" : (session.net == nil ? "Net sleep unavailable" : "Net sleep"))
                .homeFont(13, weight: .medium, relativeTo: .footnote)
                .foregroundStyle(HomeColor.muted)
                .accessibilityIdentifier("recording.session.caption")
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private var connectors: some View {
        Canvas { context, size in
            for trailing in [false, true] {
                let sign: CGFloat = trailing ? 1 : -1
                let center = size.width / 2
                let x = center + sign * (center - 30)
                let dot = CGPoint(x: x, y: size.height - 8)
                let pending = open && trailing
                let color = pending ? HomeColor.warm : HomeColor.accent
                if center > 130 {
                    var line = Path()
                    line.move(to: CGPoint(x: center + sign * 83, y: 19))
                    line.addQuadCurve(to: dot, control: CGPoint(x: x, y: 20))
                    context.stroke(line, with: .color(HomeColor.ribbon.opacity(0.85)),
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: pending ? [3, 5] : []))
                }
                for radius: CGFloat in [8, 4] {
                    let rect = CGRect(x: x - radius, y: dot.y - radius, width: 2 * radius, height: 2 * radius)
                    context.fill(Path(ellipseIn: rect), with: .color(color.opacity(radius == 8 ? 0.14 : 1)))
                }
            }
        }
        .accessibilityHidden(true)
    }

    private var clockRow: some View {
        HStack(alignment: .top, spacing: 10) {
            clock(session.parent.date, label: "Started")
            Spacer(minLength: 0)
            clock(lastTime, label: session.elapsed != nil ? "Now" : "Ended")
        }
    }

    private func clock(_ date: Date?, label: String) -> some View {
        VStack(spacing: 2) {
            Text(date.map(format.time) ?? "—").homeFont(17, weight: .semibold)
                .monospacedDigit().foregroundStyle(HomeColor.heading)
            Text(label).homeFont(12, relativeTo: .caption).foregroundStyle(HomeColor.muted)
            if crossesMidnight, let date {
                Text(format.day(date)).homeFont(12, relativeTo: .caption).foregroundStyle(HomeColor.muted)
            }
        }
        .frame(minWidth: 60)
        .accessibilityElement(children: .combine)
    }

    private var savedBreaks: some View {
        VStack(spacing: 10) {
            HStack(spacing: 9) {
                RecordingArt.wake.image(size: 34)
                Text(session.breaks.isEmpty ? "No awake breaks saved yet" : "Saved awake breaks")
                    .homeFont(14, weight: .semibold, relativeTo: .subheadline)
                    .foregroundStyle(HomeColor.heading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("recording.session.breaks")
            }
            ForEach(session.breaks) { record in
                Divider()
                breakRow(record)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(HomeColor.coach, in: RoundedRectangle(cornerRadius: 21))
        .overlay { RoundedRectangle(cornerRadius: 21).strokeBorder(HomeColor.coachLine) }
    }

    private func breakRow(_ record: SleepRecord) -> some View {
        let end = record.completedEnd(at: session.now)
        let times = format.time(record.date) + " – " + (end.map(format.time) ?? "—")
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(times).homeFont(15, weight: .medium).monospacedDigit().foregroundStyle(HomeColor.heading)
                if crossesMidnight || !format.calendar.isDate(record.date, inSameDayAs: session.parent.date) ||
                    end.map({ !format.calendar.isDate(record.date, inSameDayAs: $0) }) == true {
                    let days = end.flatMap { format.calendar.isDate(record.date, inSameDayAs: $0) ? nil : format.day($0) }
                    Text(format.day(record.date) + (days.map { " – " + $0 } ?? ""))
                        .homeFont(12, relativeTo: .caption).foregroundStyle(HomeColor.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(end.map { RecordingFormat.duration(Int($0.timeIntervalSince(record.date) / 60)) } ?? "End pending")
                .homeFont(15, weight: .semibold).foregroundStyle(HomeColor.warm)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("recording.session.break.\(record.id)")
    }
}
