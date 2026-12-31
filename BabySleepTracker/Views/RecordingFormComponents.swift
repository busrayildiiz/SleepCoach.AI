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
    static func clock(_ date: Date, calendar: Calendar, locale: Locale) -> String {
        date.formatted(HomeDateFormat(calendar: calendar, locale: locale).base.hour().minute(.twoDigits))
    }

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

private struct RecordingBackgroundTapKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    fileprivate var recordingBackgroundTap: Int {
        get { self[RecordingBackgroundTapKey.self] }
        set { self[RecordingBackgroundTapKey.self] = newValue }
    }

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
    var spacing: CGFloat = 16
    var cancelTitle = "Cancel"
    var identifierPrefix = "recording"
    var saveIdentifier: String? = nil
    var usesHorizon = false
    @State private var backgroundTap = 0
    private var background: Color { usesHorizon ? HomeColor.card : HomeColor.stage }
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: spacing, content: content)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 20)
                    .frame(minHeight: geometry.size.height, alignment: .top)
                    .background {
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture { backgroundTap += 1 }
                            .accessibilityHidden(true)
                    }
                    .environment(\.recordingBackgroundTap, backgroundTap)
            }
            .accessibilityIdentifier("\(identifierPrefix).scroll")
            .scrollDismissesKeyboard(.interactively)
            .environment(\.recordingCompactHeight, geometry.size.height < 520)
        }
        .background {
            ZStack(alignment: .top) {
                background
                if usesHorizon { RecordingHorizon(height: 260) }
            }.ignoresSafeArea()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let saveTitle {
                RecordingSaveButton(title: saveTitle, enabled: saveEnabled, action: onSave,
                                    identifier: saveIdentifier ?? "\(identifierPrefix).save")
                    .padding(.horizontal, 16)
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
                    .tint(HomeColor.accent)
                    .accessibilityIdentifier("\(identifierPrefix).cancel")
            }
        }
        .tint(HomeColor.accent)
    }
}

enum RecordingEndpoint: String, Identifiable {
    case start, end
    var id: String { rawValue }
}

enum RecordingArt: String {
    case wake = "HomeWake"
    case plan = "HomePlan"
    case nap = "TodaySleepNapActive"
    case night = "TodaySleepNightActive"
    case sleeping = "TodaySleepZzzCloud"

    func image(size: CGFloat) -> some View {
        Image(rawValue).renderingMode(.original).resizable().scaledToFit()
            .frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Decorative sky shared by single-time and interval entries.
struct RecordingHorizon: View {
    var height: CGFloat = 150
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let amber = Color(hex: dark ? 0xE6A756 : 0xFFDF9C, opacity: dark ? 0.21 : 0.61)
        let lilac = Color(hex: dark ? 0x975EE9 : 0xE2C0FC, opacity: dark ? 0.27 : 0.48)
        ZStack {
            EllipticalGradient(colors: [lilac, lilac.opacity(0)], center: .init(x: 0.99, y: 0.08),
                               startRadiusFraction: 0, endRadiusFraction: 0.7)
            EllipticalGradient(colors: [amber, amber.opacity(0)], center: .init(x: 0.3, y: 0.24),
                               startRadiusFraction: 0, endRadiusFraction: 0.68)
            Image("RecordingClouds").resizable()
                .frame(height: min(156, height))
        }
        .frame(height: height)
        .mask(LinearGradient(stops: [.init(color: .black, location: 0.65), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// Fine adjustments stay within the selected local day. The exact picker owns date changes.
struct RecordingTimeRuler: View {
    @Binding var selection: Date
    let calendar: Calendar
    let identifier: String
    var ticksOnly = false
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var type
    @GestureState private var preview: Date?
    private static let pitch: CGFloat = 5

    static func minuteOffset(for translation: CGSize) -> Int {
        guard abs(translation.width) >= 6,
              abs(translation.width) > 1.5 * abs(translation.height) else { return 0 }
        return Int((-translation.width / pitch).rounded())
    }

    private func proposedTime(for translation: CGSize) -> Date? {
        let offset = Self.minuteOffset(for: translation)
        return offset == 0 ? nil : shifted(selection, by: offset)
    }

    private func shifted(_ date: Date, by minutes: Int) -> Date? {
        RecordingEndpointSelection.adjustedMinute(date, by: minutes, calendar: calendar)
    }

    private func adjust(_ amount: Int) {
        if let next = shifted(selection, by: amount) { selection = next }
    }

    func step(_ amount: Int) -> some View {
        Button { adjust(amount) } label: {
            Text(amount < 0 ? "−5m" : "+5m")
                .homeFont(15, weight: .semibold).foregroundStyle(HomeColor.accent)
                .frame(minWidth: 50, minHeight: 44)
                .background(HomeColor.inset, in: Capsule())
                .contentShape(Rectangle())
        }
        .disabled(shifted(selection, by: amount) == nil)
        .accessibilityLabel(amount < 0 ? "Five minutes earlier" : "Five minutes later")
        .accessibilityIdentifier(identifier + (amount < 0 ? ".earlier" : ".later"))
    }

    private var ticks: some View {
        let style = HomeDateFormat(calendar: calendar, locale: locale).base
            .hour(.defaultDigits(amPM: .omitted)).minute(.twoDigits)
        let pitch = Self.pitch
        let displayed = preview ?? selection
        return Canvas { context, size in
            let center = size.width / 2
            let count = Int(center / pitch)
            for offset in -count...count {
                guard let date = shifted(displayed, by: offset) else { continue }
                let x = center + CGFloat(offset) * pitch
                let minute = calendar.component(.minute, from: date)
                let major = minute.isMultiple(of: 15)
                let height: CGFloat = offset == 0 ? 27 : (major ? 21 : (minute.isMultiple(of: 5) ? 16 : 9))
                let width: CGFloat = offset == 0 ? 3 : 1.5
                let rect = CGRect(x: x - width / 2, y: 28 - height, width: width, height: height)
                let ink = offset == 0 ? HomeColor.accent : (major ? HomeColor.ribbon : HomeColor.track)
                context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(ink))
                if preview == nil && major && x > 20 && x < size.width - 20 && !type.isAccessibilitySize {
                    let text = Text(date.formatted(style)).font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundColor(HomeColor.muted)
                    context.draw(text, at: CGPoint(x: x, y: 42))
                }
            }
            if let preview {
                let text = Text(RecordingFormat.clock(preview, calendar: calendar, locale: locale))
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundColor(HomeColor.accent)
                context.draw(text, at: CGPoint(x: center, y: 42))
            }
        }
        .frame(height: 54)
        .contentShape(Rectangle())
        // A scroll may start with horizontal drift. Preview locally so canceled
        // or vertical drags never invalidate a confirmation on the actual draft.
        .simultaneousGesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($preview) { value, preview, _ in
                preview = proposedTime(for: value.translation)
            }
            .onEnded { value in
                if let next = proposedTime(for: value.translation) { selection = next }
            })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Adjust time")
        .accessibilityValue(RecordingFormat.clock(selection, calendar: calendar, locale: locale))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: adjust(1)
            case .decrement: adjust(-1)
            @unknown default: break
            }
        }
        .accessibilityIdentifier(identifier + ".ruler")
    }

    var body: some View {
        if ticksOnly {
            ticks
        } else {
            HStack(spacing: 6) { step(-5); ticks; step(5) }
                .buttonStyle(.plain)
        }
    }
}

struct RecordingIntervalCard: View {
    @Binding var start: Date
    @Binding var end: Date
    var ongoing: Binding<Bool>? = nil
    let entryKind: SleepKind
    var editingSleep = false
    var endUnconfirmed = false
    var lockedStartCalendar: Calendar? = nil
    var recordingCalendar: Calendar? = nil
    let feedback: (Date, Date) -> String
    let validation: (Date, Date) -> String?
    var onEndSelection: ((RecordingEndpointSelection) -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.recordingCompactHeight) private var compactHeight
    @Environment(\.calendar) private var localCalendar
    @State private var endpoint: RecordingEndpoint?

    private var isOngoing: Bool { ongoing?.wrappedValue ?? false }
    private var calendar: Calendar { lockedStartCalendar ?? recordingCalendar ?? localCalendar }
    private var crossesMidnight: Bool { !isOngoing && !calendar.isDate(start, inSameDayAs: end) }

    private var dateContext: String {
        let first = RecordingFormat.date(start, calendar: calendar)
        if crossesMidnight { return first + " – " + RecordingFormat.date(end, calendar: calendar) }
        return (calendar.isDateInToday(start) ? "Today, " : "") + first
    }

    var body: some View {
        TimelineView(.everyMinute) { _ in
            RecordingEntryCard(kind: entryKind, start: $start, end: $end,
                               now: Date(), ongoingBinding: ongoing, showsDates: crossesMidnight,
                               endUnconfirmed: endUnconfirmed, editingSleep: editingSleep,
                               startLocked: lockedStartCalendar != nil,
                               editStart: { endpoint = .start }, editEnd: { endpoint = .end }) {
                entryHeader
            }
            .environment(\.calendar, calendar)
            .environment(\.timeZone, calendar.timeZone)
        }
        .sheet(item: $endpoint) { endpoint in
            RecordingTimeEditor(
                title: endpoint == .start ? "Start time" : "End time",
                identifier: "recording.\(endpoint.rawValue)",
                initialValue: endpoint == .start ? start : end,
                fixedCalendar: editingSleep ? calendar : (lockedStartCalendar ?? recordingCalendar),
                newEntry: endpoint,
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
                (endpoint == .end ? [.height(490), .large] : [.medium, .large]))
            .presentationDragIndicator(.visible)
        }
    }

    @ViewBuilder private var entryHeader: some View {
        if let lockedStartCalendar {
            HStack(spacing: 10) {
                RecordingArt.plan.image(size: 36)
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
                RecordingArt.plan.image(size: 36)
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
}

struct RecordingTimeEditor: View {
    let title: String
    let identifier: String
    let feedback: (Date) -> String
    let validation: (Date) -> String?
    let onDone: (RecordingEndpointSelection) -> Void
    let fixedCalendar: Calendar?
    let newEntry: RecordingEndpoint
    let onStillSleeping: (() -> Void)?
    let isBreak: Bool
    let editingSleep: Bool
    @State private var invalidSelection = false
    @Environment(\.dismiss) private var dismiss
    @State private var selection: RecordingEndpointSelection

    init(title: String, identifier: String, initialValue: Date, fixedCalendar: Calendar? = nil,
         newEntry: RecordingEndpoint, onStillSleeping: (() -> Void)?, isBreak: Bool = false, editingSleep: Bool = false,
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
            if fixedCalendar == nil && !isBreak && !editingSleep {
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

    private var accent: Color { HomeColor.accent }

    // A valid start can be applied first when moving the whole interval forward.
    private func canApply(at now: Date) -> Bool {
        guard !invalidSelection else { return false }
        if isBreak { return validation(selection.value) == nil }
        switch newEntry {
        case .start: return selection.value <= now
        case .end: return selection.value <= now && validation(selection.value) == nil
        }
    }

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { _ in editor(now: Date()) }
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
                if message == nil {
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
        .background(HomeColor.stage)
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

struct SleepTypeSelector: View {
    @Binding var selection: SleepKind
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        layout {
            choice(.dayNap, "Nap", "bed.double", "recording.kind.nap")
            choice(.nightSleep, "Night Sleep", "moon.stars", "recording.kind.night")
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
    @Binding var start: Date
    @Binding var end: Date
    let now: Date
    let ongoingBinding: Binding<Bool>?
    private var ongoing: Bool { ongoingBinding?.wrappedValue ?? false }
    let showsDates: Bool
    var endUnconfirmed = false
    var editingSleep = false
    var startLocked = false
    var settlingAttempt = false
    let editStart: () -> Void
    let editEnd: () -> Void
    @ViewBuilder let header: () -> Header
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    @State private var focusedTime: RecordingEndpoint?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.recordingBackgroundTap) private var backgroundTap
    private var timePrefix: String { settlingAttempt ? "settling" : "recording" }
    private var nap: Bool { kind == .dayNap }
    private var stacked: Bool { type >= .xxLarge }
    private var minutes: Int? {
        guard !endUnconfirmed else { return nil }
        let interval = (ongoing ? now : end).timeIntervalSince(start)
        guard interval >= (ongoing ? 0 : 60), ongoing || end <= now else { return nil }
        return Int(interval / 60)
    }

    var body: some View {
        VStack(spacing: focusedTime == nil ? 16 : 10) {
            VStack(spacing: 5) {
                header()
                summary
                    .contentShape(Rectangle())
                    .onTapGesture { focusedTime = nil }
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
                if let focusedTime, !(ongoing && focusedTime == .end) {
                    RecordingTimeRuler(selection: focusedTime == .start ? $start : $end,
                                       calendar: calendar, identifier: "\(timePrefix).\(focusedTime.rawValue)")
                        .padding(.top, 5)
                        .id(focusedTime)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 15)
            .padding(.top, 10)
            .padding(.bottom, focusedTime == nil ? 16 : 10)
            .background(alignment: .top) { RecordingHorizon(height: 188) }
            .clipShape(RoundedRectangle(cornerRadius: 24))
            .modifier(HomeCardSurface())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: focusedTime)
            .onChange(of: ongoing) { _ in focusedTime = nil }
            .onChange(of: backgroundTap) { _ in focusedTime = nil }
            if let ongoingBinding {
                RecordingSwitchRow(title: "Still sleeping", art: .sleeping, isOn: ongoingBinding,
                                   identifier: "recording.ongoing", hint: sleepingHint, compact: focusedTime != nil)
            }
        }
    }

    private var durationCaption: LocalizedStringKey {
        if settlingAttempt { return "Ended without sleep" }
        if endUnconfirmed { return "End unconfirmed" }
        if ongoing { return "Elapsed so far" }
        return nap ? "Nap duration" : "Sleep duration"
    }

    private var summary: some View {
        let art: RecordingArt = settlingAttempt ? .sleeping : (nap ? .nap : .night)
        return VStack(spacing: 2) {
            art.image(size: 88)
                .shadow(color: HomeColor.accent.opacity(0.12), radius: 10, y: 6)
            HomeDuration(minutes.map(RecordingFormat.duration) ?? "–", number: 39, unit: 22)
                .lineLimit(stacked ? 2 : 1).minimumScaleFactor(0.68)
                .accessibilityIdentifier("recording.duration")
            Text(durationCaption)
                .homeFont(14, weight: .medium, relativeTo: .subheadline)
                .foregroundStyle(HomeColor.muted)
                .accessibilityIdentifier("recording.duration.caption")
        }
        .multilineTextAlignment(.center)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .background { if !stacked { SleepEntryArc(ongoing: ongoing || endUnconfirmed) } }
    }

    private func timeButton(_ date: Date, isStart: Bool) -> some View {
        let label: LocalizedStringKey = settlingAttempt ? (isStart ? "Started" : "Stopped") : (isStart ? "Start" : "End")
        let endpoint: RecordingEndpoint = isStart ? .start : .end
        let selected = focusedTime == endpoint
        let formatted = startLocked ? RecordingFormat.timestamp(date, calendar: calendar) :
            date.formatted(Date.FormatStyle(date: .complete, time: .shortened, locale: locale,
                                            calendar: calendar, timeZone: calendar.timeZone))
        return ZStack(alignment: .topTrailing) {
            Button {
                focusedTime = selected ? nil : endpoint
            } label: {
                tile(label, date: date, live: false, selected: selected)
                    .overlay {
                        RoundedRectangle(cornerRadius: 17)
                            .strokeBorder(HomeColor.accent, lineWidth: selected ? 1.5 : 0)
                    }
            }
            .accessibilityLabel(Text(label))
            .accessibilityValue(formatted)
            .accessibilityHint(selected ? "Hide quick adjustments" : "Show quick adjustments")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("\(timePrefix).\(endpoint.rawValue).quick")
            Button(action: isStart ? editStart : editEnd) {
                Image(systemName: selected ? "pencil" : "chevron.down")
                    .homeFont(13, weight: .semibold).foregroundStyle(HomeColor.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(settlingAttempt ? Text(label) : Text(isStart ? "Start time" : "End time"))
            .accessibilityValue(formatted)
            .accessibilityHint("Opens the time and date editor")
            .accessibilityIdentifier("\(timePrefix).\(endpoint.rawValue).edit")
        }
        .buttonStyle(.plain)
    }

    private func tile(_ title: LocalizedStringKey, date: Date, live: Bool, locked: Bool = false, selected: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).homeFont(13, weight: .medium, relativeTo: .footnote)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if locked || live {
                    Image(systemName: locked ? "lock.fill" : "circle.fill")
                        .homeFont(live ? 8 : 11, weight: .semibold).accessibilityHidden(true)
                } else {
                    Color.clear.frame(width: 24, height: 14)
                }
            }
            .foregroundStyle(live ? HomeColor.live : HomeColor.accent)
            Text(RecordingFormat.clock(date, calendar: calendar, locale: locale))
                .homeFont(25, weight: .semibold, relativeTo: .title2)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                .foregroundStyle(live ? HomeColor.live : (selected ? HomeColor.accent : HomeColor.heading))
            if showsDates || (ongoing && !calendar.isDate(start, inSameDayAs: now)) {
                Text(HomeDateFormat(calendar: calendar, locale: locale).day(date))
                    .homeFont(12, relativeTo: .caption).foregroundStyle(HomeColor.muted)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(live ? HomeColor.liveBackground : HomeColor.inset, in: RoundedRectangle(cornerRadius: 17))
        .contentShape(Rectangle())
    }

    private var sleepingHintText: LocalizedStringKey {
        if editingSleep && !nap {
            return ongoing ? "Turn off to enter the time your baby woke up." : "Turn on to leave the end time open."
        }
        return ongoing ? "Finish from Home when your baby wakes." : "Add the end time later."
    }

    private var sleepingHint: some View {
        Text(sleepingHintText)
            .homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct RecordingSwitchRow<Hint: View>: View {
    let title: LocalizedStringKey
    let art: RecordingArt
    @Binding var isOn: Bool
    let identifier: String
    let hint: Hint
    var compact = false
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
        .padding(.horizontal, 14).padding(.vertical, compact ? 9 : 15)
        .background(HomeColor.coach, in: RoundedRectangle(cornerRadius: 21))
        .overlay { RoundedRectangle(cornerRadius: 21).strokeBorder(HomeColor.coachLine).allowsHitTesting(false) }
    }
}

// Connects the two displayed times. No predicted end or progress target.
private struct SleepEntryArc: View {
    let ongoing: Bool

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
                let color = live ? HomeColor.live : HomeColor.accent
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

private struct RecordingSaveButton: View {
    let title: String
    let enabled: Bool
    let action: () -> Void
    let identifier: String

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "checkmark").homeFont(16, weight: .bold)
                .multilineTextAlignment(.center)
                .foregroundStyle(HomeColor.primaryInk)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(LinearGradient(colors: [HomeColor.primary, HomeColor.accent],
                                           startPoint: .leading, endPoint: .trailing), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.5)
        .disabled(!enabled)
        .accessibilityIdentifier(identifier)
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
