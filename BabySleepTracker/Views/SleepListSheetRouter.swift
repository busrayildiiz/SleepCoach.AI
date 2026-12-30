import SwiftUI

struct SleepListSheetRouter: View {
    @Environment(\.dismiss) private var dismiss
    let sheet: SleepListView.ActiveSheet
    let records: [SleepRecord]
    let todayWakeTime: Date?
    let defaultWakeTime: Date
    let onRecordUpsert: (SleepRecord) -> Bool
    let onNightCompletion: (SleepRecord) -> NightSleepCompletionResult
    let onBackfilledNight: (SleepRecord, Bool) -> NightSleepCompletionResult
    let onBreakSaved: (SleepRecord) -> Bool
    let onDeleteRecords: (Set<UUID>) -> Void
    let onWakeTimeSave: (Date, WakeObservationCapture?, HomeWakeOperation, Calendar) -> String?
    let onWakeCorrectionSave: (MorningWakeCorrectionDraft, Date, MorningWakeCorrectionConfirmation?) -> MorningWakeCorrectionOutcome
    var update: Binding<HomePlanUpdate?> = .constant(nil)
    var retryRefresh: () -> Void = {}
    var onHistoricalWakeSaved: ((LearningEvidenceSnapshot, Date) -> Void)?

    var body: some View {
        switch sheet {
        case .addSleep(let editing, let date):
            AddRecordView(
                defaultDate: date,
                editingRecord: editing,
                vm: AddRecordViewModel(),
                onSave: onRecordUpsert
            )

        case .addNapInWindow(let window):
            AddRecordView(defaultDate: window.start, vm: AddRecordViewModel(), napOnly: true,
                          recordingCalendar: window.calendar, napWindow: window, onSave: onRecordUpsert)
                .environment(\.calendar, window.calendar)
                .environment(\.timeZone, window.calendar.timeZone)

        case .addHistoricalSleep(let selected):
            AddRecordView(defaultDate: selected.day, vm: AddRecordViewModel(), recordingCalendar: selected.calendar,
                          onSave: onRecordUpsert)
                .environment(\.calendar, selected.calendar)
                .environment(\.timeZone, selected.calendar.timeZone)

        case .addNightSleep(let date):
            AddRecordView(defaultDate: date, vm: AddRecordViewModel(), initialKind: .nightSleep,
                          onSave: onRecordUpsert)

        case .backfillNight(let day, let calendar):
            AddRecordView(defaultDate: day, vm: AddRecordViewModel(), initialKind: .nightSleep,
                          backfillCalendar: calendar, onBackfilledNight: onBackfilledNight, onSave: onRecordUpsert)
                .environment(\.calendar, calendar)
                .environment(\.timeZone, calendar.timeZone)

        case .finishNap(let parent):
            FinishNapEditorView(parent: parent, records: records, onSave: onRecordUpsert)

        case .endSleep(let parent, let review):
            // Keep the editor's original revision/capabilities alive after a partial
            // write. The command revalidates persistence; notifications cannot replace
            // this form with a different night or destroy its retry context.
            AddRecordView(defaultDate: parent.date, editingRecord: parent,
                          vm: AddRecordViewModel(), endingOngoing: true, reviewUnconfirmed: review,
                          onNightCompletion: parent.kind == .nightSleep ? onNightCompletion : nil, onSave: onRecordUpsert)

        case .addBreak(let parentID):
            if let parent = records.first(where: { $0.id == parentID && $0.kind != .break }) {
                AddBreakView(parent: parent,
                             existingBreaks: records.filter { $0.parentNapID == parent.id && $0.kind == .break },
                             records: records, onSave: onBreakSaved)
            } else {
                NavigationStack {
                    Text("This sleep session is no longer available.")
                        .padding(24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(RecordingColor.background)
                        .navigationTitle("Add Awake Break")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Cancel") { dismiss() }
                                    .accessibilityIdentifier("recording.cancel")
                            }
                        }
                }
                .tint(RecordingColor.accent)
            }

        case .dayDetail(let selected):
            let dayRecords = SleepAccounting(records: records, now: Date(), calendar: selected.calendar)
                .records(on: selected.day).sorted { $0.date < $1.date }
            DayDetailView(
                day: selected.day,
                records: dayRecords,
                onDelete: onDeleteRecords,
                onRecordUpsert: onRecordUpsert,
                onBreakSaved: onBreakSaved,
                onWakeCorrectionSave: onWakeCorrectionSave,
                calendar: selected.calendar,
                planUpdate: update,
                retryRefresh: retryRefresh,
                onHistoricalWakeSaved: onHistoricalWakeSaved
            )

        case .wakeCorrection(let draft):
            WakeTimeEditorView(correction: draft, onSave: onWakeCorrectionSave)

        case .historicalWake(let selected):
            HistoricalWakeEditor(day: selected.day, calendar: selected.calendar, fixedDay: true,
                                 onAcceptedSave: onHistoricalWakeSaved) { _, _ in }

        case .wakeTime(let association):
            let calendar = association?.calendar ?? .current
            let morning = association?.morning ?? calendar.startOfDay(for: defaultWakeTime)
            let wakes = DailyWakeRecordPersistence().load() ?? []
            let existing = DailyWakeRecord.uniqueObservation(in: wakes, on: morning,
                at: max(Date(), todayWakeTime ?? .distantPast), calendar: calendar)
            let routineWake = SleepRoutine.load(defaults: SecureDataStore.shared)?.wake(on: morning, calendar: calendar)
            let suggestion = existing?.wakeTime ?? (association == nil ? nil : routineWake) ?? todayWakeTime ?? defaultWakeTime
            let time = RecordingEndpointSelection.combine(day: morning, time: suggestion,
                preserving: suggestion, calendar: calendar) ?? morning
            WakeTimeEditorView(
                initialTime: time, association: association, calendar: calendar, existing: existing, usualWake: routineWake,
                onSave: onWakeTimeSave
            )
        }
    }
}

// MARK: - Single-time recording

enum RecordingMomentPrompt {
    case wake, confirmMorning, finishNap

    var title: LocalizedStringKey {
        if self == .finishNap { return "When did the nap end?" }
        let name = SecureDataStore.shared.string(forKey: "babyName")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let baby = name.isEmpty ? "your baby" : name
        return self == .confirmMorning ? "Is \(baby) up for the day?" : "When did \(baby) wake up?"
    }
}

struct RecordingMomentCard<Context: View, Details: View>: View {
    let prompt: RecordingMomentPrompt
    let timeLabel: LocalizedStringKey
    @Binding var selection: Date
    @Binding var expanded: Bool
    let calendar: Calendar
    let identifier: String
    var fixedDay: Date? = nil
    var wheelIdentifier: String? = nil
    var wheelLocale: Locale? = nil
    var editingDisabled = false
    @ViewBuilder let context: () -> Context
    @ViewBuilder let details: () -> Details
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 8) {
                RecordingArt.wake.image(size: 112)
                Text(prompt.title)
                    .homeFont(23, weight: .bold, relativeTo: .title3)
                    .foregroundStyle(HomeColor.heading)
                    .accessibilityAddTraits(.isHeader)
                context()
                    .homeFont(14, weight: .medium, relativeTo: .subheadline)
                    .foregroundStyle(HomeColor.muted)
            }
            VStack(spacing: 14) {
                adjustments
                if expanded || dynamicType.isAccessibilitySize {
                    timeWheel
                        .datePickerStyle(.wheel)
                        .labelsHidden()
                        .accessibilityLabel(timeLabel)
                        .accessibilityIdentifier(wheelIdentifier ?? "\(identifier).time")
                        .frame(minWidth: 0, maxWidth: .infinity)
                }
            }
            .environment(\.locale, wheelLocale ?? locale)
            .disabled(editingDisabled)
            details()
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, dynamicType.isAccessibilitySize ? 0 : 8)
        .padding(.top, 6)
    }

    @ViewBuilder private var adjustments: some View {
        let ruler = RecordingTimeRuler(selection: $selection, calendar: calendar, identifier: identifier, ticksOnly: true)
        if dynamicType >= .xxLarge {
            timeControl
            HStack(spacing: 14) {
                ruler.step(-5)
                ruler.step(5)
            }
            .buttonStyle(.plain)
        } else {
            HStack(spacing: 6) {
                ruler.step(-5)
                timeControl.frame(maxWidth: .infinity)
                ruler.step(5)
            }
            .buttonStyle(.plain)
        }
        ruler
    }

    @ViewBuilder private var timeControl: some View {
        if dynamicType.isAccessibilitySize {
            time
        } else {
            Button { expanded.toggle() } label: {
                HStack(spacing: 6) {
                    time
                    Image(systemName: expanded ? "chevron.up" : "pencil")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HomeColor.accent)
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(timeLabel)
            .accessibilityValue(Text(selection, style: .time))
            .accessibilityHint(expanded ? "Hide the time picker" : "Show the time picker")
            .accessibilityIdentifier("\(identifier).edit")
        }
    }

    private var time: some View {
        let style = HomeDateFormat(calendar: calendar, locale: wheelLocale ?? locale).base.hour().minute(.twoDigits)
        var value = selection.formatted(style.attributed)
        for run in value.runs where run.dateField == .amPM {
            value[run.range].font = .system(.title3, design: .rounded).weight(.semibold)
        }
        return Text(value)
            .homeFont(46, weight: .bold, relativeTo: .largeTitle)
            .foregroundStyle(HomeColor.heading)
            .lineLimit(1)
            .minimumScaleFactor(0.50)
    }

    @ViewBuilder private var timeWheel: some View {
        if let fixedDay, let interval = calendar.dateInterval(of: .day, for: fixedDay) {
            let lastInstant = Date(timeIntervalSinceReferenceDate: interval.end.timeIntervalSinceReferenceDate.nextDown)
            DatePicker(timeLabel, selection: $selection, in: interval.start...lastInstant, displayedComponents: .hourAndMinute)
        } else {
            DatePicker(timeLabel, selection: $selection, displayedComponents: .hourAndMinute)
        }
    }
}

// MARK: - Quick Nap Completion

private struct FinishNapEditorView: View {
    let records: [SleepRecord]
    let onSave: (SleepRecord) -> Bool
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.dismiss) private var dismiss
    @State private var draft: NapCompletionDraft
    @State private var showsTimeWheel = false
    @State private var saveFailed = false
    @State private var cancellationFailed = false
    @State private var failureMessage: String?

    init(parent: SleepRecord, records: [SleepRecord], now: Date = Date(), calendar: Calendar = .current,
         onSave: @escaping (SleepRecord) -> Bool) {
        self.records = records
        self.onSave = onSave
        _draft = State(initialValue: NapCompletionDraft(parent: parent, now: now, calendar: calendar))
    }

    private func pickerBinding(changesDay: Bool) -> Binding<Date> {
        Binding(get: { draft.end }, set: { draft.selectEnd($0, changesDay: changesDay) })
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            editor(now: context.date)
        }
    }

    @ViewBuilder private func editor(now: Date) -> some View {
        let validation = draft.validationMessage(records: records, now: now)
        NavigationStack {
            RecordingScreen(title: "Finish Nap", saveTitle: "Save End Time",
                            saveEnabled: validation == nil && !draft.isSubmitted, onCancel: cancel, onSave: save,
                            spacing: 16, identifierPrefix: "home.nap",
                            saveIdentifier: "recording.save", usesHorizon: true) {
                RecordingMomentCard(prompt: .finishNap, timeLabel: "Nap end time",
                                    selection: pickerBinding(changesDay: false), expanded: $showsTimeWheel,
                                    calendar: draft.calendar, identifier: "home.nap.end") {
                    Text("Nap started at \(RecordingFormat.timestamp(draft.parent.date, calendar: draft.calendar)).")
                        .accessibilityIdentifier("home.nap.start")
                    DatePicker("End date", selection: pickerBinding(changesDay: true), displayedComponents: .date)
                        .datePickerStyle(.compact)
                        .accessibilityIdentifier("home.nap.end.date")
                } details: {
                    if validation == nil, let minutes = napMinutes {
                        Text("Nap duration  \(TimeFormat.minutes(minutes))")
                            .homeFont(15, weight: .semibold)
                            .foregroundStyle(HomeColor.heading)
                            .accessibilityIdentifier("home.nap.duration")
                    }
                    Text(RecordingFormat.timestamp(draft.end, calendar: draft.calendar))
                        .homeFont(13, weight: .medium, relativeTo: .footnote)
                        .foregroundStyle(HomeColor.muted)
                        .accessibilityIdentifier("home.nap.end.selection")
                }
                if let validation { RecordingValidation(message: validation) }
            }
        }
        .alert(cancellationFailed ? "Could Not Cancel" : "Could Not Finish Nap", isPresented: $saveFailed) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(cancellationFailed
                 ? "Cancellation could not be saved. Your entry is still open; try Cancel again."
                 : failureMessage ?? "Saving did not finish. Your selected end time is still here; please try again.")
        }
        .environment(\.calendar, draft.calendar)
        .environment(\.timeZone, draft.calendar.timeZone)
        .tint(HomeColor.accent)
        .presentationDetents(dynamicType >= .xxLarge || showsTimeWheel ? [.large] : [.height(640), .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(draft.requiresExplicitCancellation)
        .onDisappear { _ = draft.abandon() }
    }

    private var napMinutes: Int? {
        let breaks = records.filter { $0.kind == .break && $0.parentNapID == draft.parent.id }
        guard breaks.allSatisfy({ $0.completedEnd(at: draft.end) != nil }) else { return nil }
        return draft.parent.totalMinutes(breaks: breaks, at: draft.end)
    }

    private func save() {
        cancellationFailed = false
        let now = Date()
        // Re-read before submitting: an awake break may have been added while the sheet was open.
        let currentRecords = SleepRecordPersistence().load() ?? []
        failureMessage = draft.validationMessage(records: currentRecords, now: now)
        guard failureMessage == nil else { saveFailed = true; return }
        if !draft.submit(records: currentRecords, now: now, save: onSave, dismiss: { dismiss() }) {
            saveFailed = true
        }
    }

    private func cancel() {
        if draft.abandon() { dismiss() } else { cancellationFailed = true; saveFailed = true }
    }
}

// MARK: - Wake Time Editor

struct WakeTimeEditorView: View {
    let onSave: ((Date, WakeObservationCapture?, HomeWakeOperation, Calendar) -> String?)?
    let onCorrectionSave: ((MorningWakeCorrectionDraft, Date, MorningWakeCorrectionConfirmation?) -> MorningWakeCorrectionOutcome)?
    let association: AssociatedHomeWake?
    let usualWake: Date?
    @State private var calendar: Calendar
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.dismiss) private var dismiss
    @State private var draft: WakeObservationDraft?
    @State private var showsTimeWheel = false
    @State private var correctionDraft: MorningWakeCorrectionDraft?
    @State private var correctionSelection: Date
    @State private var pairedConfirmation: MorningWakeCorrectionConfirmation?
    @State private var proposedCorrectionTime: Date?
    @State private var saveFailed = false
    @State private var saveFailureMessage: String?
    @State private var cancellationFailed = false
    @State private var confirmSuggestedTime = false
    @State private var confirmPairedCorrection = false
    @State private var confirmAbandonCorrection = false

    init(initialTime: Date, association: AssociatedHomeWake?, calendar: Calendar, existing: DailyWakeRecord?,
         usualWake: Date? = nil,
         onSave: @escaping (Date, WakeObservationCapture?, HomeWakeOperation, Calendar) -> String?) {
        self.onSave = onSave
        onCorrectionSave = nil
        self.association = association
        self.usualWake = usualWake
        _calendar = State(initialValue: calendar)
        _draft = State(initialValue: WakeObservationDraft(initial: initialTime, existing: existing))
        _correctionSelection = State(initialValue: initialTime)
    }

    init(correction: MorningWakeCorrectionDraft,
         onSave: @escaping (MorningWakeCorrectionDraft, Date, MorningWakeCorrectionConfirmation?) -> MorningWakeCorrectionOutcome) {
        self.onSave = nil
        onCorrectionSave = onSave
        association = nil
        usualWake = nil
        _calendar = State(initialValue: correction.context.calendar)
        _correctionDraft = State(initialValue: correction)
        _correctionSelection = State(initialValue: correction.context.wake.wakeTime)
    }

    private var isCorrection: Bool { correctionDraft != nil }
    private var selectedTime: Date { isCorrection ? correctionSelection : draft?.selected ?? correctionSelection }
    private var requiresExplicitCancellation: Bool {
        correctionDraft?.requiresExplicitCancellation ?? draft?.requiresExplicitCancellation ?? false
    }
    private var selection: Binding<Date> {
        Binding(get: { selectedTime }, set: { value in
            if isCorrection {
                guard correctionDraft?.pendingTime == nil else { return }
                correctionSelection = value
                pairedConfirmation = nil
                proposedCorrectionTime = nil
            } else {
                draft?.selected = value
            }
        })
    }
    private var saveTitle: String {
        if isCorrection { return correctionDraft?.pendingTime == nil ? "Save Changes" : "Retry Save" }
        return association == nil ? "Save wake time" : "Save and End Sleep"
    }

    @ViewBuilder private var explanation: some View {
        if let night = correctionDraft?.context.linkedNight {
            Text("This wake is linked to the night started \(RecordingFormat.timestamp(night.date, calendar: calendar)). Correcting the wake also updates that night's end.")
                .accessibilityIdentifier("home.wake.linkedExplanation")
        } else if isCorrection {
            Text("Correct the morning wake time you observed.")
        } else {
            Text(association.map { "This also ends the night started \(RecordingFormat.timestamp($0.nightStart, calendar: calendar))." }
                 ?? "I’ll use this time to plan the first nap.")
        }
    }

    private func shortcut(_ title: LocalizedStringKey, time: Date, id: String) -> some View {
        let selected = calendar.isDate(selectedTime, equalTo: time, toGranularity: .minute)
        return Button {
            selection.wrappedValue = time
        } label: {
            (Text(title) + Text(" · ") + Text(time, style: .time))
                .homeFont(14, weight: .semibold, relativeTo: .subheadline)
                .foregroundStyle(selected ? HomeColor.accent : HomeColor.muted)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(selected ? HomeColor.inset : HomeColor.card, in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? HomeColor.ribbon : HomeColor.line))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("home.wake.\(id)")
    }

    private var shortcuts: some View {
        TimelineView(.everyMinute) { context in
            if calendar.isDate(selectedTime, inSameDayAs: context.date) {
                let layout = dynamicType >= .xxLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    if let usualWake, calendar.isDate(usualWake, inSameDayAs: context.date) {
                        shortcut("Usual", time: usualWake, id: "usual")
                            .disabled(usualWake > context.date)
                            .opacity(usualWake > context.date ? 0.5 : 1)
                    }
                    shortcut("Now", time: RecordingEndpointSelection.minute(context.date, calendar: calendar), id: "now")
                }
                .frame(maxWidth: dynamicType >= .xxLarge ? .infinity : 312)
            }
        }
    }

    var body: some View {
        NavigationStack {
            RecordingScreen(title: isCorrection ? "Edit Morning Wake" : association == nil ? "Morning wake" : "Morning Wake",
                            saveTitle: saveTitle, saveEnabled: true, onCancel: {
                                if correctionDraft?.pendingTime != nil { confirmAbandonCorrection = true }
                                else { cancel() }
                            }, onSave: {
                                if draft?.needsTimeConfirmation == true && !requiresExplicitCancellation {
                                    confirmSuggestedTime = true
                                } else {
                                    save()
                                }
                            }, spacing: 16, identifierPrefix: "home.wake", usesHorizon: true) {
                RecordingMomentCard(prompt: association == nil ? .wake : .confirmMorning, timeLabel: "Wake-up time",
                                    selection: selection, expanded: $showsTimeWheel, calendar: calendar,
                                    identifier: "home.wake",
                                    fixedDay: correctionDraft?.context.day,
                                    editingDisabled: correctionDraft?.pendingTime != nil) {
                    explanation
                    if let morning = correctionDraft?.context.day ?? association?.morning {
                        Text("Wake date \(RecordingFormat.date(morning, calendar: calendar))")
                            .accessibilityIdentifier("home.wake.date")
                    }
                } details: {
                    if isCorrection {
                        Text(RecordingFormat.timestamp(selectedTime, calendar: calendar))
                            .homeFont(13, weight: .medium, relativeTo: .footnote)
                            .foregroundStyle(HomeColor.muted)
                            .accessibilityIdentifier("home.wake.selection")
                        if correctionDraft?.pendingTime != nil {
                            Text("This correction has not finished. Retry the same time to complete it.")
                                .font(.footnote)
                                .foregroundStyle(ObservationStatusColor.caution)
                                .accessibilityIdentifier("home.wake.pending")
                        }
                    } else {
                        shortcuts
                    }
                }
            }
        }
        .confirmationDialog("Confirm observed wake time", isPresented: $confirmSuggestedTime, titleVisibility: .visible) {
            Button("Confirm and Save") { save() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Save this time only if you observed your baby wake at \(RecordingFormat.timestamp(selectedTime, calendar: calendar)).")
        }
        .confirmationDialog("Update wake and night end?", isPresented: $confirmPairedCorrection, titleVisibility: .visible) {
            Button("Update both") {
                guard let proposed = proposedCorrectionTime, proposed == correctionSelection,
                      let confirmation = correctionDraft?.confirmUpdateBoth(at: proposed) else {
                    saveFailureMessage = "This correction changed. Reopen the morning wake and confirm it again."
                    saveFailed = true
                    return
                }
                pairedConfirmation = confirmation
                save()
            }
            .accessibilityIdentifier("home.wake.updateBoth")
            Button("Cancel", role: .cancel) { proposedCorrectionTime = nil }
                .accessibilityIdentifier("home.wake.updateBoth.cancel")
        } message: {
            if let night = correctionDraft?.context.linkedNight, let proposed = proposedCorrectionTime {
                Text("This wake is linked to the night that started on \(RecordingFormat.date(night.date, calendar: calendar)). Update the wake time and that night's end to \(RecordingFormat.timestamp(proposed, calendar: calendar))?")
            }
        }
        .confirmationDialog("Leave unfinished correction?", isPresented: $confirmAbandonCorrection, titleVisibility: .visible) {
            Button("Leave editor", role: .destructive, action: cancel)
            Button("Keep editing", role: .cancel) { }
        } message: {
            Text("Saving has not finished. Leaving does not undo any changes already saved. These records may still need recovery.")
        }
        .alert(cancellationFailed ? "Could not cancel wake time" : "Could not save wake time", isPresented: $saveFailed) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(LocalizedStringKey(cancellationFailed
                 ? "Cancellation could not be saved. Your entry is still open; try Cancel again."
                 : saveFailureMessage ?? "Saving did not finish. Review your wake time and try again."))
        }
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
        .tint(HomeColor.accent)
        .presentationDetents(dynamicType >= .xxLarge || isCorrection || showsTimeWheel
                             ? [.large] : [.height(610), .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(requiresExplicitCancellation)
        .onDisappear { _ = abandon() }
    }

    private func save() {
        cancellationFailed = false
        if let correctionDraft, let onCorrectionSave {
            let outcome = onCorrectionSave(correctionDraft, correctionSelection, pairedConfirmation)
            if outcome.succeeded {
                dismiss()
            } else if outcome == .requiresConfirmation {
                pairedConfirmation = nil
                proposedCorrectionTime = correctionSelection
                confirmPairedCorrection = true
            } else {
                if correctionDraft.pendingTime == nil { pairedConfirmation = nil }
                saveFailureMessage = outcome.message
                saveFailed = true
            }
            return
        }
        guard let draft, let onSave else { return }
        let operation = association.map(HomeWakeOperation.associated) ?? .independent
        if draft.submit(save: { date, capture in
            saveFailureMessage = onSave(date, capture, operation, calendar)
            return saveFailureMessage == nil
        }) { dismiss() } else { saveFailed = true }
    }

    private func abandon() -> Bool { correctionDraft?.abandon() ?? draft?.abandon() ?? true }

    private func cancel() {
        if abandon() { dismiss() }
        else { cancellationFailed = true; saveFailed = true }
    }
}
