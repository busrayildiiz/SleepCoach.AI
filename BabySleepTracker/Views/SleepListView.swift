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
    @SecureStorage("parentName") private var parentName: String = ""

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

    init(sleepConfirmation: Binding<StillSleepingConfirmation?>, update: Binding<HomePlanUpdate?>, refreshRequest: UUID?) {
        _sleepConfirmation = sleepConfirmation
        _update = update
        self.refreshRequest = refreshRequest
    }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width <= 370
            let now = referenceNow(max(clock, Date()))
            let forecast = forecastsPending ? HomePlanForecast() : currentForecast(at: now)
            let plan = makePlan(evidence, at: now, calendar: calendar, day: selectedDay, forecast: forecast)
            let selected = plan.selection(selectionDay == plan.day ? selection : nil)
            ScrollView(showsIndicators: false) {
                VStack(spacing: compact ? 11 : 12) {
                    #if DEBUG && targetEnvironment(simulator)
                    if TodayPlanUITestFixture.showsTestBanner || HeroUITestFixture.enabled || HomeCardTestFixture.enabled {
                        Text("TEST FIXTURE — NOT A PREDICTION").font(.caption2).foregroundStyle(HomeColor.muted)
                    }
                    #endif
                    greeting.padding(.horizontal, 6).padding(.bottom, 2)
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
                                  restoreCoachFocus: restoreCoachFocus)
                    HomeSleepOverviewCard(plan: plan, compact: compact) { openDetail(plan.day, calendar: plan.calendar) }
                }
                .padding(.horizontal, compact ? 8 : 13)
                .padding(.top, compact ? 16 : 20)
                .padding(.bottom, 14)
                .accessibilityElement(children: .contain)
            }
            .accessibilityIdentifier("home.scroll")
            .accessibilityHidden(!isTabActive)
        }
        .background(HomeColor.stage.ignoresSafeArea())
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
        .task(id: isTabActive && scenePhase == .active) { @MainActor in
            guard isTabActive && scenePhase == .active else { return }
            clock = Date()
            while !Task.isCancelled {
                let remaining = 60 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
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
    }

    private func presentationSheet(recording: Bool) -> Binding<ActiveSheet?> {
        Binding(get: {
            guard let sheet = activeSheet, sheet.isRecording == recording else { return nil }
            return sheet
        }, set: { value in
            if let value { activeSheet = value }
            else if activeSheet?.isRecording == recording {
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
            withRecord(id, in: plan) {
                if !$0.isOngoing { return .addSleep(editing: $0, defaultDate: $0.date) }
                return .endSleep(parent: $0, review: review || plan.assessment.active?.elapsed == nil)
            }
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
        let affectedDays = readable ? changedDays(before: before, after: after, calendar: calendar) : []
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
        guard force || changedScope || revision != evidenceRevision else {
            if !forecastsPending { finishRefresh() }
            return
        }
        if changedScope {
            pending = nil
            awakeObservation = nil
            select(day: nil)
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

    private func changedDays(before: LearningEvidenceSnapshot, after: LearningEvidenceSnapshot, calendar: Calendar) -> [Date] {
        struct Observation: Hashable {
            let value: String
            let day: Date
            var wake = false
        }
        func observations(_ snapshot: LearningEvidenceSnapshot) -> Set<Observation> {
            let parents = Dictionary(snapshot.sleeps.map { ($0.record.id, $0.record.date) },
                                     uniquingKeysWith: { first, _ in first })
            let sleep = snapshot.sleeps.map { entry in
                let date = entry.record.parentNapID.flatMap { parents[$0] } ?? entry.record.date
                return Observation(value: LearningEvidenceIdentity.sleep(entry), day: calendar.startOfDay(for: date))
            }
            let wake = snapshot.wakes.map { entry in
                Observation(value: LearningEvidenceIdentity.wake(entry),
                            day: calendar.startOfDay(for: entry.record.day), wake: true)
            }
            return Set(sleep + wake)
        }
        let priorRecords = observations(before)
        let currentRecords = observations(after)
        let changes = priorRecords.symmetricDifference(currentRecords)
        let observedDays = Set(priorRecords.union(currentRecords).map(\.day))
        let precedingDays = changes.filter(\.wake).compactMap { change in
            calendar.date(byAdding: .day, value: -1, to: change.day).flatMap { observedDays.contains($0) ? $0 : nil }
        }
        return Set(changes.map(\.day) + precedingDays).sorted()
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
