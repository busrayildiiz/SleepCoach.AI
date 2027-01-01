//
//  SleepListView.swift
//  BabySleepTracker
//

import SwiftUI
import Foundation
import Combine

final class SleepGenerationCoalescer: ObservableObject {
    private var isGenerationPending = false
    private let schedule: (@escaping () -> Void) -> Void

    init(schedule: @escaping (@escaping () -> Void) -> Void = { action in
        DispatchQueue.main.async(execute: action)
    }) {
        self.schedule = schedule
    }

    func request(_ generation: @escaping () -> Void) {
        guard !isGenerationPending else { return }
        isGenerationPending = true
        schedule { [weak self] in
            self?.isGenerationPending = false
            generation()
        }
    }
}

@MainActor
struct SleepListView: View {
    @Environment(\.isTabActive) private var isTabActive
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    @Environment(\.homeTourStep) private var homeTourStep
    @Environment(\.dynamicTypeSize) private var dynamicType
    @SecureStorage("parentName") private var parentName: String = ""
    @SecureStorage("babyName") private var babyName: String = ""

    struct SelectedDay: Identifiable {
        let id = UUID()
        let day: Date
        var calendar: Calendar = .current
    }

    enum ActiveSheet: Identifiable {
        case addSleep(editing: SleepRecord?, defaultDate: Date)
        case addNapInWindow(NapRecordingWindow)
        case addHistoricalSleep(SelectedDay)
        case addNightSleep(defaultDate: Date)
        case backfillNight(day: Date, calendar: Calendar)
        case addBreak(parentID: UUID)
        case finishNap(parent: SleepRecord)
        case endSleep(parent: SleepRecord, review: Bool = false)
        case dayDetail(SelectedDay)
        case wakeTime(association: AssociatedHomeWake? = nil)
        case historicalWake(SelectedDay)
        case wakeCorrection(MorningWakeCorrectionDraft)

        var isRecording: Bool {
            switch self {
            case .addSleep, .addNapInWindow, .addHistoricalSleep, .addNightSleep, .backfillNight, .addBreak, .endSleep: return true
            case .finishNap, .dayDetail, .wakeTime, .historicalWake, .wakeCorrection: return false
            }
        }

        var usesFullScreenCover: Bool {
            if case .addBreak = self { return false }
            return isRecording
        }

        var id: String {
            switch self {
            case .addSleep(let record, let date): return "sleep-\(record?.id.uuidString ?? "new")-\(date.timeIntervalSince1970)"
            case .addNapInWindow(let window): return "nap-after-\(window.afterID)"
            case .addHistoricalSleep(let day): return "historicalSleep-\(day.id)"
            case .addNightSleep(let date): return "night-\(date.timeIntervalSince1970)"
            case .backfillNight(let day, _): return "backfill-night-\(day.timeIntervalSince1970)"
            case .addBreak(let id): return "break-\(id)"
            case .finishNap(let record): return "finishNap-\(record.id)"
            case .endSleep(let record, _): return "endSleep-\(record.id)"
            case .dayDetail(let day): return "dayDetail-\(day.id)"
            case .wakeTime(let association): return "wakeTime-\(association?.night.id.uuidString ?? "independent")"
            case .historicalWake(let day): return "historicalWake-\(day.id)"
            case .wakeCorrection(let draft): return "wakeCorrection-\(draft.context.wake.id)"
            }
        }
    }

    @StateObject private var orchestrator = SleepCoachOrchestrator.shared
    @StateObject private var generationCoalescer = SleepGenerationCoalescer()
    @State private var evidence = LearningEvidenceSnapshot(sleeps: [], wakes: [], storageIsReadable: false)
    @State private var evidenceRevision = ""
    @State private var profile: ScopedSleepGuidance.Profile? = nil
    @State private var calendar = DaytimeReviewWindow.capture(.autoupdatingCurrent)
    @State private var clock = Date()
    @State private var forecastsPending = true
    @State private var activeSheet: ActiveSheet?
    @State private var selectedDay: Date?
    @State private var selection: HomePlanPresentation.Selection?
    @State private var selectionDay: Date?
    @State private var awakeObservation: StillAwakeObservation?
    @State private var datePicker: HomeDatePicker.Destination?
    @State private var coach: HomeCoachDestination?
    @State private var restoreCoachFocus = 0
    @State private var unavailable = false
    @Binding private var update: HomePlanUpdate?
    private let refreshRequest: UUID?
    @State private var pending: PendingUpdate?
    @State private var sleepUndo: HomeSleepUndo?
    @State private var savedNap: String?
    @Binding private var wakeTimer: HomeWakeTimer?
    private struct ClockKey: Equatable {
        let active: Bool
        let wakeStart: Date?
    }
    @State private var editingWakeStart = false
    @State private var nightMessage: String?
    @Binding var sleepConfirmation: StillSleepingConfirmation?

    private let sleepPersistence = SleepRecordPersistence()
    private let wakePersistence = DailyWakeRecordPersistence()
    private let adapter = TrustedObservationAdapter(defaults: SecureDataStore.shared)

    private struct PendingUpdate {
        let id: UUID
        let before: LearningEvidenceSnapshot
        let forecast: HomePlanForecast
        let evaluation: SleepEvaluation
        let profile: ScopedSleepGuidance.Profile
        let revision: String
    }

    init(sleepConfirmation: Binding<StillSleepingConfirmation?>, update: Binding<HomePlanUpdate?>,
         refreshRequest: UUID?, wakeTimer: Binding<HomeWakeTimer?>) {
        _sleepConfirmation = sleepConfirmation
        _update = update
        self.refreshRequest = refreshRequest
        _wakeTimer = wakeTimer
    }

    private var dashboard: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width <= 370
            let now = referenceNow(max(clock, Date()))
            let forecast = forecastsPending ? HomePlanForecast() : currentForecast(at: now)
            let plan = makePlan(evidence, at: now, calendar: calendar, day: selectedDay, forecast: forecast)
            let selected = plan.selection(selectionDay == plan.day ? selection : nil)
            let undo = validUndo(for: plan)
            let night = HomeNightSession(plan: plan, records: evidence.sleeps.map(\.record),
                                         timer: wakeTimer, undo: undo, babyName: babyName)
            ScrollViewReader { scroll in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: compact ? 11 : 12) {
                        #if DEBUG && targetEnvironment(simulator)
                        if TodayPlanUITestFixture.showsTestBanner || HeroUITestFixture.enabled || HomeCardTestFixture.enabled {
                            Text("TEST FIXTURE — NOT A PREDICTION").font(.caption2).foregroundStyle(HomeColor.muted)
                        }
                        #endif
                        greeting.padding(.horizontal, 6).padding(.bottom, 2)
                        if night == nil, !plan.isHistorical, plan.readable, let timer = wakeTimer,
                           let parent = evidence.sleeps.first(where: { timer.matches($0.record) })?.record {
                            pendingWake(timer, record: parent, plan: plan)
                        }
                        TodayPlanCard(plan: plan, selection: selected, compact: compact,
                                      explanation: forecastsPending ? nil : orchestrator.planExplanation,
                                      onSelect: {
                                          selection = $0
                                          selectionDay = plan.day
                                      },
                                      onAction: { perform($0, in: plan) },
                                      onDate: { datePicker = .init(day: plan.day, today: plan.today, now: now, calendar: calendar) },
                                      onToday: { select(day: nil) },
                                      onCoach: { openCoach(plan, selection: selected) },
                                      night: night,
                                      onNight: { action in
                                          if let night { performNight(action, record: night.record, plan: plan) }
                                      },
                                      onUndoFinish: undoFinishAction(undo),
                                      savedNap: plan.isHistorical ? nil : savedNap,
                                      restoreCoachFocus: restoreCoachFocus)
                        HomeSleepOverviewCard(plan: plan, compact: compact, pausedAt: night?.wakeStart,
                                              pausedNightMinutes: night?.netMinutes) {
                            openDetail(plan.day, calendar: plan.calendar)
                        }
                    }
                    .padding(.horizontal, compact ? 8 : 13)
                    .padding(.top, compact ? 16 : 20)
                    .padding(.bottom, 14)
                    .accessibilityElement(children: .contain)
                }
                .accessibilityIdentifier("home.scroll")
                .preference(key: NightSleepAppearanceKey.self, value: plan.usesNightAppearance)
                .accessibilityHidden(!isTabActive)
                .task(id: homeTourStep) { @MainActor in
                    guard let step = homeTourStep, step != .tab else { return }
                    await Task.yield()
                    if !Task.isCancelled { scroll.scrollTo(step) }
                }
            }
        }
    }

    var body: some View {
        dashboard
            .background(HomeColor.stage.ignoresSafeArea())
            .task(id: savedNap) { @MainActor in
                guard savedNap != nil else { return }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                savedNap = nil
            }
            .task(id: sleepUndo?.expires) { @MainActor in
                guard let expires = sleepUndo?.expires else { return }
                do { try await Task.sleep(for: .seconds(max(0, expires.timeIntervalSinceNow))) } catch { return }
                if sleepUndo?.expires == expires { sleepUndo = nil }
            }
            .sheet(isPresented: $editingWakeStart) {
                if let timer = wakeTimer {
                    HomeNightWakeEditor(timer: timer, now: referenceNow(Date())) { start in
                        guard var current = wakeTimer, current.parent == timer.parent,
                              current.move(to: start, records: evidence.sleeps.map(\.record), now: referenceNow(Date()))
                        else { return false }
                        wakeTimer = current
                        return true
                    }
                }
            }
            .alert("Check the awake break", isPresented: Binding(
                get: { nightMessage != nil }, set: { if !$0 { nightMessage = nil } }
            )) { Button("OK", role: .cancel) { } } message: {
                Text(nightMessage ?? "")
            }
            .sheet(item: presentationSheet(recording: false), content: sheetContent)
            .fullScreenCover(item: presentationSheet(recording: true), content: sheetContent)
            .sheet(item: $datePicker) { destination in
                HomeDatePicker(destination: destination, onSelect: select)
                    .environment(\.calendar, destination.calendar)
                    .environment(\.timeZone, destination.calendar.timeZone)
            }
            .homeCoachSheet(item: $coach, orchestrator: orchestrator, onDismiss: { restoreCoachFocus += 1 }) { key in
                refreshCoach(key)
            }
            .alert("Record unavailable", isPresented: $unavailable) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("This record or its linked wake changed. Review the current records in Day Detail and try again.")
            }
            .onAppear(perform: loadOnAppear)
            .onChange(of: refreshRequest) { _ in retryRefresh() }
            .onReceive(observationChanges) { _ in refreshObservations() }
            .onReceive(clockChanges) { change in
                clock = Date()
                if change.name == .babyProfileDidChange { awakeObservation = nil }
                let localCalendar = DaytimeReviewWindow.capture(.autoupdatingCurrent)
                if localCalendar != calendar {
                    calendar = localCalendar
                    select(day: nil)
                }
                refreshObservations(force: true)
            }
            .task(id: ClockKey(active: isTabActive && scenePhase == .active, wakeStart: wakeTimer?.start)) { @MainActor in
                guard isTabActive && scenePhase == .active else { return }
                clock = Date()
                while !Task.isCancelled {
                    let elapsed = Date().timeIntervalSince(wakeTimer?.start ?? Date(timeIntervalSince1970: 0))
                    let remaining = 60 - elapsed.truncatingRemainder(dividingBy: 60)
                    do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
                    clock = Date()
                }
            }
    }

    private var greeting: some View {
        let name = parentName.split(whereSeparator: \.isWhitespace).first.map(String.init)
            ?? String(localized: "there")
        let text = HomeGreeting.text(name: name, at: referenceNow(clock), calendar: calendar)
        return VStack(alignment: .leading, spacing: 5) {
            Text(text)
                .homeFont(16, weight: .medium, relativeTo: .headline)
                .foregroundStyle(HomeColor.ink)
                .padding(.trailing, homeTourStep != nil && homeTourStep != .tab ? 98 : 0)
                .accessibilityIdentifier("home.greeting")
            Text("A little more in tune, every day.")
                .homeFont(12, relativeTo: .footnote)
                .foregroundStyle(HomeColor.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var observationChanges: some Publisher<Notification, Never> {
        let names: [Notification.Name] = [.sleepRecordsDidChange, .dailyWakeRecordsDidChange,
                                         .observationProvenanceDidChange, .secureDataStoreDidChange]
        return Publishers.MergeMany(names.map { NotificationCenter.default.publisher(for: $0) })
            .receive(on: RunLoop.main)
    }

    private var clockChanges: some Publisher<Notification, Never> {
        let names: [Notification.Name] = [.babyProfileDidChange, .NSSystemTimeZoneDidChange,
                                         .NSCalendarDayChanged, .sleepStillSleepingConfirmed,
                                         UIApplication.significantTimeChangeNotification, UIApplication.didBecomeActiveNotification]
        return Publishers.MergeMany(names.map { NotificationCenter.default.publisher(for: $0) })
            .receive(on: RunLoop.main)
    }

    private func loadOnAppear() {
        _ = sleepPersistence.storage.pruneRecoveryArchives()
        _ = SleepWakeTimeWorkflow.resumePending(now: Date(), wakePersistence: wakePersistence,
                                               sleepPersistence: sleepPersistence)
        orchestrator.loadCachedLLMResponse()
        refreshObservations(force: true)
    }

    private func referenceNow(_ date: Date) -> Date {
        #if DEBUG && targetEnvironment(simulator)
        if TodayPlanUITestFixture.enabled { return TodayPlanUITestFixture.now }
        if HeroUITestFixture.enabled { return HeroUITestFixture.now }
        if HomeCardTestFixture.enabled { return HomeCardTestFixture.now }
        #endif
        return date
    }

    private func currentForecast(at now: Date) -> HomePlanForecast {
        #if DEBUG && targetEnvironment(simulator)
        if let forecast = TodayPlanUITestFixture.forecast() { return forecast }
        #endif
        return orchestrator.homeForecast(at: now, calendar: calendar)
    }

    private func makePlan(_ evidence: LearningEvidenceSnapshot, at now: Date, calendar: Calendar, day: Date?,
                          forecast: HomePlanForecast) -> HomePlanPresentation {
        HomePlanPresentation(evidence: evidence, evaluation: sleepEvaluation(at: now, calendar: calendar),
                             selectedDay: day, forecast: forecast)
    }

    private func sleepEvaluation(at now: Date, calendar: Calendar) -> SleepEvaluation {
        SleepEvaluation(now: now, calendar: calendar, routine: .load(defaults: SecureDataStore.shared),
                        confirmation: sleepConfirmation, instant: .now, awakeObservation: awakeObservation)
    }

    private func select(day: Date?) {
        selectedDay = day
        selection = nil
        selectionDay = nil
        update = nil
        coach = nil
        savedNap = nil
    }

    private func presentationSheet(recording fullScreen: Bool) -> Binding<ActiveSheet?> {
        Binding(get: {
            guard let sheet = activeSheet, sheet.usesFullScreenCover == fullScreen else { return nil }
            return sheet
        }, set: { value in
            if let value { activeSheet = value }
            else if activeSheet?.usesFullScreenCover == fullScreen {
                if case .dayDetail? = activeSheet, update?.surface == .dayDetail { update = nil }
                activeSheet = nil
            }
        })
    }

    private func sheetContent(_ sheet: ActiveSheet) -> some View {
        let now = referenceNow(Date())
        let wakes = evidence.wakes.map(\.record)
        let wake = DailyWakeRecord.uniqueObservation(in: wakes, on: now, at: now, calendar: calendar)
        let suggestion = SleepRoutine.load(defaults: SecureDataStore.shared)?.wake(on: now, calendar: calendar) ?? now
        return SleepListSheetRouter(sheet: sheet, records: evidence.sleeps.map(\.record),
            todayWakeTime: wake?.wakeTime, defaultWakeTime: suggestion, onRecordUpsert: { upsert($0, from: sheet) },
            onNightCompletion: completeNight, onBackfilledNight: saveBackfilledNight,
            onBreakSaved: { upsert($0, from: sheet) }, onDeleteRecords: deleteRecords,
            onWakeTimeSave: saveWakeTime, onWakeCorrectionSave: saveMorningWakeCorrection,
            update: $update, retryRefresh: retryRefresh, onHistoricalWakeSaved: refreshAfterHistoricalWake)
    }

    private func perform(_ action: HomePlanPresentation.Action, in plan: HomePlanPresentation) {
        switch action {
        case .addNap: activeSheet = .addSleep(editing: nil, defaultDate: Date())
        case .addNapInWindow(let window):
            guard plan.awakeWindows.contains(window) else { return }
            activeSheet = .addNapInWindow(window)
        case .addHistoricalSleep: activeSheet = .addHistoricalSleep(.init(day: plan.day, calendar: plan.calendar))
        case .recordNight:
            activeSheet = plan.isEmptyToday ? .addNightSleep(defaultDate: Date()) :
                .backfillNight(day: plan.day, calendar: plan.calendar)
        case .details(let day): openDetail(day, calendar: plan.calendar)
        case .recordWake:
            activeSheet = plan.isEmptyHistoricalDay ? .historicalWake(.init(day: plan.day, calendar: plan.calendar)) : .wakeTime()
        case .stillAwake:
            let evaluation = sleepEvaluation(at: referenceNow(Date()), calendar: plan.calendar)
            guard let observation = RecordingSubmission.confirmStillAwake(on: plan.day, evaluation: evaluation,
                                                                          defaults: SecureDataStore.shared) else {
                refreshObservations(force: true)
                return
            }
            awakeObservation = observation
            selection = nil
            clock = Date()
        case .confirmWake:
            if let timer = wakeTimer, plan.assessment.reminderNight?.id == timer.parent.id {
                nightMessage = "If this was the morning wake, tap Undo wake first. If your baby went back to sleep, tap Back asleep."
                return
            }
            let association = plan.assessment.reminderNight.map {
                AssociatedHomeWake(night: $0, morning: plan.day, calendar: plan.calendar)
            }
            activeSheet = .wakeTime(association: association)
        case .editWake(let id):
            guard let context = MorningWakeCorrectionContext.load(wakeID: id, at: plan.now, calendar: plan.calendar),
                  plan.calendar.isDate(context.day, inSameDayAs: plan.day) else {
                unavailable = true
                return
            }
            activeSheet = .wakeCorrection(MorningWakeCorrectionDraft(context: context))
        case .editNap(let id):
            withRecord(id, in: plan) { .addSleep(editing: $0, defaultDate: $0.date) }
        case .addBreak(let id):
            withRecord(id, in: plan) { .addBreak(parentID: $0.id) }
        case .finishNap(let id):
            withRecord(id, in: plan) { .finishNap(parent: $0) }
        case .endNight(let id, let review):
            guard wakeTimer?.parent.id != id else {
                nightMessage = "Resolve the waking on today’s plan before ending this night."
                return
            }
            withRecord(id, in: plan) {
                if !$0.isOngoing { return .addSleep(editing: $0, defaultDate: $0.date) }
                return .endSleep(parent: $0, review: review || plan.assessment.active?.elapsed == nil)
            }
        }
    }

    private func validUndo(for plan: HomePlanPresentation) -> HomeSleepUndo? {
        guard let undo = sleepUndo, !plan.isHistorical, wakeTimer == nil,
              undo.isCurrent(in: evidence, at: Date()) else { return nil }
        return undo
    }

    private func undoFinishAction(_ undo: HomeSleepUndo?) -> (() -> Void)? {
        guard let undo, !undo.isBreak else { return nil }
        return { applyUndo(undo) }
    }

    private func applyUndo(_ undo: HomeSleepUndo) {
        guard sleepUndo?.recordID == undo.recordID, undo.apply(at: Date(), persistence: sleepPersistence) else {
            sleepUndo = nil
            unavailable = true
            refreshObservations(force: true)
            return
        }
        if let start = undo.breakStart, let night = sleepPersistence.load()?.first(where: { $0.id == undo.parentID }) {
            wakeTimer = HomeWakeTimer(parent: night, start: start)
        }
        savedNap = nil
        sleepUndo = nil
        returnToCurrentSleep()
    }

    // The changed arc and inline Undo replace the blocking save panel for quick actions.
    private func returnToCurrentSleep() {
        selection = nil
        selectionDay = nil
        selectedDay = nil
        update = nil
        pending = nil
        clock = Date()
        refreshObservations(force: true)
    }

    /// The morning reminder may replace the live arc before this wake has been resolved.
    private func pendingWake(_ timer: HomeWakeTimer, record: SleepRecord, plan: HomePlanPresentation) -> some View {
        let time = HomeDateFormat(calendar: plan.calendar, locale: locale).dashboardTime(timer.start)
        let controls = dynamicType.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 8) {
            Button { performNight(.editWake, record: record, plan: plan) } label: {
                Label("Awake since \(time)", systemImage: "pencil")
                    .homeFont(15, weight: .semibold).foregroundStyle(HomeColor.heading).frame(minHeight: 44)
            }
            Text("If this was the morning wake, undo the timer and record the wake time below.")
                .homeFont(13).foregroundStyle(HomeColor.muted)
            controls {
                Button("Undo wake") { performNight(.discard, record: record, plan: plan) }
                    .buttonStyle(HomeActionStyle())
                    .accessibilityIdentifier("home.plan.undoWake")
                Button("Back asleep") { performNight(.backAsleep, record: record, plan: plan) }
                    .buttonStyle(HomeActionStyle(primary: true))
                    .disabled(plan.now.timeIntervalSince(timer.start) < 60)
                    .accessibilityIdentifier("home.plan.backAsleep")
            }
        }
        .padding(14)
        .modifier(HomeCardSurface())
    }

    private func performNight(_ action: HomeNightAction, record: SleepRecord, plan: HomePlanPresentation) {
        let now = referenceNow(Date())
        guard let current = sleepPersistence.load()?.first(where: { $0.id == record.id }),
              SleepRecordVersion(record).matches(current), current.isOngoing else {
            unavailable = true
            refreshObservations(force: true)
            return
        }
        switch action {
        case .begin:
            guard wakeTimer == nil, current.date <= now else { return }
            sleepUndo = nil
            wakeTimer = HomeWakeTimer(parent: current, start: now)
            clock = now
        case .editWake:
            if wakeTimer?.awaitingRetry == true {
                nightMessage = "Retry saving this wake or undo it before changing the time."
            } else { editingWakeStart = wakeTimer != nil }
        case .discard:
            guard wakeTimer?.discard(using: sleepPersistence) == true else {
                nightMessage = "This waking may already be saved. Tap Back asleep to finish saving, then use Undo."
                return
            }
            wakeTimer = nil
            clock = now
        case .backAsleep:
            guard var timer = wakeTimer, timer.matches(current) else { return }
            switch timer.finish(at: now, using: sleepPersistence) {
            case .success(let pause):
                wakeTimer = nil
                sleepUndo = HomeSleepUndo.capture(pause, previous: current, now: now, persistence: sleepPersistence)
                returnToCurrentSleep()
            case .failure(let error):
                wakeTimer = timer
                nightMessage = error.localizedDescription
            }
        case .undoBreak:
            if let undo = validUndo(for: plan), undo.isBreak { applyUndo(undo) }
        case .addEarlier:
            perform(.addBreak(record.id), in: plan)
        case .endSleep:
            guard wakeTimer == nil else {
                nightMessage = "If this was the morning wake, tap Undo wake and then End Sleep. If your baby fell asleep again, tap Back asleep."
                return
            }
            perform(.endNight(record.id, review: false), in: plan)
        case .details:
            openDetail(plan.day, calendar: plan.calendar)
        }
    }

    private func withRecord(_ id: UUID, in plan: HomePlanPresentation, destination: (SleepRecord) -> ActiveSheet) {
        let records = sleepPersistence.load()?.filter { $0.id == id } ?? []
        guard records.count == 1, let record = records.first,
              let displayed = evidence.sleeps.first(where: { $0.record.id == id })?.record,
              SleepRecordVersion(displayed).matches(record),
              plan.calendar.isDate(record.date, inSameDayAs: plan.day) else {
            unavailable = true
            return
        }
        activeSheet = destination(record)
    }

    private func openDetail(_ day: Date, calendar: Calendar) {
        activeSheet = .dayDetail(SelectedDay(day: day, calendar: calendar))
    }

    private func openCoach(_ plan: HomePlanPresentation, selection: HomePlanPresentation.Selection) {
        guard let event = plan.coachEvent(for: selection), let profile else { return }
        let copy = HomePlanCopy(plan: plan, format: HomeDateFormat(calendar: plan.calendar, locale: locale))
        let title: String
        switch event.kind {
        case .wake: title = String(localized: "About this morning wake")
        case .nap: title = String(localized: "About this nap")
        case .night:
            if plan.isMissingNightContext(selection) { title = copy.coachTitle(selection) }
            else if event.state == .expected { title = String(localized: "About this bedtime") }
            else { title = String(localized: "About this night") }
        }
        coach = HomeCoachDestination(request: .init(plan: plan, evidence: evidence, profile: profile, event: event),
                                     title: title, subtitle: copy.coachSubtitle(selection))
    }

    private func refreshCoach(_ key: ScopedSleepGuidance.Key) -> ScopedSleepGuidance.Request? {
        let latest = adapter.snapshot(calendar: key.calendar)
        let now = referenceNow(Date())
        let plan = makePlan(latest, at: now, calendar: key.calendar, day: key.day, forecast: currentForecast(at: now))
        guard case .sleep(let id) = key.scope, let event = plan.event(id: id) else { return nil }
        if event.state == .missing, !plan.isMissingNightContext(.event(id)) { return nil }
        return .init(plan: plan, evidence: latest, profile: .init(SecureDataStore.shared), event: event)
    }

    // Keep the existing editors, their acknowledgement rules and their write paths.
    private func upsert(_ record: SleepRecord, from sheet: ActiveSheet) -> Bool {
        if let timer = wakeTimer, record.kind == .break, record.parentNapID == timer.parent.id,
           (record.observedEnd ?? .distantFuture) > timer.start { return false }
        if case .finishNap(let parent) = sheet {
            let now = Date()
            guard sleepPersistence.saveRecording(record, now: now) else { return false }
            sleepUndo = HomeSleepUndo.capture(record, previous: parent, now: now, persistence: sleepPersistence)
            let number = makePlan(evidence, at: referenceNow(now), calendar: calendar, day: parent.date, forecast: .init())
                .naps.first { $0.recordID == parent.id }?.number
            savedNap = number.map { "Nap \($0) saved" } ?? "Nap saved"
            returnToCurrentSleep()
            return true
        }
        let parentDate = record.parentNapID.flatMap { id in evidence.sleeps.first { $0.record.id == id }?.record.date }
        return saveChange(.sleep(record.kind), on: parentDate ?? record.date, accepted: { $0 }) {
            if case .addNapInWindow(let window) = sheet {
                let evaluation = sleepEvaluation(at: Date(), calendar: window.calendar)
                let saved = window.saveNap(record, using: sleepPersistence, evaluation: evaluation)
                if saved { selection = nil }
                return saved
            }
            return sleepPersistence.saveRecording(record)
        }
    }

    private func completeNight(_ record: SleepRecord) -> NightSleepCompletionResult {
        saveChange(.sleep(.nightSleep), on: record.date, accepted: \.succeeded) {
            NightSleepCompletion(submitted: record, now: Date(), calendar: record.recordingCalendar ?? .current,
                                 sleepPersistence: sleepPersistence, wakePersistence: wakePersistence).execute()
        }
    }

    private func saveBackfilledNight(_ record: SleepRecord, linkMorningWake: Bool) -> NightSleepCompletionResult {
        saveChange(.sleep(.nightSleep), on: record.date, accepted: \.succeeded) {
            BackfilledNightRecording(submitted: record, now: Date(), sleepPersistence: sleepPersistence,
                                     wakePersistence: wakePersistence).execute(linkMorningWake: linkMorningWake)
        }
    }

    private func deleteRecords(_ ids: Set<UUID>) {
        _ = saveChange(.deletion, accepted: { $0 }) { sleepPersistence.delete(ids: ids) }
    }

    private func saveWakeTime(_ time: Date, capture: WakeObservationCapture?,
                              operation: HomeWakeOperation, calendar: Calendar) -> String? {
        #if DEBUG && targetEnvironment(simulator)
        if HomeCardTestFixture.enabled && ProcessInfo.processInfo.environment["HOME_WAKE_SAVE_FAIL"] == "1" {
            return "Saving did not finish. Review your wake time and try again."
        }
        #endif
        return saveChange(.morningWake, on: time, accepted: { $0 == nil }) {
            let result = SleepWakeTimeWorkflow(selectedWakeTime: time, now: Date(), calendar: calendar,
                wakeRecords: evidence.wakes.map(\.record), sleepRecords: evidence.sleeps.map(\.record),
                wakePersistence: wakePersistence, sleepPersistence: sleepPersistence,
                capture: capture, homeOperation: operation).execute()
            if let recovery = result.historicalRecovery { return recovery.message }
            if let error = result.homeError { return error }
            if result.wakePersistenceSucceeded && result.evidencePublicationSucceeded &&
                (result.closedNightRecord == nil || result.sleepPersistenceSucceeded) { return nil }
            return "Saving did not finish. Review your wake time and try again."
        }
    }

    private func saveMorningWakeCorrection(_ draft: MorningWakeCorrectionDraft, time: Date,
                                            confirmation: MorningWakeCorrectionConfirmation?) -> MorningWakeCorrectionOutcome {
        saveChange(.morningWake, on: draft.context.day, accepted: { $0 == .saved }) {
            draft.submit(time, confirmation: confirmation, at: referenceNow(Date()), calendar: .current)
        }
    }

    private func saveChange<Result>(_ subject: HomePlanUpdate.Subject, on savedDate: Date? = nil,
                                    accepted: (Result) -> Bool, operation: () -> Result) -> Result {
        let before = adapter.snapshot(calendar: calendar)
        let now = referenceNow(Date())
        let evaluation = sleepEvaluation(at: now, calendar: calendar)
        let forecast = currentForecast(at: now)
        let result = operation()
        let after = adapter.snapshot(calendar: calendar)
        if accepted(result) {
            presentUpdate(subject, on: savedDate, before: before, after: after, evaluation: evaluation, forecast: forecast)
        }
        refreshObservations(after)
        return result
    }

    private func refreshAfterHistoricalWake(_ before: LearningEvidenceSnapshot, on savedDay: Date) {
        let after = adapter.snapshot(calendar: calendar)
        let now = referenceNow(Date())
        presentUpdate(.morningWake, on: savedDay, before: before, after: after, evaluation: sleepEvaluation(at: now, calendar: calendar),
                      forecast: currentForecast(at: now))
        refreshObservations(after)
    }

    private func presentUpdate(_ subject: HomePlanUpdate.Subject, on savedDate: Date? = nil,
                               before: LearningEvidenceSnapshot, after: LearningEvidenceSnapshot,
                               evaluation: SleepEvaluation, forecast: HomePlanForecast) {
        let surface: HomePlanUpdate.Surface
        let activeDay: Date?
        if case .dayDetail(let selected)? = activeSheet {
            surface = .dayDetail
            activeDay = selected.day
        } else {
            surface = .home
            activeDay = selectedDay
        }
        let calendar = evaluation.calendar
        let readable = before.storageIsReadable && after.storageIsReadable
        let affectedDays = readable ? HomePlanUpdate.changedDays(before: before, after: after, calendar: calendar) : []
        let fallbackDay = calendar.startOfDay(for: savedDate ?? activeDay ?? evaluation.now)
        var transaction = HomePlanUpdate(id: UUID(), surface: surface, subject: subject,
                                         days: affectedDays.isEmpty ? [fallbackDay] : affectedDays, calendar: calendar)
        let revision = ScopedSleepGuidance.Request.revision(after)
        if !readable {
            transaction.result = .unavailable(canRetry: false)
            pending = nil
        } else if revision == ScopedSleepGuidance.Request.revision(before) {
            transaction.result = .complete([], guidanceNeedsRefresh: false)
            pending = nil
        } else {
            pending = PendingUpdate(id: transaction.id, before: before, forecast: forecast, evaluation: evaluation,
                                    profile: .init(SecureDataStore.shared), revision: revision)
        }
        update = transaction
    }

    private func refreshObservations(_ observations: LearningEvidenceSnapshot? = nil, force: Bool = false) {
        let latest = observations ?? adapter.snapshot(calendar: calendar)
        let revision = ScopedSleepGuidance.Request.revision(latest)
        let currentProfile = ScopedSleepGuidance.Profile(SecureDataStore.shared)
        let changedScope = profile != nil && profile != currentProfile
        // A settling-only edit invalidates Undo without changing the planner revision.
        if let undo = sleepUndo, !undo.isCurrent(in: latest, at: Date()) { sleepUndo = nil }
        guard force || changedScope || revision != evidenceRevision else {
            if !forecastsPending { finishRefresh() }
            return
        }
        if changedScope {
            pending = nil
            awakeObservation = nil
            wakeTimer = nil
            sleepUndo = nil
            select(day: nil)
        }
        if let timer = wakeTimer, latest.storageIsReadable,
           !latest.sleeps.contains(where: { timer.matches($0.record) }) {
            wakeTimer = nil
            editingWakeStart = false
        }
        if let observation = awakeObservation {
            let evaluation = sleepEvaluation(at: referenceNow(Date()), calendar: calendar)
            let assessment = SleepStateCalculator.assess(records: latest.sleeps.map(\.record),
                                                         wakes: latest.wakes.map(\.record), evaluation: evaluation)
            if assessment.awakeConfirmedAt != observation.date {
                awakeObservation = nil
            }
        }
        if changedScope || revision != evidenceRevision {
            coach = nil
            orchestrator.invalidateScopedGuidance()
        }
        profile = currentProfile
        evidence = latest
        evidenceRevision = revision
        forecastsPending = true
        generationCoalescer.request {
            #if DEBUG && targetEnvironment(simulator)
            if let update, update.result == nil, pending?.id == update.id,
               TodayPlanUITestFixture.holdRefreshForScreenshot(then: regenerateForecasts) { return }
            #endif
            regenerateForecasts()
        }
    }

    private func regenerateForecasts() {
        orchestrator.generate(now: referenceNow(Date()), confirmation: sleepConfirmation)
        forecastsPending = false
        if let coach, let estimate = coach.request.event?.estimate,
           refreshCoach(coach.request.key)?.event?.estimate != estimate {
            self.coach = nil
        }
        finishRefresh()
    }

    private func retryRefresh() {
        guard var update, pending?.id == update.id else { return }
        update.result = nil
        self.update = update
        refreshObservations(force: true)
    }

    private func finishRefresh() {
        guard let pending, pending.profile == profile else { return }
        guard var update, update.id == pending.id else { self.pending = nil; return }
        guard update.result == nil else { return }
        guard evidence.storageIsReadable else {
            update.result = .unavailable(canRetry: true)
            self.update = update
            return
        }
        guard pending.revision == evidenceRevision else {
            self.pending = nil
            self.update = nil
            return
        }
        let latestForecast = currentForecast(at: referenceNow(Date()))
        var beforeEvaluation = pending.evaluation
        beforeEvaluation.instant = .now
        var afterEvaluation = beforeEvaluation
        afterEvaluation.confirmation = sleepConfirmation
        afterEvaluation.awakeObservation = awakeObservation
        let changes = update.days.flatMap { day in
            let before = HomePlanPresentation(evidence: pending.before, evaluation: beforeEvaluation,
                                              selectedDay: day, forecast: pending.forecast)
            let after = HomePlanPresentation(evidence: evidence, evaluation: afterEvaluation,
                                             selectedDay: day, forecast: latestForecast)
            return HomePlanChange.changes(from: before, to: after)
        }
        // The save invalidated scoped guidance. The existing on-demand path owns its next result.
        update.result = .complete(changes, guidanceNeedsRefresh: true)
        self.update = update
        self.pending = nil
    }
}

private struct HomeNightWakeEditor: View {
    let timer: HomeWakeTimer
    let now: Date
    let save: (Date) -> Bool
    @State private var start: Date
    @State private var invalid = false
    @Environment(\.dismiss) private var dismiss

    init(timer: HomeWakeTimer, now: Date, save: @escaping (Date) -> Bool) {
        self.timer = timer
        self.now = max(now, timer.start)
        self.save = save
        _start = State(initialValue: timer.start)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    DatePicker("Woke up", selection: $start, in: timer.nightStart...now)
                        .datePickerStyle(.wheel)
                        .accessibilityIdentifier("home.plan.wakeStart")
                    if invalid {
                        Text("Choose a time after the last awake break and within this night.")
                            .homeFont(14).foregroundStyle(HomeColor.warm)
                    }
                    Button("Save wake time") {
                        if save(start) { dismiss() } else { invalid = true }
                    }.buttonStyle(HomeActionStyle(primary: true, minHeight: 46))
                }.padding(20)
            }
            .background(HomeColor.stage.ignoresSafeArea())
            .navigationTitle("Awake since").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }.tint(HomeColor.accent).presentationDetents([.height(434), .large])
    }
}

private struct HomeDatePicker: View {
    struct Destination: Identifiable {
        let id = UUID()
        let day: Date
        let today: Date
        let now: Date
        let calendar: Calendar
    }

    let destination: Destination
    let onSelect: (Date?) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var date: Date

    init(destination: Destination, onSelect: @escaping (Date?) -> Void) {
        self.destination = destination
        self.onSelect = onSelect
        _date = State(initialValue: destination.day)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Choose a sleep day")
                        .homeFont(20, weight: .semibold, relativeTo: .title3)
                        .foregroundStyle(HomeColor.heading)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Button("Close") { dismiss() }.frame(minHeight: 44)
                        .homeFont(13, weight: .semibold, relativeTo: .subheadline)
                }
                HStack(spacing: 8) {
                    Button("Today") { choose(nil) }
                        .buttonStyle(HomeActionStyle())
                        .accessibilityIdentifier("home.date.today")
                    Button("Yesterday") {
                        choose(destination.calendar.date(byAdding: .day, value: -1, to: destination.today))
                    }
                    .buttonStyle(HomeActionStyle())
                    .accessibilityIdentifier("home.date.yesterday")
                }
                if dynamicType.isAccessibilitySize { picker.datePickerStyle(.compact) }
                else { picker.datePickerStyle(.graphical) }
                Button("Show day") { choose(date) }
                    .buttonStyle(HomeActionStyle(primary: true))
                    .accessibilityIdentifier("home.date.show")
            }
            .foregroundStyle(HomeColor.ink)
            .padding(16)
        }
        .accessibilityIdentifier("home.date.picker")
        .background(HomeColor.card.ignoresSafeArea())
        .tint(HomeColor.accent)
    }

    private var picker: some View {
        DatePicker("Date", selection: $date, in: ...destination.now, displayedComponents: .date)
            .accessibilityIdentifier("home.date.calendar")
    }

    private func choose(_ day: Date?) {
        let normalized = day.map { destination.calendar.startOfDay(for: $0) }
        onSelect(normalized == destination.today ? nil : normalized)
        dismiss()
    }
}

extension Color {
    static let sleepBackground = Color("sleepBackground")
       static let sleepInk        = Color("sleepInk")
       static let sleepMuted      = Color("sleepMuted")
       static let sleepPurple     = Color("sleepPurple")
       static let sleepPurpleDeep = Color("sleepPurpleDeep")
       static let sleepLilac      = Color("sleepLilac")
       static let sleepCloud      = Color("sleepCloud")
       static let sleepWarmCard   = Color("sleepWarmCard")
       static let sleepStroke = Color("sleepStroke")


    init(hex: Int, opacity: Double = 1) {
        self.init(
            .sRGB,
            red:     Double((hex >> 16) & 0xff) / 255,
            green:   Double((hex >>  8) & 0xff) / 255,
            blue:    Double( hex         & 0xff) / 255,
            opacity: opacity
        )
    }
}

// MARK: - Notifications

extension Notification.Name {
    static let sleepRecordsDidChange     = Notification.Name("sleepRecordsDidChange")
    static let dailyWakeRecordsDidChange = Notification.Name("dailyWakeRecordsDidChange")
    static let babyProfileDidChange      = Notification.Name("babyProfileDidChange")   // ← YENİ

}
