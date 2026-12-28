import SwiftUI

// Recording-only values follow the approved image; AI Coach's tokens stay unchanged.
enum RecordingColor {
    static let actionFill = Color(red: 0.47, green: 0.28, blue: 0.82)
    static let accent = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            // AI Coach purple blended with 15% white for text contrast on dark surfaces.
            return UIColor(red: 0.55 * 0.85 + 0.15, green: 0.45 * 0.85 + 0.15,
                           blue: 0.96 * 0.85 + 0.15, alpha: 1)
        }
        return UIColor(red: 0.47, green: 0.28, blue: 0.82, alpha: 1)
    })
    static let ink = CoachColor.ink
    static let secondary = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .secondaryLabel : UIColor(red: 0.35, green: 0.34, blue: 0.49, alpha: 1)
    })
    static let background = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .systemGroupedBackground : UIColor(red: 0.975, green: 0.956, blue: 0.997, alpha: 1)
    })
    static let surface = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .secondarySystemGroupedBackground : UIColor.white.withAlphaComponent(0.74)
    })
    static let inset = accent.opacity(0.055)
    static let border = accent.opacity(0.07)
}

private struct RecordingFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight
    let rounded: Bool

    init(size: CGFloat, weight: Font.Weight, rounded: Bool) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
        self.weight = weight
        self.rounded = rounded
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: rounded ? .rounded : .default))
    }
}

extension View {
    func recordingFont(_ size: CGFloat, weight: Font.Weight = .regular, rounded: Bool = false) -> some View {
        modifier(RecordingFont(size: size, weight: weight, rounded: rounded))
    }
}

enum RecordingFormat {
    static func duration(_ minutes: Int) -> String {
        let value = max(0, minutes)
        let hours = value / 60
        let remainder = value % 60
        return hours == 0 ? "\(remainder) m" : "\(hours) h" + (remainder == 0 ? "" : " \(remainder) m")
    }

    static func timestamp(_ value: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        let zone = calendar.timeZone.abbreviation(for: value) ?? calendar.timeZone.identifier
        return "\(formatter.string(from: value)) \(zone)"
    }

    static func date(_ value: Date, year: Bool = true, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = year ? "d MMM yyyy" : "d MMM"
        return formatter.string(from: value)
    }
}

private struct RecordingCompactHeightKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var recordingCompactHeight: Bool {
        get { self[RecordingCompactHeightKey.self] }
        set { self[RecordingCompactHeightKey.self] = newValue }
    }
}

struct RecordingScreen<Content: View>: View {
    let title: String
    let saveTitle: String?
    let saveEnabled: Bool
    let onCancel: () -> Void
    let onSave: () -> Void
    var spacing: CGFloat = 34
    var usesEntryCard = false
    var cancelTitle = "Cancel"
    var identifierPrefix = "recording"
    var backgroundColor = RecordingColor.background
    var saveCornerRadius: CGFloat? = nil
    var saveHorizontalPadding: CGFloat = 20
    var cancelColor = RecordingColor.accent
    private var background: Color { usesEntryCard ? HomeColor.stage : backgroundColor }
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: spacing, content: content)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.top, usesEntryCard ? 14 : 28)
                    .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.interactively)
            .environment(\.recordingCompactHeight, geometry.size.height < 520)
        }
        .background(background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let saveTitle {
                Group {
                    if usesEntryCard {
                        SleepEntrySave(title: saveTitle, enabled: saveEnabled, action: onSave)
                    } else {
                        RecordingSaveButton(title: saveTitle, enabled: saveEnabled, action: onSave,
                                            identifier: "\(identifierPrefix).save", cornerRadius: saveCornerRadius)
                    }
                }
                .padding(.horizontal, usesEntryCard ? 16 : saveHorizontalPadding)
                .padding(.top, 12)
                .padding(.bottom, 16)
                .background(background)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(cancelTitle, action: onCancel)
                    .tint(usesEntryCard ? HomeColor.accent : cancelColor)
                    .accessibilityIdentifier("\(identifierPrefix).cancel")
            }
        }
        .tint(usesEntryCard ? HomeColor.accent : RecordingColor.accent)
    }
}

struct RecordingSurface: View {
    var cornerRadius: CGFloat = 18
    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(RecordingColor.surface)
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(RecordingColor.border, lineWidth: 1)
            }
            .shadow(color: RecordingColor.accent.opacity(0.065), radius: 5, x: 0, y: 2)
    }
}

struct RecordingCard<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RecordingSurface())
    }
}

struct RecordingSectionLabel: View {
    let title: String
    var body: some View {
        Text(title.uppercased())
            .recordingFont(11, weight: .bold)
            .tracking(0.5)
            .foregroundStyle(RecordingColor.secondary)
            .padding(.horizontal, 7)
            .accessibilityAddTraits(.isHeader)
    }
}

enum RecordingEndpoint: String, Identifiable {
    case start, end
    var id: String { rawValue }
}

struct RecordingIntervalCard: View {
    @Binding var start: Date
    @Binding var end: Date
    var ongoing: Binding<Bool>? = nil
    var entryKind: SleepKind? = nil
    var editingSleep = false
    var endUnconfirmed = false
    var lockedStartCalendar: Calendar? = nil
    var recordingCalendar: Calendar? = nil
    let feedback: (Date, Date) -> String
    let validation: (Date, Date) -> String?
    var onEndSelection: ((RecordingEndpointSelection) -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.recordingCompactHeight) private var compactHeight
    @State private var endpoint: RecordingEndpoint?

    private var isOngoing: Bool { ongoing?.wrappedValue ?? false }
    private var calendar: Calendar { recordingCalendar ?? lockedStartCalendar ?? .current }
    private var crossesMidnight: Bool { !isOngoing && !calendar.isDate(start, inSameDayAs: end) }

    private var dateContext: String {
        let first = RecordingFormat.date(start, calendar: calendar)
        if crossesMidnight { return first + " – " + RecordingFormat.date(end, calendar: calendar) }
        return (calendar.isDateInToday(start) ? "Today, " : "") + first
    }

    var body: some View {
        Group {
            if let entryKind {
                TimelineView(.everyMinute) { _ in
                    RecordingEntryCard(kind: entryKind, start: start, end: end,
                                       now: Date(), ongoingBinding: ongoing, showsDates: crossesMidnight,
                                       endUnconfirmed: endUnconfirmed, editingSleep: editingSleep,
                                       startLocked: lockedStartCalendar != nil,
                                       editStart: { endpoint = .start }, editEnd: { endpoint = .end }) {
                        entryHeader
                    }
                    .environment(\.calendar, calendar)
                    .environment(\.timeZone, calendar.timeZone)
                }
            } else {
                standardInterval
            }
        }
        .sheet(item: $endpoint) { endpoint in
            RecordingTimeEditor(
                title: endpoint == .start ? "Start time" : "End time",
                identifier: "recording.\(endpoint.rawValue)",
                initialValue: endpoint == .start ? start : end,
                fixedCalendar: lockedStartCalendar ?? recordingCalendar,
                newEntry: entryKind == nil ? nil : endpoint,
                onStillSleeping: ongoing.map { binding in { binding.wrappedValue = true } },
                editingSleep: editingSleep,
                feedback: { value in feedback(endpoint == .start ? value : start, endpoint == .end ? value : end) },
                validation: { value in validation(endpoint == .start ? value : start, endpoint == .end ? value : end) },
                onDone: { selection in
                    if endpoint == .start {
                        start = selection.value
                    } else if let onEndSelection {
                        onEndSelection(selection)
                    } else {
                        end = selection.value
                    }
                }
            )
            .presentationDetents(dynamicType.isAccessibilitySize || compactHeight ? [.large] :
                (entryKind != nil && endpoint == .end ? [.height(490), .large] : [.medium, .large]))
            .presentationDragIndicator(.visible)
        }
    }

    @ViewBuilder private var entryHeader: some View {
        if let lockedStartCalendar {
            HStack(spacing: 10) {
                HomeArt.plan.image(size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Recorded start").homeFont(13, weight: .medium).foregroundStyle(HomeColor.muted)
                    Text(RecordingFormat.timestamp(start, calendar: lockedStartCalendar))
                        .homeFont(15, weight: .semibold).foregroundStyle(HomeColor.heading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
        } else {
            dateButton
        }
    }

    private var dateButton: some View {
        Button { endpoint = .start } label: {
            HStack(spacing: 8) {
                HomeArt.plan.image(size: 36)
                Text(dateContext).homeFont(15, weight: .semibold).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").homeFont(12, weight: .semibold).foregroundStyle(HomeColor.muted)
            }
            .foregroundStyle(HomeColor.heading)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Recording date")
        .accessibilityValue(dateContext)
        .accessibilityHint("Opens the date and time editor")
        .accessibilityIdentifier("recording.date.edit")
    }

    private var standardInterval: some View {
        VStack(spacing: 0) {
            if lockedStartCalendar == nil {
                Button { endpoint = .start } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "calendar").recordingFont(20, weight: .medium)
                            .foregroundStyle(RecordingColor.secondary)
                        Text(dateContext).recordingFont(14, weight: .semibold)
                            .foregroundStyle(RecordingColor.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").recordingFont(13, weight: .medium)
                            .foregroundStyle(RecordingColor.secondary)
                    }
                    .frame(minHeight: 28)
                    .padding(16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Recording date")
                .accessibilityValue(dateContext)
                .accessibilityHint("Opens the date and time editor")
                .accessibilityIdentifier("recording.date.edit")
                Rectangle().fill(RecordingColor.border).frame(height: 1).accessibilityHidden(true)
            }
            if let ongoing {
                Toggle("Still Sleeping", isOn: ongoing)
                    .recordingFont(14, weight: .semibold)
                    .foregroundStyle(RecordingColor.ink)
                    .accessibilityIdentifier("recording.ongoing")
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
            }
            Group {
                if dynamicType.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 14) { endpoints }
                } else {
                    HStack(spacing: 12) {
                        startButton
                        Rectangle().fill(RecordingColor.border).frame(width: 1, height: 44)
                            .accessibilityHidden(true)
                        endControl
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 19)
        }
        .background(RecordingSurface())
    }

    @ViewBuilder private var endpoints: some View { startButton; endControl }

    @ViewBuilder private var startButton: some View {
        if let calendar = lockedStartCalendar {
            VStack(alignment: .leading, spacing: 4) {
                Text("Recorded start").recordingFont(12, weight: .medium)
                Text(RecordingFormat.timestamp(start, calendar: calendar))
                    .recordingFont(15, weight: .semibold).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityIdentifier("recording.start.fixed")
        } else {
            RecordingTimeButton(title: recordingCalendar == nil ? "Start" : "Start date and time",
                                date: start, identifier: "recording.start.edit", calendar: recordingCalendar) { endpoint = .start }
        }
    }

    @ViewBuilder private var endControl: some View {
        if isOngoing {
            VStack(alignment: .leading, spacing: 6) {
                Text("End").recordingFont(12, weight: .medium).foregroundStyle(RecordingColor.secondary)
                Text("Not recorded").recordingFont(14, weight: .semibold)
                    .foregroundStyle(RecordingColor.secondary)
                    .accessibilityIdentifier("recording.ongoingNotice")
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        } else {
            RecordingTimeButton(title: lockedStartCalendar == nil && recordingCalendar == nil ? "End" : "End date and time", date: end,
                                identifier: "recording.end.edit", calendar: lockedStartCalendar ?? recordingCalendar) { endpoint = .end }
        }
    }
}

private struct RecordingTimeButton: View {
    let title: String
    let date: Date
    let identifier: String
    var calendar: Calendar? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                label
                HStack(spacing: 4) {
                    Text(calendar.map { RecordingFormat.timestamp(date, calendar: $0) } ?? date.formatted(date: .omitted, time: .shortened))
                        .recordingFont(22, weight: .semibold, rounded: true)
                        .monospacedDigit().lineLimit(calendar == nil ? 1 : nil).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").recordingFont(12, weight: .medium)
                        .foregroundStyle(RecordingColor.secondary)
                }
                .foregroundStyle(RecordingColor.ink)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(RecordingColor.inset))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) time")
        .accessibilityValue(calendar.map { RecordingFormat.timestamp(date, calendar: $0) } ?? date.formatted(date: .complete, time: .shortened))
        .accessibilityHint("Opens the time and date editor")
        .accessibilityIdentifier(identifier)
    }

    private var label: some View {
        Text(title).recordingFont(12, weight: .medium).foregroundStyle(RecordingColor.secondary)
    }
}

struct RecordingTimeEditor: View {
    let title: String
    let identifier: String
    let feedback: (Date) -> String
    let validation: (Date) -> String?
    let onDone: (RecordingEndpointSelection) -> Void
    let fixedCalendar: Calendar?
    let newEntry: RecordingEndpoint?
    let onStillSleeping: (() -> Void)?
    let isBreak: Bool
    let editingSleep: Bool
    @State private var invalidSelection = false
    @Environment(\.dismiss) private var dismiss
    @State private var selection: RecordingEndpointSelection

    init(title: String, identifier: String, initialValue: Date, fixedCalendar: Calendar? = nil,
         newEntry: RecordingEndpoint?, onStillSleeping: (() -> Void)?, isBreak: Bool = false, editingSleep: Bool = false,
         feedback: @escaping (Date) -> String, validation: @escaping (Date) -> String?,
         onDone: @escaping (RecordingEndpointSelection) -> Void) {
        self.title = title
        self.identifier = identifier
        self.feedback = feedback
        self.validation = validation
        self.onDone = onDone
        self.fixedCalendar = fixedCalendar
        self.newEntry = newEntry
        self.onStillSleeping = onStillSleeping
        self.isBreak = isBreak
        self.editingSleep = editingSleep
        _selection = State(initialValue: RecordingEndpointSelection(initialValue))
    }

    private func pickerBinding(changesDay: Bool) -> Binding<Date> {
        Binding(get: { selection.value }, set: { selected in
            if newEntry != nil && fixedCalendar == nil && !isBreak && !editingSleep {
                selection.select(RecordingEndpointSelection.minute(selected, calendar: .current))
                return
            }
            guard let calendar = fixedCalendar else { selection.select(selected); return }
            let day = changesDay ? selected : selection.value
            let time = changesDay ? selection.value : selected
            if let combined = RecordingEndpointSelection.combine(day: day, time: time,
                    preserving: selection.value, calendar: calendar) {
                selection.select(combined)
                invalidSelection = false
            } else {
                invalidSelection = true
            }
        })
    }

    private var accent: Color { newEntry == nil ? RecordingColor.accent : HomeColor.accent }

    // A valid start can be applied first when moving the whole interval forward.
    private func canApply(at now: Date) -> Bool {
        guard !invalidSelection else { return false }
        if isBreak { return validation(selection.value) == nil }
        switch newEntry {
        case .start: return selection.value <= now
        case .end: return selection.value <= now && validation(selection.value) == nil
        case nil: return true
        }
    }

    var body: some View {
        NavigationStack {
            if newEntry != nil {
                TimelineView(.everyMinute) { _ in editor(now: Date()) }
            } else {
                editor(now: Date())
            }
        }
        .environment(\.calendar, fixedCalendar ?? .current)
        .environment(\.timeZone, (fixedCalendar ?? .current).timeZone)
        .tint(accent)
    }

    private func editor(now: Date) -> some View {
        let message = validation(selection.value)
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                DatePicker("Date", selection: pickerBinding(changesDay: true), displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .accessibilityIdentifier("\(identifier).date")
                DatePicker(title, selection: pickerBinding(changesDay: false), displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .accessibilityLabel(title)
                    .accessibilityIdentifier("\(identifier).time")
                    .frame(maxWidth: .infinity)
                if newEntry == nil || message == nil {
                    Text(feedback(selection.value)).font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                        .accessibilityIdentifier("recording.editor.feedback")
                }
                if let calendar = fixedCalendar {
                    Text(RecordingFormat.timestamp(selection.value, calendar: calendar))
                        .recordingFont(13).accessibilityIdentifier("\(identifier).selection")
                }
                if invalidSelection {
                    RecordingValidation(message: "Choose a valid local time for this date.")
                } else if let message {
                    RecordingValidation(message: message)
                }
                if newEntry == .end, let onStillSleeping {
                    Button {
                        onStillSleeping()
                        dismiss()
                    } label: {
                        Label("Still Sleeping", systemImage: "bed.double.fill")
                    }
                    .buttonStyle(HomeActionStyle(borderColor: HomeColor.line))
                    .accessibilityHint("Keep the start time and leave the end open.")
                    .accessibilityIdentifier("recording.time.stillSleeping")
                }
            }
            .padding(16)
        }
        .background(newEntry == nil ? RecordingColor.background : HomeColor.stage)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }.accessibilityIdentifier("recording.time.cancel")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    guard canApply(at: Date()) else { return }
                    onDone(selection)
                    dismiss()
                }
                .disabled(!canApply(at: now))
                .fontWeight(.semibold)
                .accessibilityIdentifier("recording.time.done")
            }
        }
    }
}

struct RecordingValidation: View {
    let message: String
    var body: some View {
        Label {
            Text(message).accessibilityIdentifier("recording.validation")
        } icon: {
            Image(systemName: "exclamationmark.circle")
        }
        .font(.caption)
        .foregroundStyle(CoachColor.red)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct RecordingSaveButton: View {
    let title: String
    let enabled: Bool
    let action: () -> Void
    var identifier = "recording.save"
    var cornerRadius: CGFloat? = nil

    var body: some View {
        Button(action: action) {
            Text(title)
                .recordingFont(16, weight: .semibold)
                .multilineTextAlignment(.center)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(enabled ? Color.white : RecordingColor.secondary)
                .background {
                    let fill = enabled ? RecordingColor.actionFill : RecordingColor.inset
                    if let cornerRadius {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(fill)
                    } else {
                        Capsule().fill(fill)
                    }
                }
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityIdentifier(identifier)
    }
}

// MARK: - New sleep entry

struct SleepTypeSelector: View {
    @Binding var selection: SleepKind
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        layout {
            choice(.dayNap, "Nap", "bed.double.fill", "recording.kind.nap")
            choice(.nightSleep, "Night Sleep", "moon.stars.fill", "recording.kind.night")
        }
        .padding(5)
        .background(HomeColor.card, in: RoundedRectangle(cornerRadius: 26))
        .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(HomeColor.line).allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recording.kind")
    }

    private func choice(_ kind: SleepKind, _ title: LocalizedStringKey, _ symbol: String, _ id: String) -> some View {
        let selected = selection == kind
        return Button { selection = kind } label: {
            Label(title, systemImage: symbol)
                .homeFont(14, weight: selected ? .semibold : .medium, relativeTo: .subheadline)
                .foregroundStyle(selected ? HomeColor.accent : HomeColor.muted)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(selected ? HomeColor.inset : Color.clear, in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

struct RecordingEntryCard<Header: View>: View {
    let kind: SleepKind
    let start: Date
    let end: Date
    let now: Date
    let ongoingBinding: Binding<Bool>?
    private var ongoing: Bool { ongoingBinding?.wrappedValue ?? false }
    let showsDates: Bool
    var endUnconfirmed = false
    var editingSleep = false
    var startLocked = false
    let editStart: () -> Void
    let editEnd: () -> Void
    @ViewBuilder let header: () -> Header
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    private var awake: Bool { kind == .break }
    private var nap: Bool { kind == .dayNap }
    private var stacked: Bool { type >= .xxLarge }
    private var minutes: Int? {
        guard !endUnconfirmed else { return nil }
        let interval = (ongoing ? now : end).timeIntervalSince(start)
        guard interval >= (ongoing ? 0 : 60), ongoing || end <= now else { return nil }
        return Int(interval / 60)
    }

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 12) {
                header()
                summary
                let layout = stacked ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    if startLocked {
                        tile("Start", date: start, live: false, locked: true)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("recording.start.fixed")
                    } else {
                        timeButton(start, isStart: true)
                    }
                    if ongoing && endUnconfirmed {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("End").homeFont(13, weight: .medium).foregroundStyle(HomeColor.accent)
                            Text("Not recorded").homeFont(16, weight: .semibold).foregroundStyle(HomeColor.heading)
                        }
                        .padding(14).frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
                        .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 17))
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("recording.ongoingNotice")
                    } else if ongoing {
                        tile("Now", date: now, live: true)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("recording.ongoingNotice")
                    } else {
                        timeButton(end, isStart: false)
                    }
                }
            }
            .padding(16)
            .modifier(HomeCardSurface())
            if let ongoingBinding {
                RecordingSwitchRow(title: "Still Sleeping", art: .coach, isOn: ongoingBinding,
                                   identifier: "recording.ongoing", hint: sleepingHint)
            }
        }
    }

    private var summary: some View {
        VStack(spacing: 4) {
            if awake {
                HomeArt.morningWake.image(size: 84)
            } else {
                HistoryArt(nap ? "TodaySleepNapActive" : "TodaySleepNightActive", 84)
            }
            HomeDuration(minutes.map(RecordingFormat.duration) ?? "–", number: 40, unit: 23)
                .accessibilityIdentifier(awake ? "recording.awakeDuration" : "recording.duration")
            Text(endUnconfirmed ? "End unconfirmed" : (awake ? "Time awake" : (ongoing ? "Elapsed so far" : (nap ? "Nap duration" : "Sleep duration"))))
                .homeFont(14, weight: .medium, relativeTo: .subheadline)
                .foregroundStyle(HomeColor.muted)
                .accessibilityIdentifier("recording.duration.caption")
        }
        .multilineTextAlignment(.center)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .background { if !stacked { SleepEntryArc(ongoing: ongoing || endUnconfirmed, awake: awake) } }
    }

    private func timeButton(_ date: Date, isStart: Bool) -> some View {
        let label: LocalizedStringKey = awake ? (isStart ? "Woke up" : "Fell back asleep") : (isStart ? "Start" : "End")
        return Button(action: isStart ? editStart : editEnd) {
            tile(label, date: date, live: false)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(awake ? Text(label) : Text(isStart ? "Start time" : "End time"))
        .accessibilityValue(startLocked ? RecordingFormat.timestamp(date, calendar: calendar) :
            date.formatted(Date.FormatStyle(date: .complete, time: .shortened, locale: locale,
                                            calendar: calendar, timeZone: calendar.timeZone)))
        .accessibilityHint("Opens the time and date editor")
        .accessibilityIdentifier(isStart ? "recording.start.edit" : "recording.end.edit")
    }

    private func tile(_ title: LocalizedStringKey, date: Date, live: Bool, locked: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).homeFont(13, weight: .medium, relativeTo: .footnote)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: locked ? "lock.fill" : (live ? "circle.fill" : "chevron.right"))
                    .homeFont(live ? 8 : 11, weight: .semibold).accessibilityHidden(true)
            }
            .foregroundStyle(live ? HomeColor.live : HomeColor.accent)
            Text(HomeDateFormat(calendar: calendar, locale: locale).time(date))
                .homeFont(25, weight: .semibold, relativeTo: .title2)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                .foregroundStyle(live ? HomeColor.live : HomeColor.heading)
            if showsDates || (ongoing && !calendar.isDate(start, inSameDayAs: now)) {
                Text(HomeDateFormat(calendar: calendar, locale: locale).day(date))
                    .homeFont(12, relativeTo: .caption).foregroundStyle(HomeColor.muted)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(live ? HomeColor.liveBackground : HomeColor.inset, in: RoundedRectangle(cornerRadius: 17))
        .contentShape(Rectangle())
    }

    private var sleepingHintText: LocalizedStringKey {
        if editingSleep && !nap {
            return ongoing ? "Turn off to enter the time your baby woke up." : "Turn on to leave the end time open."
        }
        return ongoing ? (nap ? "Finish this nap from Home when your baby wakes." : "End this sleep from Home when your baby wakes.") :
            "Save just the start time and add the end later."
    }

    private var sleepingHint: some View {
        Text(sleepingHintText)
            .homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct RecordingSwitchRow<Hint: View>: View {
    let title: LocalizedStringKey
    let art: HomeArt
    @Binding var isOn: Bool
    let identifier: String
    let hint: Hint
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $isOn) {
                HStack(spacing: 10) {
                    if !type.isAccessibilitySize { art.image(size: 40) }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title).homeFont(16, weight: .semibold).foregroundStyle(HomeColor.heading)
                            .fixedSize(horizontal: false, vertical: true)
                        if !type.isAccessibilitySize { hint }
                    }
                }
            }
            .toggleStyle(.switch)
            .tint(HomeColor.live)
            .accessibilityIdentifier(identifier)
            if type.isAccessibilitySize { hint }
        }
        .padding(16)
        .background(HomeColor.coach, in: RoundedRectangle(cornerRadius: 21))
        .overlay { RoundedRectangle(cornerRadius: 21).strokeBorder(HomeColor.coachLine).allowsHitTesting(false) }
    }
}

// Connects the two displayed times. No predicted end or progress target.
private struct SleepEntryArc: View {
    let ongoing: Bool
    let awake: Bool

    var body: some View {
        Canvas { context, size in
            let center = size.width / 2
            let y = size.height - 5
            for side: CGFloat in [-1, 1] {
                let live = side > 0 && ongoing
                let dot = CGPoint(x: center + side * (center + 6) / 2, y: y)
                var curve = Path()
                curve.move(to: CGPoint(x: center + side * 42, y: 47))
                curve.addCurve(to: dot, control1: CGPoint(x: center + side * center * 0.85, y: 59),
                               control2: CGPoint(x: center + side * center * 0.87, y: y - 40))
                context.stroke(curve, with: .color(HomeColor.ribbon.opacity(0.8)),
                               style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: live ? [4, 6] : []))
                let color = awake ? CoachColor.sun : (live ? HomeColor.live : HomeColor.accent)
                for radius: CGFloat in [9, 4.5] {
                    let bounds = CGRect(x: dot.x - radius, y: dot.y - radius, width: 2 * radius, height: 2 * radius)
                    context.fill(Path(ellipseIn: bounds), with: .color(color.opacity(radius == 9 ? 0.14 : 1)))
                }
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct SleepEntrySave: View {
    let title: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { Label(title, systemImage: "checkmark") }
            .buttonStyle(HomeActionStyle(primary: true, minHeight: 54))
            .opacity(enabled ? 1 : 0.5)
            .disabled(!enabled)
            .accessibilityIdentifier("recording.save")
    }
}

private extension AwakeAttempt.Reason {
    var symbol: String {
        switch self {
        case .notSleepy: return "sun.max"
        case .upset: return "heart"
        case .play: return "teddybear"
        case .interruption: return "bell"
        case .feeding: return "fork.knife"
        case .caregiverStopped: return "pause.circle"
        case .unsure: return "questionmark.circle"
        }
    }
}

/// Live selection ends the timer. In History the same choices only change the reason.
struct AttemptReasonMenu: View {
    var selected: AwakeAttempt.Reason?
    var endsTimer = false
    let choose: (AwakeAttempt.Reason?) -> Void

    var body: some View {
        Menu {
            ForEach(AwakeAttempt.Reason.allCases, id: \.self) { reason in
                Button {
                    choose(reason)
                } label: {
                    Label(reason.title, systemImage: selected == reason ? "checkmark" : reason.symbol)
                }
            }
            if selected != nil {
                Divider()
                Button("Remove reason") { choose(nil) }
            }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: selected?.symbol ?? "text.bubble")
                Text(selected?.title ?? (endsTimer ? "End with a reason" : "Add reason · Optional"))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down").font(.caption.bold())
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(HomeColor.accent)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityHint(endsTimer ? "Choosing a reason saves the attempt without recording sleep." : "Choose or change why this attempt ended.")
        .accessibilityIdentifier(endsTimer ? "settling.endWithReason" : "settling.reason")
    }
}
