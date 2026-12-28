import Combine
import SwiftUI

enum AddMode {
    case sleep
    case `break`
}

struct DayDetailView: View {
    @State var day: Date
    @State var records: [SleepRecord]

    let onDelete: (_ ids: Set<UUID>) -> Void
    let onRecordUpsert: (SleepRecord) -> Bool
    let onBreakSaved: (_ newBreak: SleepRecord) -> Bool
    let onWakeCorrectionSave: (MorningWakeCorrectionDraft, Date, MorningWakeCorrectionConfirmation?) -> MorningWakeCorrectionOutcome
    @Binding private var planUpdate: HomePlanUpdate?
    private let retryRefresh: () -> Void
    private let onHistoricalWakeSaved: ((LearningEvidenceSnapshot, Date) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var showHistoricalWake = false
    @State private var wakeCorrection: WakeCorrectionDestination?
    @State private var wakeCorrectionUnavailable = false
    @State private var showAddMenu = false
    @State private var showingDaytimeReview = false
    @State private var recordingSheet: RecordingSheet?
    @State private var contextNap: SleepRecord?
    @State private var showNapActions = false
    @StateObject private var orchestrator = SleepCoachOrchestrator.shared
    @State private var cal: Calendar
    @State private var now = DayDetailView.referenceNow
    @State private var coach: HomeCoachDestination?
    @AccessibilityFocusState private var coachFocused: Bool

    init(day: Date, records: [SleepRecord], onDelete: @escaping (Set<UUID>) -> Void,
         onRecordUpsert: @escaping (SleepRecord) -> Bool, onBreakSaved: @escaping (SleepRecord) -> Bool,
         onWakeCorrectionSave: @escaping (MorningWakeCorrectionDraft, Date, MorningWakeCorrectionConfirmation?) -> MorningWakeCorrectionOutcome,
         calendar: Calendar = .current, planUpdate: Binding<HomePlanUpdate?> = .constant(nil),
         retryRefresh: @escaping () -> Void = {}, onHistoricalWakeSaved: ((LearningEvidenceSnapshot, Date) -> Void)? = nil) {
        _day = State(initialValue: day)
        _records = State(initialValue: records)
        _cal = State(initialValue: calendar)
        _planUpdate = planUpdate
        self.onDelete = onDelete
        self.onRecordUpsert = onRecordUpsert
        self.onBreakSaved = onBreakSaved
        self.onWakeCorrectionSave = onWakeCorrectionSave
        self.retryRefresh = retryRefresh
        self.onHistoricalWakeSaved = onHistoricalWakeSaved
    }

    private struct WakeCorrectionDestination: Identifiable {
        let id = UUID()
        let draft: MorningWakeCorrectionDraft

        init(context: MorningWakeCorrectionContext) {
            draft = MorningWakeCorrectionDraft(context: context)
        }
    }

    private static var referenceNow: Date {
        #if DEBUG && targetEnvironment(simulator)
        if let fixtureNow = TodayPlanUITestFixture.morningWakeCorrectionNow { return fixtureNow }
        #endif
        return Date()
    }

    private var isToday: Bool { cal.isDate(day, inSameDayAs: now) }
    private var isHistorical: Bool { cal.startOfDay(for: day) < cal.startOfDay(for: now) }

    var body: some View {
        let snapshot = TrustedObservationAdapter(defaults: SecureDataStore.shared)
            .snapshot(includeDaytime: false, calendar: cal)
        let observations = DayDetailObservationProjection(snapshot: snapshot)
        let accounting = SleepAccounting(records: snapshot.sleeps.map(\.record), now: now, calendar: cal)
        let displayed = snapshot.storageIsReadable ? displayedRecords(accounting) : []
        let breaks = displayed.filter { $0.kind == .break }
        let sleeps = displayed.filter { $0.kind != .break }
        let canShowUpdate = recordingSheet == nil && wakeCorrection == nil && !showHistoricalWake &&
            !showingDaytimeReview && coach == nil
        let visibleUpdate = canShowUpdate && planUpdate?.surface == .dayDetail ? planUpdate : nil
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    dayOverview(accounting: accounting, observations: observations)
                    sleepRecords(sleeps, breaks: breaks, accounting: accounting, observations: observations)
                    planningSuggestions(hasNight: (snapshot.storageIsReadable ? sleeps : records)
                        .contains { $0.kind == .nightSleep })
                    daytimeReviewLink
                    PlanHistoryCard(day: day, calendar: cal).id(day)
                    HomeCoachInvitation(title: String(localized: "Coach for this day"),
                                        subtitle: String(localized: "\(day.formatted(fullDate)) · Whole day")) {
                        coach = HomeCoachDestination(request: coachRequest(day: day, calendar: cal),
                            title: String(localized: "About this day"), subtitle: day.formatted(fullDate))
                    }
                    .accessibilityFocused($coachFocused)
                    .accessibilityIdentifier("history.day.coach")
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .accessibilityIdentifier("history.day.scroll")
            .foregroundStyle(HomeColor.heading)
            .background(HomeColor.stage.ignoresSafeArea())
            .toolbarBackground(HomeColor.stage, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .navigationTitle("Day detail")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") { dismiss() }
                        .disabled(visibleUpdate != nil)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showAddMenu = true } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add")
                    .accessibilityIdentifier("history.day.add")
                    .disabled(visibleUpdate != nil)
                }
            }
            .confirmationDialog("Add", isPresented: $showAddMenu, titleVisibility: .hidden) {
                Button("Add Nap") { recordingSheet = .sleep(editing: nil, date: isToday ? Self.referenceNow : day) }
                if isToday {
                    Button("Record Historical Morning Wake") { showHistoricalWake = true }
                        .accessibilityIdentifier("history.wake.open")
                }
                Button("Cancel", role: .cancel) { }
            }
            .confirmationDialog(
                contextNap.map { $0.kind == .nightSleep ? "Night Sleep" : "Nap" } ?? "",
                isPresented: $showNapActions,
                titleVisibility: .visible
            ) {
                Button("Edit") {
                    if let nap = contextNap { recordingSheet = .sleep(editing: nap, date: nap.date) }
                }
                Button("Add Awake Break") {
                    if let parent = contextNap { recordingSheet = .awakeBreak(parent) }
                }
                Button("Delete", role: .destructive) {
                    if let nap = contextNap { onDelete([nap.id]) }
                }
                Button("Cancel", role: .cancel) { contextNap = nil }
            }
            .sheet(isPresented: $showHistoricalWake, onDismiss: refreshPresentation) {
                let initialDay = isToday ? cal.date(byAdding: .day, value: -1, to: day) ?? day : day
                HistoricalWakeEditor(day: initialDay, calendar: cal, onAcceptedSave: onHistoricalWakeSaved) { savedDay, calendar in
                    day = savedDay
                    cal = calendar
                    now = Date()
                    records = SleepAccounting(records: SleepRecordPersistence().load() ?? [],
                                              now: now, calendar: calendar).records(on: savedDay)
                }
            }
            .sheet(item: $wakeCorrection, onDismiss: refreshPresentation) { destination in
                // The item owns the opening baseline. Observation notifications may
                // refresh this day, but cannot replace an active editor's retry state.
                WakeTimeEditorView(correction: destination.draft, onSave: onWakeCorrectionSave)
            }
            .homeCoachSheet(item: $coach, orchestrator: orchestrator, onDismiss: { coachFocused = true }) { key in
                coachRequest(day: key.day, calendar: key.calendar)
            }
            .alert("Could not open morning wake", isPresented: $wakeCorrectionUnavailable) {
                Button("OK", role: .cancel) { }
            } message: {
                Text("This wake's current records or sleep relationship could not be verified. Reopen Day detail and try again after any pending sleep entry finishes.")
            }
            .fullScreenCover(item: $recordingSheet, onDismiss: refreshPresentation) { destination in
                switch destination {
                case .sleep(let editing, let date):
                    AddRecordView(defaultDate: date, editingRecord: editing,
                                  vm: AddRecordViewModel(), recordingCalendar: editing == nil && !isToday ? cal : nil,
                                  onSave: onRecordUpsert)
                case .awakeBreak(let parent):
                    AddBreakView(parent: parent,
                                 existingBreaks: breaks.filter { $0.parentNapID == parent.id },
                                 records: accounting.records,
                                 onSave: onBreakSaved)
                }
            }
            .onAppear(perform: refreshPresentation)
            .onChange(of: day) { _ in
                coach = nil
                refreshPresentation()
            }
            .onReceive(observationChanges) { _ in
                refreshPresentation()
                if let coach,
                   coachRequest(day: coach.request.key.day, calendar: coach.request.key.calendar).key != coach.request.key {
                    self.coach = nil
                }
            }
        }
        .tint(HomeColor.accent)
        .homePlanUpdate(visibleUpdate, onDismiss: { planUpdate = nil }, onRetry: retryRefresh)
        .interactiveDismissDisabled(visibleUpdate != nil)
    }

    private var observationChanges: some Publisher<Notification, Never> {
        let names: [Notification.Name] = [.observationProvenanceDidChange, .sleepRecordsDidChange, .dailyWakeRecordsDidChange,
                                         .secureDataStoreDidChange, .NSSystemTimeZoneDidChange, .NSCalendarDayChanged,
                                         UIApplication.significantTimeChangeNotification, UIApplication.didBecomeActiveNotification]
        return Publishers.MergeMany(names.map { NotificationCenter.default.publisher(for: $0) })
            .receive(on: RunLoop.main)
    }

    private func refreshPresentation() { now = Self.referenceNow }

    private func coachRequest(day: Date, calendar: Calendar) -> ScopedSleepGuidance.Request {
        let store = SecureDataStore.shared
        let snapshot = TrustedObservationAdapter(defaults: store).snapshot(calendar: calendar)
        let evaluation = SleepEvaluation(now: Self.referenceNow, calendar: calendar, routine: .load(defaults: store))
        let context = HomePlanPresentation(evidence: snapshot, evaluation: evaluation, selectedDay: day)
        return .init(plan: context, evidence: snapshot, profile: .init(store))
    }

    private func openWakeCorrection() {
        let openedAt = Self.referenceNow
        guard let wakes = DailyWakeRecordPersistence().load(),
              let wake = DailyWakeRecord.uniqueObservation(in: wakes, on: day, at: openedAt, calendar: cal),
              let context = MorningWakeCorrectionContext.load(wakeID: wake.id, at: openedAt, calendar: cal)
        else {
            wakeCorrectionUnavailable = true
            return
        }
        if isHistorical && !context.requiresPairedConfirmation {
            // Keep the historical standalone recording flow and its saved-day return.
            // A missing/unreadable relationship never enters this fallback.
            showHistoricalWake = true
        } else {
            wakeCorrection = WakeCorrectionDestination(context: context)
        }
    }

    private func displayedRecords(_ accounting: SleepAccounting) -> [SleepRecord] {
        let selected = accounting.records(on: day)
        // Keep a carried ongoing night only when it was supplied by the caller.
        let carriedIDs = Set(records.filter {
            $0.kind == .nightSleep && $0.isOngoing && !cal.isDate($0.date, inSameDayAs: day)
        }.map(\.id))
        let carried = accounting.records.filter {
            carriedIDs.contains($0.id) && $0.kind == .nightSleep && $0.isOngoing &&
                !cal.isDate($0.date, inSameDayAs: day)
        }.sorted { $0.date < $1.date }.first
        let nights = (selected.filter { $0.kind == .nightSleep } + [carried].compactMap { $0 })
            .sorted { $0.date < $1.date }
        let parents = (selected.filter { $0.kind == .dayNap } + Array(nights.prefix(1)))
            .sorted { $0.date < $1.date }
        let parentIDs = Set(parents.map(\.id))
        return parents + accounting.records.filter { record in
            record.kind == .break && record.parentNapID.map(parentIDs.contains) == true
        }.sorted { $0.date < $1.date }
    }

    private var dateFormat: Date.FormatStyle {
        .init(date: .omitted, time: .omitted, locale: .current, calendar: cal, timeZone: cal.timeZone)
    }
    private var shortDate: Date.FormatStyle { dateFormat.day().month(.abbreviated) }
    private var fullDate: Date.FormatStyle { shortDate.weekday(.abbreviated).year() }
    private var timeFormat: Date.FormatStyle { dateFormat.hour().minute() }

    private func dayOverview(accounting: SleepAccounting, observations: DayDetailObservationProjection) -> some View {
        let readable = observations.snapshot.storageIsReadable
        let subtotal = accounting.completedSubtotal(on: day)
        let selected = readable ? accounting.records(on: day) : []
        return HistoryCard(hero: true) {
            let layout = dynamicType >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                dateHeader
                if readable && subtotal.isIncomplete && subtotal.unavailableReason != .missing {
                    Label("Incomplete", systemImage: "clock")
                        .homeFont(12, weight: .semibold, relativeTo: .caption)
                        .foregroundStyle(HomeColor.warm)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(HomeColor.breakTile, in: Capsule())
                        .accessibilityHidden(true)
                }
            }
            DaySleepMetrics(subtotal: subtotal, readable: readable, records: selected)
            Divider()
            morningWake(observations.wake(on: day, at: now, calendar: cal))
        }
    }

    private var dateHeader: some View {
        HStack(spacing: 9) {
            HomeArt.overview.image(size: 46)
            VStack(alignment: .leading, spacing: 3) {
                Group {
                    if isToday {
                        Text("Today · \(day.formatted(shortDate))")
                            .accessibilityLabel(Text("Today, \(day.formatted(fullDate))"))
                    } else {
                        Text(day, format: fullDate)
                            .accessibilityLabel(Text(day.formatted(fullDate)))
                    }
                }
                .homeFont(19, weight: .semibold, relativeTo: .title3)
                .foregroundStyle(HomeColor.heading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("history.day.date")
                Text("Sleep Day · \(day.formatted(dateFormat.timeZone(.localizedGMT(.short))))")
                    .homeFont(12, relativeTo: .caption).foregroundStyle(HomeColor.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func morningWake(_ wake: DayDetailObservationProjection.Wake) -> some View {
        let layout = dynamicType.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return layout {
            if !dynamicType.isAccessibilitySize {
                HomeArt.morningWake.image(size: 44)
            }
            VStack(alignment: .leading, spacing: 4) {
                if dynamicType.isAccessibilitySize {
                    Label("Morning wake", systemImage: "sun.max")
                        .homeFont(13, relativeTo: .footnote)
                        .foregroundStyle(HomeColor.muted)
                } else {
                    Text("Morning wake").homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
                }
                wakeDescription(wake)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(wake == .ambiguous ? "history.day.wake.ambiguous" : "history.day.wake")

            if isToday || isHistorical {
                switch wake {
                case .recorded:
                    Button(action: openWakeCorrection) {
                        DetailEditLabel()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(HomeColor.accent)
                    .accessibilityLabel(Text("Edit morning wake, \(day.formatted(fullDate))"))
                    .accessibilityIdentifier(isHistorical ? "history.wake.review" : "history.wake.edit")
                case .missing:
                    if isHistorical {
                        historicalWakeButton("Record", icon: "plus", spokenLabel: "Record morning wake")
                    }
                case .ambiguous, .unavailable:
                    if isHistorical {
                        historicalWakeButton("Review", icon: "exclamationmark.circle", spokenLabel: "Review morning wakes")
                    }
                }
            }
        }
        .frame(minHeight: 48)
    }

    @ViewBuilder
    private func wakeDescription(_ wake: DayDetailObservationProjection.Wake) -> some View {
        switch wake {
        case .recorded(let time, let verified):
            let value = Text(time, format: timeFormat).homeFont(20, weight: .semibold, relativeTo: .title3).monospacedDigit()
            let status = Group {
                if verified { verifiedObservation }
                else { Text("Recorded").homeFont(12, relativeTo: .caption).foregroundStyle(HomeColor.muted) }
            }
            if dynamicType.isAccessibilitySize {
                value
                status
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 9) { value; status }
                    VStack(alignment: .leading, spacing: 4) { value; status }
                }
            }
        case .missing:
            Text("No wake recorded").homeFont(17, weight: .semibold, relativeTo: .headline)
            if isToday {
                Text("Add today's wake-up time for better predictions")
                    .homeFont(13, relativeTo: .footnote)
                    .foregroundStyle(HomeColor.muted)
            } else if isHistorical {
                Text("Add the wake time you observed.").homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
            }
        case .ambiguous:
            Text("Conflicting morning wakes").homeFont(17, weight: .semibold, relativeTo: .headline).foregroundStyle(HomeColor.warm)
            Text("Multiple wakes are recorded for this date. Resolve the duplicates before confirming a morning wake.")
                .homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
        case .unavailable:
            Text("Morning wake unavailable").homeFont(17, weight: .semibold, relativeTo: .headline)
            Text("Saved observations could not be opened.").homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
        }
    }

    private func historicalWakeButton(_ title: LocalizedStringKey, icon: String, spokenLabel: LocalizedStringKey) -> some View {
        Button { showHistoricalWake = true } label: {
            Label(title, systemImage: icon)
                .homeFont(14, relativeTo: .subheadline)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(HomeColor.accent)
        .accessibilityLabel(Text(spokenLabel))
        .accessibilityHint(Text(day, format: fullDate))
        .accessibilityIdentifier("history.wake.review")
    }

    private func sleepRecords(_ sleeps: [SleepRecord], breaks: [SleepRecord], accounting: SleepAccounting,
                              observations: DayDetailObservationProjection) -> some View {
        let naps = sleeps.filter { $0.kind == .dayNap }
        let heading = Text("Sleep records").homeFont(18, weight: .semibold, relativeTo: .headline).accessibilityAddTraits(.isHeader)
        return VStack(alignment: .leading, spacing: 8) {
            if !sleeps.isEmpty {
                let count = Text(sleeps.count == 1 ? "1 record" : "\(sleeps.count) records")
                    .homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
                if dynamicType.isAccessibilitySize {
                    heading
                    count
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline) { heading; Spacer(); count }
                        VStack(alignment: .leading, spacing: 4) { heading; count }
                    }
                }
            } else {
                heading
            }
            if sleeps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    if observations.snapshot.storageIsReadable {
                        Text("No sleep records").homeFont(17, weight: .semibold, relativeTo: .headline)
                        Text("Use + to add a sleep record.").homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
                    } else {
                        Text("Sleep records unavailable").homeFont(17, weight: .semibold, relativeTo: .headline)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .detailSurface()
            } else {
                ForEach(sleeps) { sleep in
                    let napNumber = naps.firstIndex { $0.id == sleep.id }.map { $0 + 1 }
                    sleepRow(sleep, number: napNumber, breaks: breaks.filter { $0.parentNapID == sleep.id },
                             accounting: accounting, verified: observations.isVerified(sleep))
                        .detailSurface()
                }
                if sleeps.contains(where: { $0.completedEnd(at: now) == nil }) {
                    Text("Sleep with an unconfirmed end is not included in this subtotal.")
                        .homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
                }
                if sleeps.contains(where: { $0.kind == .nightSleep && cal.isDate($0.date, inSameDayAs: day) }) {
                    Text("Night sleep stays with the day it started.")
                        .homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
                }
            }
        }
    }

    @ViewBuilder
    private func sleepRow(_ sleep: SleepRecord, number: Int?, breaks: [SleepRecord],
                          accounting: SleepAccounting, verified: Bool) -> some View {
        let row = DayDetailSleepRow(record: sleep, napNumber: number, breaks: breaks, accounting: accounting,
                                   verified: verified, timeFormat: timeFormat, dateFormat: shortDate,
                                   onEdit: { recordingSheet = .sleep(editing: sleep, date: sleep.date) },
                                   onBreak: { recordingSheet = .awakeBreak(sleep) },
                                   onActions: { contextNap = sleep; showNapActions = true })
        if sleep.kind == .dayNap || cal.isDate(sleep.date, inSameDayAs: day) {
            row.swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button(role: .destructive) { onDelete([sleep.id]) } label: { Label("Delete", systemImage: "trash") }
            }
        } else {
            row
        }
    }

    @ViewBuilder
    private func planningSuggestions(hasNight: Bool) -> some View {
        if isToday, let snapshot = orchestrator.snapshot, !snapshot.hasCurrentSleep {
            let nap = snapshot.nextSleepKind == .nap ? snapshot.daytime.recommendation.value : nil
            let bedtime = hasNight ? nil : snapshot.night.recommendation.value
            if nap != nil || bedtime != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Planning suggestions").homeFont(18, weight: .semibold, relativeTo: .headline).accessibilityAddTraits(.isHeader)
                    DayDetailPlanningSuggestions(nap: nap, napSource: snapshot.daytime.source,
                                                 expectedDuration: snapshot.daytime.expectedDurationMinutes,
                                                 bedtime: bedtime, bedtimeSource: snapshot.night.source,
                                                 timeFormat: timeFormat)
                    Text("Suggestions are not sleep records.").homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
                }
                .accessibilityIdentifier("history.day.planning")
            }
        }
    }

    private var daytimeReviewLink: some View {
        let title: LocalizedStringKey = isHistorical ? "Review daytime recording" : "Review a past day"
        return VStack(spacing: 3) {
            NavigationLink {
                DaytimeCoverageReviewView(initialDay: isHistorical ? day : nil, initialCalendar: cal, onRecordSaved: onRecordUpsert)
                    .onAppear { showingDaytimeReview = true }
                    .onDisappear { showingDaytimeReview = false }
            } label: {
                HStack(spacing: 9) {
                    HomeArt.plan.image(size: 36)
                    Text(title).frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).accessibilityHidden(true)
                }
                .homeFont(15, weight: .semibold)
                .frame(minHeight: 44).padding(.horizontal, 12).padding(.vertical, 6)
                .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 17))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(HomeColor.accent)
            .accessibilityIdentifier("daytimeReview.open")
        }
    }
}

struct HistoricalWakeEditor: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.dismiss) private var dismiss
    @State private var draft: HistoricalWakeDraft
    @State private var selected: Date
    @State private var confirmedSelection: Date?
    @State private var outcome: HistoricalWakeOutcome?
    @State private var cancellationBlocked = false
    @State private var message: String?
    @State private var confirmation: HistoricalWakeConfirmation?
    let fixedDay: Bool
    let onSaved: (Date, Calendar) -> Void
    private let onAcceptedSave: ((LearningEvidenceSnapshot, Date) -> Void)?
    private let persistence = DailyWakeRecordPersistence()

    init(day: Date, calendar: Calendar, fixedDay: Bool = false,
         onAcceptedSave: ((LearningEvidenceSnapshot, Date) -> Void)? = nil, onSaved: @escaping (Date, Calendar) -> Void) {
        self.fixedDay = fixedDay
        self.onSaved = onSaved
        self.onAcceptedSave = onAcceptedSave
        let initial = HistoricalWakeDraft(day: day, calendar: calendar, persistence: .init())
        _draft = State(initialValue: initial)
        let existing = initial.candidates.count == 1 ? initial.candidates.first?.wakeTime : nil
        _selected = State(initialValue: existing.flatMap {
            initial.calendar.isDate($0, inSameDayAs: initial.day) ? $0 : nil
        } ?? initial.day)
    }

    private var saveTitle: String? {
        if draft.candidates.count > 1 { return nil }
        if outcome?.canRetry == true { return "Retry Saving Morning Wake" }
        return draft.candidates.isEmpty ? "Record Morning Wake" : "Confirm or Correct Morning Wake"
    }

    private var editingBlocked: Bool { cancellationBlocked || outcome?.blocksEditing == true }

    private var canSave: Bool {
        draft.candidates.count <= 1 && confirmedSelection == selected && !cancellationBlocked &&
            (outcome?.blocksEditing != true || outcome?.canRetry == true)
    }

    private var sheetBackground: Color {
        colorScheme == .dark ? Color(white: 0.05) : Color(red: 0.975, green: 0.95, blue: 0.995)
    }

    private var cardSurface: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return shape.fill(colorScheme == .dark ? Color(uiColor: .systemGray6) : .white)
            .overlay(shape.strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.12), lineWidth: 1))
    }

    var body: some View {
        NavigationStack {
            RecordingScreen(title: "Historical Morning Wake", saveTitle: saveTitle,
                            saveEnabled: canSave, onCancel: cancel, onSave: save,
                            spacing: 18, identifierPrefix: "history.wake",
                            backgroundColor: sheetBackground, saveCornerRadius: 14, saveHorizontalPadding: 16,
                            cancelColor: colorScheme == .dark ? .white : RecordingColor.accent) {
                wakePicker
                    .disabled(editingBlocked)
                    .onChange(of: selected, perform: selectionChanged)

                if draft.candidates.count > 1 {
                    RecordingValidation(message: HistoricalWakeOutcome.ambiguous.message)
                        .accessibilityIdentifier("history.wake.duplicate")
                } else {
                    Toggle("I observed this morning wake", isOn: Binding(
                        get: { confirmedSelection == selected },
                        set: { confirmedSelection = $0 ? selected : nil }
                    ))
                    .recordingFont(16, weight: .semibold)
                    .foregroundStyle(.primary)
                    .tint(RecordingColor.actionFill)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                    .background(cardSurface)
                    .accessibilityIdentifier("history.wake.confirmation")
                    .disabled(editingBlocked)
                }
                if let message {
                    RecordingValidation(message: message)
                        .accessibilityIdentifier("history.wake.feedback")
                }
            }
            .environment(\.calendar, draft.calendar)
            .environment(\.timeZone, draft.calendar.timeZone)
        }
        .tint(RecordingColor.accent)
        .presentationDetents(dynamicType.isAccessibilitySize || message != nil || draft.candidates.count > 1
                             ? [.large] : [.height(draft.candidates.isEmpty && fixedDay ? 570 : 610), .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(editingBlocked)
    }

    private var wakePicker: some View {
        let stacked = dynamicType.isAccessibilitySize
        let dateLayout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                 : AnyLayout(HStackLayout(spacing: 12))
        return VStack(alignment: .leading, spacing: 10) {
            Text("Observed wake time")
                .textCase(.uppercase)
                .recordingFont(13, weight: .semibold)
                .foregroundStyle(.secondary)
                .padding(.leading, 6)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0) {
                dateLayout {
                    HStack(spacing: 8) {
                        Image(systemName: "sunrise.fill")
                            .foregroundStyle(CoachColor.sun)
                            .accessibilityHidden(true)
                        if stacked && !fixedDay {
                            Text("Date").accessibilityHidden(true)
                        }
                    }
                    if fixedDay {
                        let style = Date.FormatStyle(date: .long, time: .omitted, calendar: draft.calendar,
                                                    timeZone: draft.calendar.timeZone)
                        Text(draft.day, format: style)
                            .accessibilityAddTraits(.isHeader)
                    } else {
                        let picker = DatePicker("Date", selection: $selected,
                                                in: ...draft.calendar.startOfDay(for: Date()).addingTimeInterval(-1),
                                                displayedComponents: .date)
                            .datePickerStyle(.compact)
                            .accessibilityIdentifier("history.wake.date")
                        if stacked {
                            picker.labelsHidden().accessibilityLabel("Date")
                        } else {
                            picker
                        }
                    }
                }
                .recordingFont(18, weight: .semibold)
                .foregroundStyle(.primary)
                .padding(.horizontal, stacked ? 0 : 6)
                .padding(.vertical, 14)
                Divider()
                if let interval = draft.calendar.dateInterval(of: .day, for: fixedDay ? draft.day : selected) {
                    let lastInstant = Date(timeIntervalSinceReferenceDate: interval.end.timeIntervalSinceReferenceDate.nextDown)
                    DatePicker("Observed wake time", selection: $selected, in: interval.start...lastInstant,
                               displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel)
                        .environment(\.locale, Locale(identifier: "en_GB"))
                        .labelsHidden()
                        .frame(minWidth: 0, maxWidth: .infinity)
                        .accessibilityIdentifier("history.wake.dateTime")
                }
                if draft.candidates.count == 1, let wake = draft.candidates.first {
                    LabeledContent("Recorded wake") {
                        Text(wake.wakeTime, style: .time).monospacedDigit()
                    }
                    .recordingFont(14, weight: .medium)
                    .foregroundStyle(RecordingColor.secondary)
                    .padding(.bottom, 12)
                }
            }
            // Give the native date control the full card width at accessibility sizes.
            .frame(minWidth: 0, maxWidth: .infinity)
            .padding(.horizontal, stacked ? 0 : 12)
            .background(cardSurface)
        }
    }

    private func selectionChanged(_ value: Date) {
        confirmedSelection = nil
        message = nil
        if confirmation != nil || !draft.calendar.isDate(value, inSameDayAs: draft.day) {
            guard draft.abandon() else {
                cancellationBlocked = true
                message = "Cancellation could not be saved. Try again."
                return
            }
            confirmation = nil
            draft = HistoricalWakeDraft(day: fixedDay ? draft.day : value,
                                        calendar: draft.calendar, persistence: persistence)
        }
    }

    private func cancel() {
        if draft.abandon() { dismiss() }
        else {
            cancellationBlocked = true
            message = "Cancellation could not be saved. Try Cancel again."
        }
    }

    private func save() {
        let workflow = SleepWakeTimeWorkflow(selectedWakeTime: selected, now: Date(), calendar: draft.calendar,
            wakeRecords: [], sleepRecords: [], wakePersistence: persistence, sleepPersistence: .init())
        guard canSave else { return }
        let capture = confirmation ?? draft.confirmObservedWake(at: selected)
        confirmation = capture
        let before = onAcceptedSave.map { _ in
            TrustedObservationAdapter(defaults: persistence.defaults).snapshot(calendar: draft.calendar)
        }
        let result = workflow.recoverHistoricalWake(draft, confirmation: capture)
        outcome = result
        if result == .saved {
            if let before { onAcceptedSave?(before, draft.day) }
            onSaved(draft.day, draft.calendar)
            dismiss()
        } else {
            if !result.blocksEditing {
                guard draft.abandon() else {
                    cancellationBlocked = true
                    message = "Cancellation could not be saved. Try again."
                    return
                }
                draft = HistoricalWakeDraft(day: fixedDay ? draft.day : selected,
                                           calendar: draft.calendar, persistence: persistence)
                confirmation = nil
                confirmedSelection = nil
            }
            message = result.message
        }
    }
}

/// Read-only projection of one evidence snapshot. Verification follows record identity and revision.
struct DayDetailObservationProjection {
    enum Wake: Equatable {
        case unavailable, missing, ambiguous, recorded(Date, verified: Bool)
    }

    let snapshot: LearningEvidenceSnapshot

    func wake(on day: Date, at now: Date, calendar: Calendar) -> Wake {
        guard snapshot.storageIsReadable else { return .unavailable }
        let records = snapshot.wakes.map(\.record)
        switch DayDetailWakeEvidence(records: records, day: day, calendar: calendar, now: now) {
        case .ambiguous: return .ambiguous
        case .missing: return .missing
        case .recorded(let time):
            guard let observed = DailyWakeRecord.uniqueObservation(in: records, on: day, at: now, calendar: calendar)
            else { return .missing }
            let matches = snapshot.wakes.filter { $0.record.id == observed.id }
            guard matches.count == 1, !snapshot.sleeps.contains(where: { $0.record.id == observed.id }) else {
                return .ambiguous
            }
            return .recorded(time, verified: matches[0].source == .verifiedObservation)
        }
    }

    func isVerified(_ record: SleepRecord) -> Bool {
        guard snapshot.storageIsReadable,
              !snapshot.wakes.contains(where: { $0.record.id == record.id }) else { return false }
        let matches = snapshot.sleeps.filter { $0.record.id == record.id }
        return matches.count == 1 && matches[0].source == .verifiedObservation &&
            SleepRecordVersion(record).matches(matches[0].record)
    }
}

private struct DaySleepMetrics: View {
    let subtotal: CompletedRecordedSubtotal
    let readable: Bool
    let records: [SleepRecord]
    @Environment(\.dynamicTypeSize) private var type

    private var detail: String? {
        guard readable else { return String(localized: "Saved sleep records could not be opened.") }
        switch subtotal.unavailableReason {
        case .missing: return String(localized: "No recorded subtotal")
        case .conflict: return String(localized: "Review the conflicting sleep records.")
        case .unresolvedBreak: return String(localized: "An awake break needs a confirmed end.")
        default: return nil
        }
    }

    var body: some View {
        let total = readable ? subtotal.minutes : nil
        let missing = readable ? String(localized: "Unknown") : String(localized: "Unavailable")
        let incomplete = readable && subtotal.isIncomplete && subtotal.unavailableReason != .missing
        let napCount = records.filter { $0.kind == .dayNap }.count
        let breakCount = records.filter { $0.kind == .break }.count
        let stack = type >= .xxLarge
        let layout = stack ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        VStack(alignment: .leading, spacing: 8) {
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recorded sleep").homeFont(12, weight: .medium, relativeTo: .caption)
                        .foregroundStyle(HomeColor.accent)
                    if let total {
                        HomeDuration(RecordingFormat.duration(total), number: 26, unit: 16)
                            .lineLimit(1).minimumScaleFactor(0.72)
                    } else {
                        Text(missing).homeFont(18, weight: .semibold).foregroundStyle(HomeColor.heading)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 16))
                if readable && !records.isEmpty {
                    HStack(spacing: 8) {
                        count("Naps", value: napCount, warm: false)
                        count("Breaks", value: breakCount, warm: true)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            if let detail {
                Text(detail).homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([
            String(localized: "Recorded sleep"), total.map(TimeFormat.minutes) ?? missing,
            incomplete ? String(localized: "Incomplete") : nil,
            readable && !records.isEmpty ? String(localized: "Naps: \(napCount), breaks: \(breakCount)") : nil,
            detail
        ].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("history.day.summary")
    }

    private func count(_ label: LocalizedStringKey, value: Int, warm: Bool) -> some View {
        VStack(spacing: 4) {
            Text(label).homeFont(12, weight: .medium, relativeTo: .caption)
            Text("\(value)").homeFont(24, weight: .semibold, relativeTo: .title2).monospacedDigit()
        }
        .foregroundStyle(warm ? HomeColor.warm : HomeColor.accent)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 72)
        .background(warm ? HomeColor.breakTile : HomeColor.inset, in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct DetailEditLabel: View {
    var body: some View {
        Label("Edit", systemImage: "pencil")
            .homeFont(13, weight: .semibold, relativeTo: .subheadline)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(HomeColor.inset, in: Capsule())
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }
}

private struct DayDetailSleepRow: View {
    let record: SleepRecord
    let napNumber: Int?
    let breaks: [SleepRecord]
    let accounting: SleepAccounting
    let verified: Bool
    let timeFormat: Date.FormatStyle
    let dateFormat: Date.FormatStyle
    let onEdit: () -> Void
    let onBreak: () -> Void
    let onActions: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var breaksExpanded: Bool

    init(record: SleepRecord, napNumber: Int?, breaks: [SleepRecord], accounting: SleepAccounting,
         verified: Bool, timeFormat: Date.FormatStyle, dateFormat: Date.FormatStyle,
         onEdit: @escaping () -> Void, onBreak: @escaping () -> Void, onActions: @escaping () -> Void) {
        self.record = record
        self.napNumber = napNumber
        self.breaks = breaks
        self.accounting = accounting
        self.verified = verified
        self.timeFormat = timeFormat
        self.dateFormat = dateFormat
        self.onEdit = onEdit
        self.onBreak = onBreak
        self.onActions = onActions
        _breaksExpanded = State(initialValue: record.kind == .dayNap)
    }

    private var title: String {
        napNumber.map { String(localized: "Nap \($0)") } ?? String(localized: "Night sleep")
    }
    private var end: Date? { record.completedEnd(at: accounting.now) }
    private var netMinutes: Int? { accounting.completedMinutes(sleepIDs: [record.id]) }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if dynamicType >= .xxLarge {
                description
                editButton
            } else {
                HStack(spacing: 10) {
                    HistoryArt(napNumber == nil ? "TodaySleepNightActive" : "TodaySleepNapActive", 48)
                    description
                    editButton
                }
            }
            Divider()
            rowActions
            if breaksExpanded {
                ForEach(breaks) { record in breakRow(record) }
            }
        }
        .padding(.horizontal, 15)
        .padding(.top, 14).padding(.bottom, 8)
    }

    private var description: some View {
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 4) {
                let layout = dynamicType >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                      : AnyLayout(HStackLayout(spacing: 7))
                layout {
                    Text(title).homeFont(14, weight: .semibold, relativeTo: .subheadline).foregroundStyle(HomeColor.accent)
                    if verified { verifiedObservation }
                }
                timeRange
                if end == nil {
                    Text("End unconfirmed")
                        .homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.warm)
                }
                if let end, !accounting.calendar.isDate(end, inSameDayAs: record.date) {
                    Text("Ends \(end.formatted(dateFormat))").homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                LongPressGesture(minimumDuration: 0.4)
                    .exclusively(before: TapGesture())
                    .onEnded { gesture in
                        switch gesture {
                        case .first(true):
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            onActions()
                        case .second:
                            onEdit()
                        case .first(false):
                            break
                        }
                    }
            )
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("history.sleep.record.\(record.id)")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, onEdit)
            .accessibilityAction(named: Text("Actions for \(title)"), onActions)
            if let netMinutes {
                Text("\(TimeFormat.minutes(netMinutes)) net sleep")
                    .homeFont(14, relativeTo: .subheadline)
                    .foregroundStyle(HomeColor.muted)
                    .accessibilityIdentifier("sleep.netSleep.\(record.id)")
            } else {
                Text("Net sleep unknown")
                    .homeFont(14, relativeTo: .subheadline)
                    .foregroundStyle(HomeColor.muted)
                    .accessibilityIdentifier("sleep.netSleepUnknown.\(record.id)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var timeRange: some View {
        let start = record.date.formatted(timeFormat)
        if let end {
            Text("\(start)–\(end.formatted(timeFormat))")
                .homeFont(17, weight: .semibold, relativeTo: .headline).monospacedDigit()
        } else {
            Text("Started \(start)").homeFont(17, weight: .semibold, relativeTo: .headline).monospacedDigit()
        }
    }

    private var editButton: some View {
        Button(action: onEdit) {
            if dynamicType.isAccessibilitySize {
                Text(napNumber == nil ? "Edit night sleep" : "Edit nap")
                    .homeFont(15, weight: .semibold).frame(minHeight: 44)
            } else {
                DetailEditLabel()
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(HomeColor.accent)
        .accessibilityLabel("Edit \(title)")
        .accessibilityHint(Text(record.date, format: dateFormat))
        .accessibilityIdentifier("history.sleep.edit.\(record.id)")
    }

    private var rowActions: some View {
        let layout = dynamicType >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Button(action: onBreak) {
                Label("Add awake break", systemImage: "plus")
                    .homeFont(14, weight: .semibold, relativeTo: .subheadline)
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(HomeColor.accent)
            .accessibilityLabel("Add awake break to \(title)")
            .accessibilityHint(Text(record.date, format: dateFormat))
            .accessibilityIdentifier("sleep.addBreak.\(record.id)")
            if !breaks.isEmpty {
                if dynamicType < .xxLarge { Spacer(minLength: 0) }
                Button {
                    breaksExpanded.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Text(breaks.count == 1 ? "1 awake break" : "\(breaks.count) awake breaks")
                        Image(systemName: breaksExpanded ? "chevron.up" : "chevron.down").accessibilityHidden(true)
                    }
                    .homeFont(13, relativeTo: .footnote)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(HomeColor.muted)
                .accessibilityValue(breaksExpanded ? "Expanded" : "Collapsed")
            }
        }
    }

    private func breakRow(_ record: SleepRecord) -> some View {
        let range = record.date.formatted(timeFormat) + (record.completedEnd(at: accounting.now).map {
            " – " + $0.formatted(timeFormat) + (accounting.calendar.isDate(record.date, inSameDayAs: $0) ? "" : " · " + $0.formatted(dateFormat))
        } ?? "")
        let time = Text(range).monospacedDigit()
        let minutes = record.completedEnd(at: accounting.now).flatMap { end in
            Int(exactly: (end.timeIntervalSince(record.date) / 60).rounded(.down))
        }
        let duration = Text(minutes.map { String(localized: "\(TimeFormat.minutes($0)) awake") }
                            ?? String(localized: "End unconfirmed"))
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { time; Spacer(); duration }
            VStack(alignment: .leading, spacing: 4) { time; duration }
        }
        .homeFont(13, relativeTo: .footnote)
        .foregroundStyle(HomeColor.warm)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(HomeColor.breakTile, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

private struct DayDetailPlanningSuggestions: View {
    let nap: Date?
    let napSource: SleepPlanningSource
    let expectedDuration: Int
    let bedtime: Date?
    let bedtimeSource: SleepPlanningSource
    let timeFormat: Date.FormatStyle

    @Environment(\.dynamicTypeSize) private var dynamicType

    var body: some View {
        Group {
            if let nap, let bedtime {
                if dynamicType.isAccessibilitySize {
                    stacked(nap, bedtime)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 14) {
                            napSuggestion(nap)
                            Divider()
                            bedtimeSuggestion(bedtime)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        stacked(nap, bedtime)
                    }
                }
            } else if let nap {
                napSuggestion(nap)
            } else if let bedtime {
                bedtimeSuggestion(bedtime)
            }
        }
        .padding(14)
        .detailSurface()
    }

    private func stacked(_ nap: Date, _ bedtime: Date) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            napSuggestion(nap)
            Divider()
            bedtimeSuggestion(bedtime)
        }
    }

    private func napSuggestion(_ nap: Date) -> some View {
        suggestion("Next nap", icon: "TodaySleepNapActive", time: nap, source: napSource, duration: expectedDuration > 0 ? expectedDuration : nil)
    }

    private func bedtimeSuggestion(_ bedtime: Date) -> some View {
        suggestion("Bedtime", icon: "TodayPlanBedtime", time: bedtime, source: bedtimeSource)
    }

    private func suggestion(_ title: LocalizedStringKey, icon: String, time: Date,
                            source: SleepPlanningSource, duration: Int? = nil) -> some View {
        let layout = dynamicType >= .xxLarge || (nap != nil && bedtime != nil)
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 9))
        return layout {
            HStack(spacing: 9) {
                if !dynamicType.isAccessibilitySize { HistoryArt(icon, 42) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).homeFont(15, weight: .semibold).foregroundStyle(HomeColor.heading)
                    Text(source == .routine ? "Routine" : "Estimated")
                        .homeFont(12, relativeTo: .caption).foregroundStyle(HomeColor.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(time, format: timeFormat)
                    .homeFont(21, weight: .semibold, relativeTo: .title3)
                    .monospacedDigit().foregroundStyle(HomeColor.accent)
                if let duration {
                    Text("~\(TimeFormat.minutes(duration))").homeFont(12, relativeTo: .caption).foregroundStyle(HomeColor.muted)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

private var verifiedObservation: some View {
    Label("Verified", systemImage: "checkmark.circle.fill")
        .homeFont(12, weight: .medium, relativeTo: .caption)
        .foregroundStyle(HomeColor.live)
}

private extension View {
    func detailSurface() -> some View { modifier(HomeCardSurface(overview: true)) }
}
