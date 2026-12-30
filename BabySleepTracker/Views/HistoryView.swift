import SwiftUI
import Combine

struct HistoryView: View {
    var confirmation: StillSleepingConfirmation? = nil
    @Environment(\.isTabActive) private var visible
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var type
    @State private var calendar = Calendar.current
    @State private var now = Date()
    @State private var selected = Calendar.current.startOfDay(for: Date())
    @State private var stripEnd: Date?
    @State private var weekEnd: Date?
    @State private var mapMetric = HistoryMapMetric.total
    @State private var range = Range.day
    @State private var days: [HistoryDay] = []
    @State private var wakeUpdate: HomePlanUpdate?
    @State private var snapshot = LearningEvidenceSnapshot(sleeps: [], wakes: [], storageIsReadable: false)
    @State private var picker = false
    @State private var picked = Date()
    @State private var pickingWeek = false
    @State private var editor: SleepListView.ActiveSheet?
    @State private var sleepEditor: SleepListView.ActiveSheet?
    @State private var pause: SleepRecord?
    @State private var coach: HomeCoachDestination?
    @State private var comparison: HistoryComparison?
    @State private var comparisonProfile: ScopedSleepGuidance.Profile?
    @State private var error = false
    @State private var linkedNight: SleepRecord?
    @AccessibilityFocusState private var coachFocus: Bool

    private enum Range: String, CaseIterable { case day = "Day", week = "Week", month = "Month" }

    private var period: HistoryPeriod { .init(now: now, calendar: calendar) }
    private var today: Date { period.today }
    private var accounting: SleepAccounting { .init(records: snapshot.sleeps.map(\.record), now: now, calendar: calendar) }
    private var end: Date { weekEnd ?? min(selected, period.shift(today, -1)) }
    private var displayed: Date { range == .week ? end : selected }

    private var showLiveProgress: Bool {
        visible && scenePhase == .active && days.contains { $0.id == displayed && $0.showsLiveProgress }
    }

    private var changes: some Publisher<Notification, Never> {
        let names: [Notification.Name] = [.observationProvenanceDidChange, .sleepRecordsDidChange,
            .dailyWakeRecordsDidChange, .secureDataStoreDidChange, .NSSystemTimeZoneDidChange,
            .NSCalendarDayChanged, UIApplication.significantTimeChangeNotification,
            UIApplication.didBecomeActiveNotification, UIApplication.protectedDataDidBecomeAvailableNotification,
            UIApplication.protectedDataWillBecomeUnavailableNotification, NSLocale.currentLocaleDidChangeNotification]
        return Publishers.MergeMany(names.map { NotificationCenter.default.publisher(for: $0) })
            .receive(on: RunLoop.main)
    }

    private func historyContent(_ scroll: ScrollViewProxy) -> some View {
        VStack(spacing: 12) {
            header
            ranges
            switch range {
            case .day:
                HStack(spacing: 0) {
                    ForEach(days) { item in
                        HistoryDateButton(day: item, selected: item.id == selected, today: item.id == today) {
                            select(item.id)
                        }
                    }
                }
                .contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { drag in
                    if abs(drag.translation.width) > abs(drag.translation.height) {
                        select(min(today, period.shift(selected, drag.translation.width < 0 ? 7 : -7)))
                    }
                })
                .accessibilityAction(named: "Previous week") { select(period.shift(selected, -7)) }
                .accessibilityAction(named: "Next week") { select(min(today, period.shift(selected, 7))) }
                if let day = days.first(where: { $0.id == selected }) {
                    HistoryDayCards(day: day, accounting: accounting, coachFocus: $coachFocus, action: perform)
                }
                PlanHistoryCard(day: selected, calendar: calendar).id(selected)
            case .week:
                HistoryWeekCard(days: days, calendar: calendar, end: end, today: today, now: now,
                                navigate: moveWeek, pick: { openPicker(week: true) }, select: select)
            case .month:
                HistoryMonthCard(days: days, period: period, date: selected, now: now, metric: $mapMetric,
                                 navigate: moveMonth, focus: { day in
                    selected = day
                    stripEnd = nil
                    // Move only as far as needed to expose the preview on a compact screen.
                    scroll.scrollTo("history.month.preview")
                }, select: select)
            }
            if range != .day {
                if let comparison {
                    HomeCoachInvitation(title: comparison.kind.title,
                        subtitle: comparison.previous == nil ? "Explore recorded sleep and bedtime patterns." :
                            "See what changed in sleep and bedtime consistency.") {
                        guard visible, let request = periodRequest() else { refresh(); return }
                        coach = .init(request: request, title: comparison.kind.title,
                                      subtitle: comparison.label(comparison.dates, calendar: calendar))
                    }
                    .accessibilityFocused($coachFocus)
                    .accessibilityIdentifier(range == .week ? "history.week.coach" : "history.month.coach")
                }
                HistoryReviewList(items: days.reversed().filter {
                    range == .week ? $0.sample == nil : $0.needsHistoryReview
                }, week: range == .week, select: select)
            }
        }
        .padding(.horizontal, 13).padding(.top, 8).padding(.bottom, 20)
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                // Keep selection in HistoryView, but expose no controls from an inactive tab.
                if visible { historyContent(scroll) }
            }
            .id(range)
            .accessibilityIdentifier("history.root")
        }
        .homePlanUpdate(editor == nil ? wakeUpdate : nil, onDismiss: { wakeUpdate = nil }, onRetry: {})
        .accessibilityHidden(!visible)
        .background(HomeColor.stage.ignoresSafeArea())
        .foregroundStyle(HomeColor.ink)
        .buttonStyle(.plain)
        .tint(HomeColor.accent)
        .onAppear { if visible { refresh() } }
        .onChange(of: confirmation?.date) { _ in if visible { refresh() } }
        .onChange(of: visible) { active in
            if active { refresh() } else { coach = nil; wakeUpdate = nil }
        }
        .onReceive(changes) { _ in
            if visible { refresh() }
            else {
                days = []
                comparison = nil
                comparisonProfile = nil
                snapshot = .init(sleeps: [], wakes: [], storageIsReadable: false)
            }
        }
        .task(id: showLiveProgress) { @MainActor in
            guard showLiveProgress else { return }
            while !Task.isCancelled {
                // Tick on the same minute boundary as Home, independent of tab entry.
                let remaining = 60 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
                do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
                guard !Task.isCancelled, showLiveProgress else { return }
                let tick = Date()
                if calendar.isDate(tick, inSameDayAs: today) { rebuild(at: tick) }
                else { refresh() }
            }
        }
        .sheet(isPresented: $picker) { datePicker }
        .sheet(item: $editor, onDismiss: refresh) { destination in router(destination) }
        .fullScreenCover(item: $sleepEditor, onDismiss: refresh) { destination in router(destination) }
        .sheet(item: $pause, onDismiss: refresh) { record in
            if let parent = accounting.records.first(where: { $0.id == record.parentNapID && $0.kind != .break }) {
                AddBreakView(parent: parent, editingBreak: record,
                    existingBreaks: accounting.records.filter { $0.parentNapID == parent.id && $0.kind == .break },
                    records: accounting.records, onSave: save)
                    .environment(\.calendar, calendar)
                    .environment(\.timeZone, calendar.timeZone)
            } else {
                Button("Session unavailable. Close") { pause = nil }
            }
        }
        .homeCoachSheet(item: $coach, orchestrator: SleepCoachOrchestrator.shared,
                        onDismiss: { coachFocus = true }) { key in
            refreshedRequest(key)
        }
        .confirmationDialog("This night ends at a linked morning wake", isPresented: Binding(
            get: { linkedNight != nil }, set: { if !$0 { linkedNight = nil } }
        ), presenting: linkedNight) { record in
            Button("Correct linked wake and night end") {
                guard let wake = days.first(where: { $0.id == selected })?.linkedWake,
                      let context = MorningWakeCorrectionContext.load(wakeID: wake.id, at: Date(), calendar: calendar),
                      context.linkedNight?.id == record.id else { error = true; return }
                editor = .wakeCorrection(.init(context: context))
            }
            Button("Edit night sleep") { sleepEditor = .addSleep(editing: record, defaultDate: record.date) }
            Button("Cancel", role: .cancel) { }
        }
        .alert("Could not update records", isPresented: $error) {
            Button("Reload") { refresh() }
        } message: { Text("Check the latest records and try again.") }
    }

    private var header: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return layout {
            Text("History").homeFont(28, weight: .bold).foregroundStyle(HomeColor.heading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { openPicker(week: false) } label: {
                HStack(spacing: 6) {
                    HistoryCalendarIcon(size: 18)
                    Text(displayed, format: .dateTime.month(.wide).year()).homeFont(14, weight: .semibold)
                    Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(HomeColor.accent)
                }.frame(minHeight: 44)
            }.accessibilityIdentifier("history.picker")
        }.padding(.horizontal, 6)
    }

    private var ranges: some View {
        HStack(spacing: 0) {
            ForEach(Range.allCases, id: \.self) { item in
                Button { changeRange(to: item) } label: {
                    Text(LocalizedStringKey(item.rawValue))
                        .homeFont(14, weight: range == item ? .semibold : .medium)
                        .foregroundStyle(range == item ? HomeColor.accent : HomeColor.muted)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background {
                            if range == item {
                                RoundedRectangle(cornerRadius: 13).fill(HomeColor.card)
                                    .shadow(color: HomeColor.shadow, radius: 3, y: 1)
                            }
                        }.padding(.vertical, 4).contentShape(Rectangle())
                }.accessibilityIdentifier("history.range." + item.rawValue.lowercased())
                    .accessibilityAddTraits(range == item ? .isSelected : [])
            }
        }.padding(.horizontal, 4).background(HistoryPalette.control, in: RoundedRectangle(cornerRadius: 16))
    }

    private func changeRange(to destination: Range) {
        guard range != destination else { return }
        switch (range, destination) {
        case (.week, .month), (.week, .day):
            // Browsing the default seven completed days should not silently move today to yesterday.
            if let anchor = weekEnd, !period.seven(ending: anchor).contains(selected) {
                selected = anchor
                stripEnd = nil
            }
        case (.month, .week):
            // Returning via Month must use the same default window as entering from Day.
            if let anchor = weekEnd, !period.seven(ending: anchor).contains(selected) { weekEnd = nil }
        case (.month, .day):
            select(selected)
            return
        default: break
        }
        range = destination
        rebuild()
    }

    private func openPicker(week: Bool) {
        pickingWeek = week
        picked = displayed
        picker = true
    }

    private var datePicker: some View {
        NavigationStack {
            ScrollView {
                DatePicker("Date", selection: $picked, in: ...now, displayedComponents: .date)
                    .datePickerStyle(.graphical).padding()
                Button("Today") { picker = false; select(today) }.frame(minHeight: 44)
                    .accessibilityIdentifier("history.today")
            }
            .navigationTitle(pickingWeek ? "Week ending" : "Select date")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { picker = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        picker = false
                        if pickingWeek { weekEnd = calendar.startOfDay(for: picked); rebuild() }
                        else { select(picked) }
                    }
                }
            }
        }
    }

    private func moveWeek(_ step: Int) {
        weekEnd = min(today, period.shift(end, step * 7))
        rebuild()
    }

    private func moveMonth(_ step: Int) {
        guard let first = calendar.dateInterval(of: .month, for: displayed)?.start,
              let date = calendar.date(byAdding: .month, value: step, to: first), date <= today else { return }
        selected = calendar.isDate(date, equalTo: today, toGranularity: .month) ? today : calendar.startOfDay(for: date)
        stripEnd = nil
        rebuild()
    }

    private func select(_ date: Date) {
        let normalized = calendar.startOfDay(for: date)
        guard normalized <= today else { return }
        if range == .week && period.seven(ending: end).contains(normalized) { weekEnd = end }
        else if !period.seven(ending: end).contains(normalized) { weekEnd = nil }
        if range != .day || !days.contains(where: { $0.id == normalized }) {
            stripEnd = nil
        } else {
            stripEnd = normalized == today ? nil : days.last?.id
        }
        selected = normalized
        range = .day
        rebuild()
    }

    private func refresh() {
        let current = Calendar.current
        let reference = Date()
        let newToday = current.startOfDay(for: reference)
        func remap(_ date: Date) -> Date {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return min(newToday, current.date(from: parts) ?? current.startOfDay(for: date))
        }
        selected = selected == today ? newToday : remap(selected)
        stripEnd = stripEnd.map(remap)
        weekEnd = weekEnd.map(remap)
        calendar = current
        snapshot = TrustedObservationAdapter(defaults: SecureDataStore.shared).snapshot(calendar: current)
        rebuild(at: reference)
        if let coach, refreshedRequest(coach.request.key)?.key != coach.request.key { self.coach = nil }
    }

    private func rebuild(at reference: Date = Date()) {
        // A selection can return from an untimed past day, week or month.
        now = reference
        let dates: [Date]
        switch range {
        case .day: dates = period.seven(ending: stripEnd ?? min(today, period.shift(selected, 1)))
        case .week: dates = period.seven(ending: end)
        case .month: dates = period.month(displayed).filter { $0 <= today }
        }
        let engine = accounting
        let assessment = SleepStateCalculator.assess(records: engine.records, wakes: snapshot.wakes.map(\.record),
            evaluation: .init(now: now, calendar: calendar, routine: .load(defaults: SecureDataStore.shared),
                              confirmation: confirmation, instant: .now))
        let active = assessment.active.flatMap { $0.elapsed == nil ? nil : $0.record.id }
        days = dates.map { HistoryDay(day: $0, snapshot: snapshot, accounting: engine, activeID: active) }
        comparison = nil
        comparisonProfile = nil
        if range != .day && visible && snapshot.storageIsReadable {
            let profile = ScopedSleepGuidance.Profile(SecureDataStore.shared)
            comparison = HistoryComparison(kind: range == .week ? .week : .month, days: days,
                evidence: snapshot, accounting: engine, birthDate: profile.birthDate)
            comparisonProfile = profile
        }
    }

    private func refreshedRequest(_ key: ScopedSleepGuidance.Key) -> ScopedSleepGuidance.Request? {
        guard visible, key.calendar == calendar else { return nil }
        if case .period = key.scope { return periodRequest() }
        return request(day: key.day, calendar: key.calendar)
    }

    private func periodRequest() -> ScopedSleepGuidance.Request? {
        guard let comparison, let profile = comparisonProfile, visible else { return nil }
        let store = SecureDataStore.shared
        // Keep the comparison bound to the exact snapshot that produced the visible chart.
        // The orchestrator checks this revision again before returning a cached interpretation.
        guard profile == ScopedSleepGuidance.Profile(store) else { return nil }
        let evaluation = SleepEvaluation(now: now, calendar: calendar, routine: .load(defaults: store))
        let plan = HomePlanPresentation(evidence: snapshot, evaluation: evaluation, selectedDay: comparison.dates.upperBound)
        return .init(plan: plan, evidence: snapshot, profile: profile, comparison: comparison)
    }

    private func perform(_ action: HistoryAction) {
        guard visible, selected <= today else { return }
        let target = SleepListView.SelectedDay(day: selected, calendar: calendar)
        switch action {
        case .showDay(let date): select(date)
        case .details: editor = .dayDetail(target)
        case .nap:
            sleepEditor = selected == today ? .addSleep(editing: nil, defaultDate: Date()) : .addHistoricalSleep(target)
        case .night:
            if selected == today { sleepEditor = .addNightSleep(defaultDate: Date()) }
            else { sleepEditor = .backfillNight(day: selected, calendar: calendar) }
        case .wake:
            if let wake = DailyWakeRecord.uniqueObservation(in: snapshot.wakes.map(\.record), on: selected, at: now, calendar: calendar) {
                guard let context = MorningWakeCorrectionContext.load(wakeID: wake.id, at: Date(), calendar: calendar),
                      calendar.isDate(context.day, inSameDayAs: selected) else { error = true; return }
                editor = selected < today && !context.requiresPairedConfirmation
                    ? .historicalWake(target) : .wakeCorrection(.init(context: context))
            } else if selected < today {
                editor = .historicalWake(target)
            } else {
                let context = HomePlanPresentation(evidence: snapshot, evaluation: .current(confirmation: confirmation), selectedDay: selected)
                editor = .wakeTime(association: context.assessment.reminderNight.map {
                    AssociatedHomeWake(night: $0, morning: selected, calendar: calendar)
                })
            }
        case .edit(let record):
            if record.kind == .break { pause = record }
            else if record.kind == .nightSleep && days.first(where: { $0.id == selected })?.linkedWake != nil {
                linkedNight = record
            } else {
                sleepEditor = record.isOngoing
                    ? .endSleep(parent: record, review: days.first(where: { $0.id == selected })?.active?.id != record.id)
                    : .addSleep(editing: record, defaultDate: record.date)
            }
        case .coach:
            coach = .init(request: request(day: selected, calendar: calendar),
                          title: String(localized: "About this day"), subtitle: selected.formatted(date: .complete, time: .omitted))
        }
    }

    private func request(day: Date, calendar: Calendar) -> ScopedSleepGuidance.Request {
        let store = SecureDataStore.shared
        let evidence = TrustedObservationAdapter(defaults: store).snapshot(calendar: calendar)
        let evaluation = SleepEvaluation(now: Date(), calendar: calendar, routine: .load(defaults: store))
        return .init(plan: HomePlanPresentation(evidence: evidence, evaluation: evaluation, selectedDay: day),
                     evidence: evidence, profile: .init(store))
    }

    private func save(_ record: SleepRecord) -> Bool {
        let saved = persist(record)
        if saved { refresh() }
        return saved
    }

    private func persist(_ record: SleepRecord) -> Bool {
        ObservationStorage.lock.lock()
        defer { ObservationStorage.lock.unlock() }
        let current = TrustedObservationAdapter(defaults: SecureDataStore.shared)
            .snapshot(includeDaytime: false, calendar: calendar)
        let time = Date()
        guard current.storageIsReadable,
              HistoryEdit.fits(record, records: current.sleeps.map(\.record), now: time) else { return false }
        return SleepRecordPersistence().saveRecording(record, now: time)
    }

    private func showSavedWake(_ before: LearningEvidenceSnapshot, on day: Date) {
        refresh()
        wakeUpdate = .savedWake(on: day, surface: .history, before: before, after: snapshot,
                                evaluation: .init(now: now, calendar: calendar, confirmation: confirmation))
    }

    private func router(_ sheet: SleepListView.ActiveSheet) -> some View {
        SleepListSheetRouter(sheet: sheet, records: accounting.records, todayWakeTime: nil, defaultWakeTime: now,
            onRecordUpsert: save, onNightCompletion: { record in
                ObservationStorage.lock.lock()
                defer { ObservationStorage.lock.unlock() }
                let time = Date()
                guard HistoryEdit.fits(record, records: SleepRecordPersistence().load() ?? [], now: time) else {
                    return .init(state: .overlappingSleep, sleepPersisted: false, wakePersisted: false, evidencePublished: false)
                }
                return NightSleepCompletion(submitted: record, now: Date(), calendar: record.recordingCalendar ?? .current,
                    sleepPersistence: .init(), wakePersistence: .init()).execute()
            }, onBackfilledNight: { record, link in
                BackfilledNightRecording(submitted: record, now: Date(), sleepPersistence: .init(),
                                         wakePersistence: .init()).execute(linkMorningWake: link)
            }, onBreakSaved: save, onDeleteRecords: { ids in
                if !SleepRecordPersistence().delete(ids: ids) { error = true }
                refresh()
            }, onWakeTimeSave: { time, capture, operation, cal in
                let before = TrustedObservationAdapter(defaults: SecureDataStore.shared).snapshot(calendar: cal)
                let result = SleepWakeTimeWorkflow(selectedWakeTime: time, now: Date(), calendar: cal,
                    wakeRecords: snapshot.wakes.map(\.record), sleepRecords: accounting.records,
                    wakePersistence: .init(), sleepPersistence: .init(), capture: capture, homeOperation: operation).execute()
                if let message = result.historicalRecovery?.message ?? result.homeError { return message }
                guard result.wakePersistenceSucceeded && result.evidencePublicationSucceeded &&
                    (result.closedNightRecord == nil || result.sleepPersistenceSucceeded) else {
                    return "Saving did not finish. Review your wake time and try again."
                }
                showSavedWake(before, on: time)
                return nil
            }, onWakeCorrectionSave: { draft, time, confirmation in
                let before = TrustedObservationAdapter(defaults: SecureDataStore.shared).snapshot(calendar: calendar)
                let result = draft.submit(time, confirmation: confirmation, at: Date(), calendar: .current)
                if result == .saved { showSavedWake(before, on: draft.context.day) }
                return result
            }, onHistoricalWakeSaved: showSavedWake)
    }
}
