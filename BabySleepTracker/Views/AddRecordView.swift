import SwiftUI

struct AddRecordView: View {
    let defaultDate: Date
    let editingRecord: SleepRecord?
    let reviewUnconfirmed: Bool
    private let napOnly: Bool
    private let isNewSleep: Bool
    private let recordingCalendar: Calendar?
    private var endUnconfirmed: Bool {
        (draft.isOngoing && (editingRecord?.isOngoing == true || editingRecord?.kind == .nightSleep)) ||
            (draft.requiresEndConfirmation && !draft.hasConfirmedEnd)
    }
    let onSave: (SleepRecord) -> Bool
    let onNightCompletion: ((SleepRecord, Bool) -> NightSleepCompletionResult)?
    let onBackfilledNight: ((SleepRecord, Bool) -> NightSleepCompletionResult)?

    @Environment(\.dismiss) private var dismiss
    @ObservedObject var vm: AddRecordViewModel
    @State private var draft: SleepRecordingDraft
    @State private var submission = RecordingSubmission()
    @State private var saveFailed = false
    @State private var offerSleepOnly = false
    @State private var completionMessage: String?
    @State private var cancellationFailed = false
    @State private var breakParent: SleepRecord?
    @State private var records: [SleepRecord] = []
    @State private var linkMorningWake = false
    @State private var clock: SettlingClock?
    @State private var clockGeneration = SecureDataStore.shared.generation
    @State private var manualMinutes = ""
    @State private var enteringMinutes = false

    private var canTimeLive: Bool {
        guard isNewSleep else { return false }
        if let window = draft.napWindow {
            return window.nextSleep == nil && window.calendar.isDateInToday(window.start)
        }
        return recordingCalendar == nil && !napOnly
    }
    private var timing: Bool { canTimeLive && clock != nil }
    private var validSettling: Bool {
        (!enteringMinutes || draft.settling != nil) && !(canTimeLive && clock != nil)
    }
    private var existingBreaks: [SleepRecord] {
        records.filter { $0.kind == .break && $0.parentNapID == editingRecord?.id }
    }

    init(defaultDate: Date, editingRecord: SleepRecord? = nil, vm: AddRecordViewModel,
         initialKind: SleepKind? = nil, endingOngoing: Bool = false, reviewUnconfirmed: Bool = false,
         napOnly: Bool = false,
         onNightCompletion: ((SleepRecord, Bool) -> NightSleepCompletionResult)? = nil,
         backfillCalendar: Calendar? = nil, onBackfilledNight: ((SleepRecord, Bool) -> NightSleepCompletionResult)? = nil,
         recordingCalendar: Calendar? = nil, napWindow: NapRecordingWindow? = nil,
         onSave: @escaping (SleepRecord) -> Bool) {
        self.defaultDate = defaultDate
        self.editingRecord = editingRecord
        self.reviewUnconfirmed = reviewUnconfirmed
        self.napOnly = napOnly
        self.recordingCalendar = recordingCalendar
        self.onSave = onSave
        self.onNightCompletion = onNightCompletion
        self.onBackfilledNight = onBackfilledNight
        self.vm = vm
        if napOnly { vm.kind = .dayNap }
        else if let editingRecord { vm.kind = editingRecord.kind }
        else if let initialKind { vm.kind = initialKind }
        // The source of a new nap changes its recording rules, not its presentation.
        isNewSleep = editingRecord == nil && backfillCalendar == nil
        var initialDraft = isNewSleep && !napOnly && napWindow == nil
            ? SleepRecordingDraft.newEntry(defaultDate: defaultDate, now: Date(), calendar: recordingCalendar ?? .current)
            : SleepRecordingDraft(defaultDate: defaultDate, editing: editingRecord,
                requiresNapTimeConfirmation: napOnly && editingRecord == nil, backfillCalendar: backfillCalendar,
                napWindow: napWindow)
        if endingOngoing {
            let initialEnd = napOnly ? editingRecord?.date ?? defaultDate : Date()
            initialDraft.prepareForEnding(at: initialEnd, calendar: !napOnly && editingRecord?.kind == .nightSleep ? .current : nil,
                                          requireConfirmation: napOnly || (reviewUnconfirmed && editingRecord?.kind == .nightSleep))
        }
        _draft = State(initialValue: initialDraft)
    }

    private var title: String {
        if draft.backfillCalendar != nil { return String(localized: "Record Night Sleep") }
        let action = editingRecord == nil ? "Add" : "Edit"
        return "\(action) \(vm.kind == .nightSleep ? "Night Sleep" : "Nap")"
    }

    private var saveTitle: String? {
        guard !timing else { return nil }
        if editingRecord != nil { return "Save Changes" }
        return vm.kind == .nightSleep ? "Save Night Sleep" : "Save Nap"
    }

    var body: some View {
        NavigationStack {
            RecordingScreen(title: timing ? "Settling" : title,
                            saveTitle: saveTitle,
                            saveEnabled: validSettling && !submission.isSubmitted && draft.isReadyToSubmit && draft.validationMessage(now: Date()) == nil,
                            onCancel: cancel, onSave: { save() }, spacing: 16, usesEntryCard: true,
                            cancelTitle: timing ? "Close" : (reviewUnconfirmed && !draft.requiresExplicitCancellation ? "Review later" : "Cancel")) {
                if let clock, timing {
                    liveTimer(clock)
                } else {
                    sleepForm
                }
            }
            .alert("Keep Morning Wake?", isPresented: $offerSleepOnly) {
                Button("Save Sleep Only") { save(keepingEarlierWake: true) }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text(completionMessage ?? "")
            }
            .alert(cancellationFailed ? "Could Not Cancel" : "Could Not Save", isPresented: $saveFailed) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(cancellationFailed
                     ? "Cancellation could not be saved. Your entry is still open; try Cancel again."
                     : completionMessage ?? "The sleep session may have changed or this interval is already recorded. Your changes are still here; review the record and try again.")
            }
            .onAppear {
                loadBreaks()
                if canTimeLive { clock = try? SettlingClock.read(SecureDataStore.shared) }
            }
            .onChange(of: draft.end) { _ in linkMorningWake = false }
            .onChange(of: draft.isOngoing) { _ in linkMorningWake = false }
            .onDisappear { if breakParent == nil { _ = draft.abandon() } }
            .interactiveDismissDisabled(draft.requiresExplicitCancellation)
            .onReceive(NotificationCenter.default.publisher(for: .sleepRecordsDidChange)) { _ in loadBreaks() }
            .fullScreenCover(item: $breakParent) { parent in
                AddBreakView(parent: parent, existingBreaks: existingBreaks, records: records, onSave: onSave)
            }
        }
        .tint(HomeColor.accent)
    }

    @ViewBuilder private var sleepForm: some View {
        if let window = draft.napWindow {
            let format = HomeDateFormat(calendar: window.calendar, locale: .current)
            let until = window.nextSleep.map(format.time) ?? String(localized: "now")
            Label("Awake time · \(format.time(window.start))–\(until)", systemImage: "sun.max")
                .recordingFont(14, weight: .semibold)
                .foregroundStyle(RecordingColor.ink)
                .accessibilityIdentifier("recording.awakeWindow")
        }
        if !napOnly && draft.completionCalendar == nil && draft.backfillCalendar == nil {
            SleepTypeSelector(selection: $vm.kind)
        }
        // Historical nights use the same card, with settling details after their time confirmation.
        VStack(spacing: 12) {
            let tracksOngoing = (isNewSleep && recordingCalendar == nil) || vm.kind == .nightSleep ||
                editingRecord?.isOngoing == true || draft.isOngoing
            let liveWindow = draft.napWindow.map { $0.nextSleep == nil && $0.calendar.isDateInToday($0.start) } ?? false
            if draft.completionCalendar == nil && draft.backfillCalendar == nil {
                settlingControls
            }
            RecordingIntervalCard(start: $draft.start, end: $draft.end,
                                  ongoing: (liveWindow || (!napOnly && tracksOngoing)) ? $draft.isOngoing : nil,
                                  entryKind: vm.kind,
                                  editingSleep: editingRecord != nil, endUnconfirmed: endUnconfirmed,
                                  lockedStartCalendar: draft.completionCalendar,
                                  recordingCalendar: draft.backfillCalendar ?? recordingCalendar,
                                  feedback: feedback, validation: validation,
                                  onEndSelection: { draft.applyEndSelection($0) })
            if draft.requiresNapTimeConfirmation {
                Button {
                    draft.confirmObservedNapTimes(now: Date())
                } label: {
                    Text(draft.hasConfirmedNapTimes ? "Nap times confirmed" :
                        (draft.isOngoing ? "Confirm observed start" : "Confirm observed start and end"))
                        .multilineTextAlignment(.center)
                        .frame(minHeight: 44)
                }
                .buttonStyle(HomeActionStyle(borderColor: HomeColor.accent))
                .disabled(draft.hasConfirmedNapTimes || draft.validationMessage(now: Date()) != nil)
                .accessibilityIdentifier("recording.napTimes.confirm")
            }
            if draft.requiresEndConfirmation && !draft.isOngoing {
                Button(draft.hasConfirmedEnd ? "Observed end confirmed" : "Confirm observed end") {
                    draft.confirmObservedEnd(now: Date())
                }
                .buttonStyle(HomeActionStyle(borderColor: draft.hasConfirmedEnd ? HomeColor.line : HomeColor.accent))
                .disabled(draft.hasConfirmedEnd || draft.validationMessage(now: Date()) != nil)
                .accessibilityIdentifier("recording.end.confirm")
            }
            if draft.backfillCalendar != nil {
                if !draft.isOngoing {
                    RecordingSwitchRow(title: "This night ended at morning wake", art: .morningWake,
                                       isOn: $linkMorningWake, identifier: "recording.backfill.linkWake",
                                       hint: EmptyView())
                }
                Button {
                    draft.confirmBackfilledNightTimes(now: Date())
                } label: {
                    Text(draft.hasConfirmedBackfillTimes ? "Observed times confirmed" :
                        (draft.isOngoing ? "Confirm observed start" : "Confirm observed start and end"))
                }
                .buttonStyle(HomeActionStyle(borderColor: draft.hasConfirmedBackfillTimes ? HomeColor.line : HomeColor.accent))
                .disabled(draft.hasConfirmedBackfillTimes || draft.validationMessage(now: Date()) != nil)
                .accessibilityIdentifier("recording.backfill.confirm")
                settlingControls
            }
            if let message = draft.validationMessage(now: Date()) {
                RecordingValidation(message: message)
            }
        }
        if let parent = editingRecord {
            let calendar = draft.completionCalendar ?? recordingCalendar ?? .current
            let changed = draft.start != parent.date || draft.isOngoing != parent.isOngoing ||
                (!draft.isOngoing && draft.end != parent.observedEnd)
            EditSleepBreakCard(session: SavedSleepSession(parent: parent, records: records, now: Date(), calendar: calendar),
                               timesChanged: draft.completionCalendar == nil && changed,
                               format: HomeDateFormat(calendar: calendar, locale: .current)) {
                breakParent = parent
            }
        }
    }

    private func liveTimer(_ clock: SettlingClock) -> some View {
        VStack(spacing: 12) {
            Label(clock.kind.title, systemImage: clock.kind == .dayNap ? "sun.max.fill" : "moon.stars.fill")
                .font(.subheadline.bold()).foregroundStyle(HomeColor.accent)
            Text(clock.started, style: .timer)
                .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                .monospacedDigit().foregroundStyle(HomeColor.heading)
                .multilineTextAlignment(.center)
            Text("Started \(clock.started.formatted(date: .abbreviated, time: .shortened))")
                .font(.footnote).foregroundStyle(HomeColor.muted)
            if napOnly && clock.kind != .dayNap {
                Text("Open Add to resume the night timer.").font(.subheadline)
            } else {
                Button("Baby fell asleep") {
                    var next = draft
                    guard next.fellAsleep(started: clock.started, at: Date()) else {
                        completionMessage = "Check the clock and awake window, or enter the minutes manually."
                        saveFailed = true
                        return
                    }
                    if changeClock(nil) {
                        vm.kind = clock.kind
                        draft = next
                    }
                }
                .buttonStyle(HomeActionStyle(primary: true, minHeight: 50))
                .accessibilityIdentifier("settling.asleep")
                Button("End without sleep") { endAwake(clock, reason: nil) }
                    .buttonStyle(HomeActionStyle())
                    .accessibilityIdentifier("settling.endAwake")
                AttemptReasonMenu(selected: nil, endsTimer: true) { reason in
                    endAwake(clock, reason: reason)
                }
                .padding(.horizontal, 12)
                .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 16))
            }
            Text("Close to keep timing. Return through Add. You can add a reason later in History.")
                .font(.footnote).foregroundStyle(HomeColor.muted).multilineTextAlignment(.center)
            Button("Discard timer", role: .destructive) { _ = changeClock(nil) }
                .font(.footnote).frame(minHeight: 44)
        }
        .padding(18)
        .modifier(HomeCardSurface())
    }

    private func endAwake(_ clock: SettlingClock, reason: AwakeAttempt.Reason?) {
        let now = Date()
        let item = AwakeAttempt(kind: clock.kind, start: clock.started, end: now, reason: reason)
        do {
            try item.save(stopping: clock, now: now, store: .shared, generation: clockGeneration)
            self.clock = nil
            dismiss()
        } catch {
            completionMessage = "I couldn’t save this attempt. Check for overlapping sleep or another attempt in History. The timer hasn’t been discarded."
            saveFailed = true
        }
    }

    private var settlingControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Time to fall asleep · Optional", systemImage: "timer").font(.subheadline.bold())
            if enteringMinutes {
                TextField("Minutes, including 0", text: $manualMinutes)
                    .keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("settling.minutes")
                    .onChange(of: manualMinutes) { value in
                        if let minutes = Int(value), minutes >= 0, minutes <= Int(Int32.max) {
                            draft.settling = .manual(minutes: minutes)
                        } else { draft.settling = nil }
                    }
                if draft.settling == nil { Text("Enter whole minutes or skip this field.").font(.footnote) }
                Button("Skip this field") { clearSettling() }
            } else if let value = draft.settling {
                if let minutes = value.minutes(before: draft.start) {
                    Text("Time to fall asleep: \(minutes) min").monospacedDigit()
                }
                Button("Edit minutes") {
                    manualMinutes = value.minutes(before: draft.start).map(String.init) ?? ""
                    enteringMinutes = true
                }
                Button("Remove time", role: .destructive) { clearSettling() }
            } else {
                if canTimeLive {
                    Button("Start settling") {
                        _ = changeClock(.init(kind: vm.kind, started: Date()))
                    }
                    .buttonStyle(HomeActionStyle())
                    .accessibilityIdentifier("settling.start")
                }
                Button("Enter minutes") { enteringMinutes = true }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("settling.manual")
            }
        }
        .buttonStyle(.borderless)
        .tint(HomeColor.accent)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 16))
    }

    private func clearSettling() {
        enteringMinutes = false
        manualMinutes = ""
        draft.settling = nil
    }

    private func changeClock(_ next: SettlingClock?) -> Bool {
        do {
            try SettlingClock.replace(clock, with: next, store: .shared, generation: clockGeneration)
            clock = next
            return true
        } catch {
            completionMessage = "I couldn’t update the timer. Reopen the sleep form to check its status."
            saveFailed = true
            return false
        }
    }

    private func preview(start: Date, end: Date) -> SleepRecordingDraft {
        var preview = draft
        preview.start = start
        preview.end = end
        return preview
    }

    private func feedback(start: Date, end: Date) -> String {
        if draft.isOngoing && endUnconfirmed { return "End unconfirmed" }
        if draft.requiresEndConfirmation && (!draft.hasConfirmedEnd || end != draft.end) {
            return "Choose the observed sleep end"
        }
        let minutes = max(0, Int((draft.isOngoing ? Date() : end).timeIntervalSince(start) / 60))
        return "\(draft.isOngoing ? "Elapsed so far" : "Duration"): \(TimeFormat.minutes(minutes))"
    }

    private func validation(start: Date, end: Date) -> String? {
        preview(start: start, end: end).validationMessage(now: Date())
    }

    private func save(keepingEarlierWake: Bool = false) {
        cancellationFailed = false
        let now = Date()
        let kind = napOnly ? SleepKind.dayNap : (draft.completionCalendar == nil ? vm.kind : (editingRecord?.kind ?? vm.kind))
        if let original = editingRecord, original.isOngoing, draft.isOngoing,
           original.kind == kind, original.date == draft.start, original.settling == draft.settling {
            if draft.requiresExplicitCancellation {
                completionMessage = "Retry or cancel the pending end submission before confirming Still Sleeping."
                saveFailed = true
            } else if RecordingSubmission.confirmStillSleeping(SleepRecordVersion(original), now: now,
                                                               persistence: SleepRecordPersistence()) {
                dismiss()
            } else {
                completionMessage = "This sleep record changed. Reopen it to review its current status."
                saveFailed = true
            }
            return
        }
        submission.submit(draft: draft, kind: kind, editing: editingRecord, now: now, save: { record in
            var backfillResult: NightSleepCompletionResult?
            let saveObservation: (SleepRecord) -> Bool = { observed in
                guard let onBackfilledNight else { return onSave(observed) }
                let result = onBackfilledNight(observed, linkMorningWake && !observed.isOngoing)
                backfillResult = result
                return result.succeeded
            }
            let persistence = SleepRecordPersistence()
            let prior = record.isOngoing ? persistence.load()?.first { $0.id == record.id } : nil
            let canConfirm = prior.map { SleepRecordVersion($0) == editingRecord.map(SleepRecordVersion.init) } ?? (editingRecord == nil)
            var earlierWake = false
            let complete: ((SleepRecord) -> NightSleepCompletionResult)? = onNightCompletion.map { action in
                { sleep in
                    let outcome = action(sleep, keepingEarlierWake)
                    earlierWake = outcome.state == .earlierWake
                    return outcome
                }
            }
            let result = RecordingSubmission.saveHomeRecord(record, now: now, onSave: saveObservation,
                onNightCompletion: complete, confirmation: { saved in
                    guard canConfirm, let stored = persistence.load()?.first(where: { $0.id == saved.id }),
                          ObservationProvenance.sleepIdentity(stored) == ObservationProvenance.sleepIdentity(saved) else { return nil }
                    if let prior, ObservationProvenance.sleepIdentity(prior) == ObservationProvenance.sleepIdentity(stored),
                       prior.persistedRevision != stored.persistedRevision { return nil }
                    return StillSleepingConfirmation(record: stored, date: now, instant: ContinuousClock.now)
                })
            completionMessage = backfillResult?.message ?? result.message
            offerSleepOnly = earlierWake
            saveFailed = !result.succeeded && !earlierWake
            return result.succeeded
        }, dismiss: { dismiss() })
    }
    private func cancel() {
        if draft.abandon() { dismiss() } else { cancellationFailed = true; saveFailed = true }
    }

    private func loadBreaks() {
        records = SleepRecordPersistence().load() ?? []
    }
}

private struct SleepRecordingFeedback: View {
    let draft: SleepRecordingDraft
    let kind: SleepKind
    @Environment(\.dynamicTypeSize) private var dynamicType

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let end = draft.isOngoing ? context.date : draft.end
            let minutes = max(0, Int(end.timeIntervalSince(draft.start) / 60))
            VStack(alignment: .leading, spacing: 12) {
                Group {
                    if dynamicType.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 10) { durationLabel; value(minutes) }
                    } else {
                        HStack(spacing: 12) { durationLabel; Spacer(minLength: 0); value(minutes) }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 16).fill(RecordingColor.inset))
            }
            .padding(10)
            .background(RecordingSurface())
        }
    }

    private var durationLabel: some View {
        HStack(spacing: 12) {
            Image(systemName: "clock")
                .recordingFont(20, weight: .medium)
                .frame(width: 28, height: 28)
                .background(Circle().fill(RecordingColor.accent.opacity(0.06)))
                .accessibilityHidden(true)
            Text(draft.isOngoing ? "Elapsed so far" : (kind == .nightSleep ? "Sleep duration" : "Nap duration"))
                .recordingFont(14)
        }
        .foregroundStyle(RecordingColor.accent)
    }

    private func value(_ minutes: Int) -> some View {
        Text(RecordingFormat.duration(minutes))
            .recordingFont(22, weight: .semibold, rounded: true)
            .foregroundStyle(RecordingColor.accent)
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("recording.duration")
    }
}

private struct EditSleepBreakCard: View {
    let session: SavedSleepSession
    let timesChanged: Bool
    let format: HomeDateFormat
    let add: () -> Void
    @Environment(\.dynamicTypeSize) private var type

    private var savedNet: String? {
        guard session.end != nil else { return nil }
        return session.net.map { "Saved net sleep: \(RecordingFormat.duration($0))" } ?? "Saved net sleep unknown"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: add) {
                HStack(spacing: 10) {
                    HomeArt.morningWake.image(size: 39)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Add Awake Break").homeFont(16, weight: .semibold).foregroundStyle(HomeColor.heading)
                        if let savedNet {
                            Text(savedNet)
                                .homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
                                .accessibilityIdentifier("recording.netSleep")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "plus").homeFont(15, weight: .semibold)
                        .foregroundStyle(HomeColor.warm).frame(width: 32, height: 32)
                        .background(HomeColor.card, in: Circle()).accessibilityHidden(true)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add Awake Break")
            .accessibilityValue(savedNet ?? "")
            .accessibilityIdentifier("recording.addBreak")
            if timesChanged {
                Text("Breaks are added to the saved session. Save time changes first to use the new times.")
                    .homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
            }
            ForEach(session.breaks) { pause in
                Divider()
                let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                             : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    let end = pause.completedEnd(at: session.now)
                    let sameDay = end.map { format.calendar.isDate(pause.date, inSameDayAs: $0) } ?? false
                    let start = sameDay ? format.time(pause.date) : format.end(pause.date, after: session.parent.date)
                    Text(start + " – " + (end.map { format.end($0, after: session.parent.date) } ?? "—"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(end.map { TimeFormat.minutes(Int($0.timeIntervalSince(pause.date) / 60)) + " awake" }
                         ?? "End unconfirmed")
                        .foregroundStyle(HomeColor.warm)
                }
                .homeFont(14, weight: .medium).monospacedDigit().foregroundStyle(HomeColor.heading)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("recording.break.saved.\(pause.id)")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .background(HomeColor.coach, in: RoundedRectangle(cornerRadius: 21))
        .overlay { RoundedRectangle(cornerRadius: 21).strokeBorder(HomeColor.coachLine).allowsHitTesting(false) }
    }
}
