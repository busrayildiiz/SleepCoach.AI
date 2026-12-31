import SwiftUI
import Combine
#if DEBUG && targetEnvironment(simulator)
import CoreFoundation
#endif

struct TodayPlanCard: View {
    let plan: HomePlanPresentation
    let selection: HomePlanPresentation.Selection
    let compact: Bool
    var explanation: PlanExplanation? = nil
    let onSelect: (HomePlanPresentation.Selection?) -> Void
    let onAction: (HomePlanPresentation.Action) -> Void
    let onDate: () -> Void
    let onToday: () -> Void
    let onCoach: () -> Void
    let night: HomeNightSession?
    let onNight: (HomeNightAction) -> Void
    let onUndoFinish: (() -> Void)?
    let savedNap: String?

    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.homeTourCoachAwake) private var tourAwake
    @State private var coachAwake = false
    @State private var showCoachHint = false
    @State private var showAwake = false
    @AccessibilityFocusState private var coachFocused: Bool
    var restoreCoachFocus = 0

    private var copy: HomePlanCopy { .init(plan: plan, format: .init(calendar: plan.calendar, locale: locale)) }
    private var prediction: HomePlanPresentation.Event? { plan.prediction(for: selection) }
    private var horizon: HomeHorizonArt? {
        guard plan.readable, !plan.isHistorical, !plan.isEmptyDay else { return nil }
        return HomeHorizonArt(night: night != nil || plan.assessment.active?.record.kind == .nightSleep,
                              prediction: plan.assessment.active == nil,
                              twilight: plan.isBedtimeWindow(selection) || plan.needsNightRecord)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if let night {
                HomeNightView(night: night, format: copy.format, onAction: onNight)
                coachButton.padding(.top, 12)
            } else {
                planContent
            }
            if plan.readable, let explanation, explanation.day == plan.day, !plan.isHistorical, !plan.isEmptyDay {
                PlanExplanationDisclosure(plan: explanation).padding(.top, 6)
            }
        }
        .padding(.horizontal, compact ? 12 : 16)
        .padding(.vertical, compact ? 14 : 16)
        .modifier(HomeCardSurface(horizon: horizon))
        .onChange(of: plan.day) { _ in showAwake = false; showCoachHint = false }
        .onChange(of: selection) { _ in showAwake = false }
        .onChange(of: plan.isEmptyToday) { _ in showCoachHint = false }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.todayPlan")
    }

    @ViewBuilder private var planContent: some View {
        if plan.readable && (plan.isEmptyDay || !plan.isEmpty || plan.nextNap != nil || plan.bedtime.estimate != nil) {
            HomePlanArc(plan: plan, selection: selection, copy: copy, onSelect: onSelect, onAction: onAction,
                        showAwake: $showAwake)
                .padding(.top, 11)
                // Compact Home has 20 pt of total inset per side, History has 29 pt.
                .padding(.horizontal, compact ? 9 : 0)
        } else {
            HomePlanFocus(copy: copy, selection: selection).padding(.vertical, 16)
        }
        if selection != plan.defaultSelection && !selection.isAwakeWindow {
            Button {
                onSelect(nil)
            } label: {
                Text(plan.isHistorical ? "Back to day summary" : "Back to now")
                    .homeFont(14, weight: .medium, relativeTo: .subheadline)
                    .foregroundStyle(HomeColor.accent)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
            .accessibilityIdentifier("home.plan.resetSelection")
        }
        if plan.readable, let context = plan.forecast.localPlan, let message = context.message {
            Label(message, systemImage: "info.circle")
                .font(.footnote).foregroundStyle(HomeColor.muted)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
                .accessibilityIdentifier("home.plan.adaptive")
            #if DEBUG
            if let preview = context.reviewPreview(at: plan.now, usualBedtime: plan.forecast.routineBedtime,
                                                   calendar: plan.calendar) {
                Text(preview).font(.footnote).foregroundStyle(HomeColor.warm).padding(.top, 6)
            }
            #endif
        }
        actions.padding(.top, 8)
        if plan.isEmptyToday {
            Text("Add wake time first to plan today’s naps.")
                .homeFont(12, relativeTo: .footnote)
                .foregroundStyle(HomeColor.muted)
                .padding(.top, 8)
        }
        if plan.isEmptyHistoricalDay {
            historicalEmptyNotice
        } else if plan.isEmptyDay && plan.coachEvent(for: selection) == nil {
            coachButton.homeTourTarget(.coach).padding(.top, 12)
        } else if !selection.isAwakeWindow {
            coachButton.padding(.top, 12)
        }
    }

    private var coachButton: some View {
        let empty = plan.isEmptyToday
        let enabled = plan.coachEvent(for: selection) != nil
        let detail = prediction.flatMap(plan.countdown(for:))
        let title = empty ? "Record a sleep to see coach guidance" : copy.coachTitle(selection)
        let open = tourAwake || coachAwake
        return Button {
            withAnimation(reducedMotion ? nil : .easeInOut(duration: 0.3)) {
                coachAwake = true
                if empty { showCoachHint.toggle() }
            }
            if !empty && enabled { onCoach() }
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    Image("HomeCoachClosed").resizable().scaledToFit().opacity(open ? 0 : 1)
                    Image("HomeCoachOpen").resizable().scaledToFit().opacity(open ? 1 : 0)
                }.frame(width: 32, height: 32).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(detail ?? title).homeFont(12.5, weight: .semibold, relativeTo: .subheadline)
                    if empty && showCoachHint {
                        Text("After you save a nap or night sleep, tap here to see how it affects the plan.")
                            .homeFont(12, relativeTo: .footnote)
                    } else if detail != nil {
                        Text("See coach guidance").homeFont(12, relativeTo: .footnote)
                    } else if !enabled && !empty {
                        Text(copy.coachSubtitle(selection)).homeFont(12, relativeTo: .footnote)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                if enabled || empty {
                    Image(systemName: empty ? (showCoachHint ? "chevron.up" : "chevron.down") : "chevron.right")
                        .font(.caption.bold())
                }
            }
            .foregroundStyle(HomeColor.warm).multilineTextAlignment(.leading)
            .padding(.horizontal, 11).padding(.vertical, empty ? 6 : 9)
            .frame(minHeight: 44)
            .background(HomeColor.coach, in: RoundedRectangle(cornerRadius: 15))
            .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(HomeColor.coachLine).allowsHitTesting(false) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled && !empty)
        .accessibilityLabel([detail, title].compactMap { $0 }.joined(separator: ". "))
        .accessibilityValue(empty ? (showCoachHint ? "After you save a nap or night sleep, tap here to see how it affects the plan." : "Collapsed") : copy.coachSubtitle(selection))
        .accessibilityIdentifier(empty ? "home.plan.emptyCoachNote" : "home.plan.coach")
        .accessibilityFocused($coachFocused)
        .onChange(of: restoreCoachFocus) { _ in coachFocused = true }
    }

    private var historicalEmptyNotice: some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle")
                .homeFont(15, relativeTo: .subheadline)
                .foregroundStyle(HomeColor.warm)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("No sleep records for \(copy.format.day(plan.day))")
                    .homeFont(13, weight: .medium, relativeTo: .subheadline)
                    .foregroundStyle(HomeColor.ink)
                Text("Complete sleep and wake records can help improve estimates.")
                    .homeFont(12, relativeTo: .footnote)
                    .foregroundStyle(HomeColor.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(HomeColor.coach, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(HomeColor.coachLine).allowsHitTesting(false) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.plan.emptyCoachNote")
        .padding(.top, 13)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: compact ? 7 : 10) {
                    titleLabel.fixedSize()
                    Spacer(minLength: 0)
                    dateButton.fixedSize()
                }
                VStack(alignment: .trailing, spacing: 5) {
                    titleLabel.frame(maxWidth: .infinity, alignment: .leading)
                    dateButton
                }
            }
            if night == nil {
                let layout = dynamicType >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) :
                    AnyLayout(HStackLayout(spacing: 5))
                layout {
                    status
                    if dynamicType < .xxLarge { Spacer(minLength: 1) }
                    if let undo = onUndoFinish {
                        Button(action: undo) {
                            Label("Undo finish", systemImage: "arrow.uturn.backward")
                                .homeFont(12, weight: .semibold, relativeTo: .caption)
                                .padding(.vertical, 7).padding(.horizontal, 11)
                                .background(HomeColor.card.opacity(0.84), in: Capsule())
                                .overlay(Capsule().strokeBorder(HomeColor.line))
                                .foregroundStyle(HomeColor.accent)
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("home.plan.undoFinish")
                    } else {
                        statusBadge
                    }
                }
                if let active = plan.assessment.active, active.record.kind == .dayNap, !plan.isHistorical {
                    Button { onAction(.editNap(active.record.id)) } label: {
                        HStack(spacing: 5) {
                            caption
                            Image(systemName: "pencil").font(.caption).foregroundStyle(HomeColor.accent)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("Edit nap start")
                        .accessibilityIdentifier("home.plan.editStart")
                } else { caption }
            }
            if plan.isHistorical {
                backToToday.padding(.top, plan.isEmptyHistoricalDay ? 8 : 0)
            }
        }
    }

    private var statusTitle: String {
        if let savedNap { return savedNap }
        if plan.usualBedtime != nil && plan.assessment.awakeConfirmedAt == nil { return "Has your baby fallen asleep?" }
        guard prediction != nil, let anchor = plan.assessment.anchor else { return copy.heading }
        let elapsed = Int(plan.now.timeIntervalSince(anchor.date) / 60)
        return elapsed >= 30 ? "Awake for " + TimeFormat.minutes(elapsed) : "Awake now"
    }

    @ViewBuilder private var status: some View {
        let title = Text(statusTitle)
            .homeFont(18, weight: .bold, relativeTo: .title3)
            .foregroundStyle(HomeColor.heading)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("home.plan.status")
        if prediction != nil {
            HStack(spacing: 5) {
                title.accessibilityAction(named: showAwake ? "Show estimate" : "Show awake duration") { toggleFocus() }
                Image(systemName: "arrow.left.arrow.right").font(.caption).foregroundStyle(HomeColor.accent)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .onTapGesture { toggleFocus() }
        } else { title }
    }

    private func toggleFocus() {
        guard prediction != nil else { return }
        withAnimation(reducedMotion ? nil : .easeInOut(duration: 0.2)) { showAwake.toggle() }
    }

    private var backToToday: some View {
        let showsContext = !plan.isEmptyHistoricalDay || plan.assessment.active != nil || plan.assessment.anchor != nil
        return Button(action: onToday) {
            Group {
                if showsContext {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            returnContext.fixedSize()
                            Spacer(minLength: 8)
                            Text("Back to today").fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            returnContext
                            Text("Back to today")
                        }
                    }
                } else {
                    Text("Back to today").frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(HomeColor.accent)
            .homeFont(12, relativeTo: .footnote)
            .padding(.horizontal, 13)
            .padding(.vertical, 6)
            .frame(minHeight: plan.isEmptyHistoricalDay ? 46 : 44)
            .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.plan.backToToday")
    }

    @ViewBuilder private var returnContext: some View {
        if plan.isEmptyHistoricalDay {
            HStack(spacing: 6) {
                Circle().fill(HomeColor.warm).frame(width: 6, height: 6).accessibilityHidden(true)
                Text("Today · \(copy.currentStatus)")
            }
        } else {
            Text(copy.currentStatus)
        }
    }

    private var titleLabel: some View {
        HomeSectionLabel(title: night != nil ? "TONIGHT" : (plan.isHistorical ? "DAY RECORDS" : "TODAY’S PLAN"), art: .plan)
    }

    private var dateButton: some View {
        Button(action: onDate) {
            HStack(spacing: 6) {
                Image(systemName: "calendar").foregroundStyle(HomeColor.accent)
                Text(night != nil ? copy.format.night(plan.day) : copy.format.day(plan.day)).foregroundStyle(HomeColor.ink)
                Image(systemName: "chevron.down")
                    .homeFont(9, weight: .bold, relativeTo: .caption)
                    .foregroundStyle(HomeColor.accent)
            }
            .homeFont(12, weight: .medium, relativeTo: .footnote)
            .padding(.horizontal, compact ? 8 : 10)
            .padding(.vertical, 8)
            .frame(minWidth: 44, minHeight: 44)
            .background(HomeColor.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(HomeColor.line).allowsHitTesting(false) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Choose a sleep day, \(copy.format.fullDay(plan.day))"))
        .accessibilityIdentifier("home.plan.date")
    }

    private var caption: some View {
        Text(copy.caption)
            .homeFont(12, relativeTo: .footnote)
            .foregroundStyle(HomeColor.muted)
            .accessibilityIdentifier("home.plan.context")
    }

    @ViewBuilder private var statusBadge: some View {
        if plan.needsNightRecord {
            Text("Needs a check")
                .homeFont(11, weight: .semibold, relativeTo: .caption)
                .foregroundStyle(HomeColor.warm)
                .padding(.vertical, 3)
                .padding(.horizontal, 8)
                .background(HomeColor.breakTile, in: Capsule())
        } else if !plan.isHistorical && plan.assessment.active != nil {
            Label("Live", systemImage: "circle.fill")
                .homeFont(11, relativeTo: .caption)
                .foregroundStyle(HomeColor.live)
                .padding(.vertical, 2)
                .padding(.horizontal, 7)
                .background(HomeColor.liveBackground, in: Capsule())
        }
    }

    private var actions: some View {
        let actions = plan.dashboardActions(for: selection)
        return Group {
            if actions == [.addNap, .recordNight] {
                HomeSleepActionsLayout(forceStack: dynamicType.isAccessibilitySize) {
                    actionButtons(actions, pairedSleepActions: true)
                }
            } else if dynamicType.isAccessibilitySize {
                VStack(spacing: 8) { actionButtons(actions) }
            } else {
                HStack(spacing: 8) { actionButtons(actions) }
            }
        }
    }

    private func actionButtons(_ actions: [HomePlanPresentation.Action], pairedSleepActions: Bool = false) -> some View {
        ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
            let emphasizeNight = plan.isBedtimeWindow(selection) || plan.isMissingNightContext(selection)
            let button = Button { onAction(action) } label: {
                if pairedSleepActions {
                    HStack(spacing: 5) {
                        Image(systemName: action.symbol).accessibilityHidden(true)
                        Text(actionTitle(action)).fixedSize(horizontal: false, vertical: true)
                    }
                    .homeFont(13, weight: .semibold, relativeTo: .footnote)
                } else {
                    Label(actionTitle(action), systemImage: plan.isEmptyToday && action == .addNap ? "moon.stars" : action.symbol)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .buttonStyle(HomeActionStyle(primary: emphasizeNight ? action == .recordNight : index == 0,
                                         minHeight: 46, fillsHeight: pairedSleepActions))
            .accessibilityIdentifier(action.identifier)
            if plan.isEmptyToday && action == .addNap {
                button.homeTourTarget(.nap)
            } else if plan.isEmptyToday && (action == .recordWake || action == .confirmWake) {
                button.homeTourTarget(.wake)
            } else { button }
        }
    }

    private func actionTitle(_ action: HomePlanPresentation.Action) -> LocalizedStringKey {
        if plan.isEmptyHistoricalDay && action == .recordWake { return "Record wake time" }
        if plan.isEmptyToday && (action == .recordWake || action == .confirmWake) { return "Add wake time" }
        return action.title
    }
}

private struct HomeSleepActionsLayout: Layout {
    let forceStack: Bool
    private let spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let idealButtonWidth = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let idealWidth = forceStack ? idealButtonWidth : 2 * idealButtonWidth + spacing
        let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? idealWidth
        let (button, stacked) = arrangement(width: width, subviews: subviews)
        return CGSize(width: width, height: stacked ? 2 * button.height + spacing : button.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (button, stacked) = arrangement(width: bounds.width, subviews: subviews)
        for (index, view) in subviews.enumerated() {
            let x = stacked ? bounds.minX : bounds.minX + CGFloat(index) * (button.width + spacing)
            let y = stacked ? bounds.minY + CGFloat(index) * (button.height + spacing) : bounds.minY
            view.place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                       proposal: ProposedViewSize(width: button.width, height: button.height))
        }
    }

    private func arrangement(width: CGFloat, subviews: Subviews) -> (button: CGSize, stacked: Bool) {
        let halfWidth = max(0, (width - spacing) / 2)
        let stacked = forceStack || subviews.contains { $0.sizeThatFits(.unspecified).width > halfWidth }
        let buttonWidth = stacked ? width : halfWidth
        let proposal = ProposedViewSize(width: buttonWidth, height: nil)
        let height = subviews.map { $0.sizeThatFits(proposal).height }.max() ?? 0
        return (CGSize(width: buttonWidth, height: height), stacked)
    }
}

struct HomePlanFocus: View {
    let copy: HomePlanCopy
    let selection: HomePlanPresentation.Selection

    var body: some View {
        let focus = copy.focus(selection)
        VStack(spacing: 5) {
            Text(focus.title)
                .textCase(.uppercase)
                .tracking(1)
                .homeFont(11, weight: .medium, relativeTo: .caption)
                .foregroundStyle(HomeColor.accent)
            value(focus.value)
                .accessibilityIdentifier("home.plan.focus.value")
            Text(focus.detail)
                .homeFont(12, relativeTo: .footnote)
                .foregroundStyle(HomeColor.muted)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.plan.focus")
    }

    @ViewBuilder private func value(_ value: HomePlanCopy.FocusValue) -> some View {
        switch value {
        case .time(let time):
            Text(time)
                .homeFont(28, weight: .medium, relativeTo: .title)
                .monospacedDigit()
                .foregroundStyle(HomeColor.value)
        case .duration(let minutes):
            HomeDuration(TimeFormat.minutes(minutes), number: 28, unit: 18)
        case .status(let status):
            Text(status)
                .homeFont(copy.plan.isEmptyHistoricalDay ? 17 : 19, weight: copy.plan.isEmptyToday ? .semibold : .medium,
                          relativeTo: .headline)
                .foregroundStyle(copy.plan.isEmptyToday ? HomeColor.heading : copy.plan.isEmptyHistoricalDay ? HomeColor.value : HomeColor.empty)
        case .unconfirmedDuration:
            Text("—").homeFont(16).foregroundStyle(HomeColor.empty)
                .accessibilityLabel(Text("Duration unconfirmed"))
        }
    }
}

struct HomePlanCopy {
    typealias Event = HomePlanPresentation.Event
    typealias Selection = HomePlanPresentation.Selection
    enum FocusValue {
        case time(String)
        case duration(Int)
        case status(String)
        case unconfirmedDuration
    }

    let plan: HomePlanPresentation
    let format: HomeDateFormat

    var heading: String {
        guard plan.readable else { return String(localized: "Sleep records unavailable") }
        if plan.isEmptyToday { return String(localized: "Start with morning wake") }
        guard plan.isHistorical else { return currentStatus }
        if plan.isEmptyHistoricalDay { return String(localized: "No sleep records for this day") }
        if plan.isEmpty { return String(localized: "No sleep records yet") }
        let yesterday = plan.calendar.date(byAdding: .day, value: -1, to: plan.now)
        return yesterday.map { plan.calendar.isDate($0, inSameDayAs: plan.day) } == true
            ? String(localized: "Yesterday’s sleep") : String(localized: "Recorded sleep")
    }

    var currentStatus: String {
        if case .missingNight = plan.assessment.dayBoundary { return String(localized: "Night sleep not recorded") }
        switch plan.assessment.state {
        case .active(let record, _, _):
            if record.kind == .nightSleep { return String(localized: "Sleeping now · Night sleep") }
            return plan.liveNapNumber.map { String(localized: "Sleeping now · Nap \($0)") }
                ?? String(localized: "Sleeping now")
        case .observed: return String(localized: "Awake now")
        case .conflicting: return String(localized: "Records need review")
        case .unconfirmed, .missing:
            if plan.assessment.dayBoundary == .morningWake { return String(localized: "Morning wake not recorded") }
            if plan.assessment.reviewRecord != nil { return String(localized: "Sleep end needs review") }
            return String(localized: "No sleep recorded yet")
        }
    }

    var caption: String {
        if plan.isHistorical { return String(localized: "\(format.fullDay(plan.day)) · Sleep day") }
        if plan.isEmptyToday { return String(localized: "When did your baby wake up today?") }
        if plan.needsNightRecord {
            if let time = plan.assessment.awakeConfirmedAt {
                return String(localized: "Awake confirmed at \(format.time(time))")
            }
            return String(localized: "Night of \(format.night(plan.day))")
        }
        if let active = plan.assessment.active {
            if let confirmed = active.confirmation, active.elapsed == nil {
                return String(localized: "Confirmed at \(format.time(confirmed)) · Elapsed time unavailable")
            }
            let start = format.dashboardTime(active.record.date)
            if !plan.calendar.isDate(active.record.date, inSameDayAs: plan.now) {
                return String(localized: "Since \(start) · \(format.day(active.record.date))")
            }
            return String(localized: "Since \(start)")
        }
        if let anchor = plan.assessment.anchor {
            return String(localized: "Since \(format.dashboardTime(anchor.date))")
        }
        if plan.hasWakeConflict { return String(localized: "Multiple morning wake records need review.") }
        if plan.assessment.dayBoundary == .morningWake,
           let routine = plan.evaluation.routine?.wake(on: plan.day, calendar: plan.calendar), plan.wake.start == nil {
            return String(localized: "Routine wake reference \(format.time(routine))")
        }
        return String(localized: "Record an observed sleep or wake to build the plan.")
    }

    func title(_ event: Event) -> String {
        switch event.kind {
        case .wake: return String(localized: "Morning wake")
        case .nap:
            if event.state == .expected { return String(localized: "Next nap") }
            return event.number.map { String(localized: "Nap \($0)") } ?? String(localized: "Nap")
        case .night:
            switch event.state {
            case .expected: return String(localized: "Expected bedtime")
            case .missing:
                if plan.hasIncompleteNight { return String(localized: "Night sleep") }
                if plan.isEmptyToday { return String(localized: "Expected bedtime") }
                if plan.isEmptyHistoricalDay { return String(localized: "Bedtime") }
                return plan.isHistorical ? String(localized: "Night start") : String(localized: "Bedtime")
            case .recorded, .active, .review: return String(localized: "Night sleep")
            }
        }
    }

    func state(_ event: Event) -> String {
        switch event.state {
        case .recorded: return event.verified ? String(localized: "Verified recording") : String(localized: "Recorded")
        case .active: return String(localized: "In progress")
        case .review: return String(localized: "End unconfirmed")
        case .expected: return event.estimate?.source.homeLabel ?? String(localized: "Estimate")
        case .missing:
            if plan.isEmptyHistoricalDay { return String(localized: "Tap to add") }
            if event.kind == .wake { return plan.hasWakeConflict ? String(localized: "Needs review") : String(localized: "Needs confirmation") }
            if plan.isEmptyToday { return String(localized: "Needs actual wake") }
            if plan.recordingAction(forEndpoint: event) == .recordNight { return String(localized: "Tap to add") }
            if plan.hasIncompleteNight { return String(localized: "Start time missing") }
            return plan.isHistorical ? String(localized: "Not recorded") : String(localized: "Pending")
        }
    }

    func startTime(_ event: Event) -> String {
        if plan.isEmptyToday && event.kind == .night && event.state == .missing { return String(localized: "Pending") }
        guard let start = event.start else { return String(localized: "Not recorded") }
        return (event.state == .expected ? "~" : "") + format.time(start)
    }

    func interval(_ event: Event) -> String {
        guard let start = event.start else { return startTime(event) }
        if let end = event.end { return "\(format.time(start))–\(format.end(end, after: start))" }
        if event.state == .active && event.elapsed != nil {
            return String(localized: "\(format.time(start))–now")
        }
        return startTime(event)
    }

    func focus(_ selection: Selection) -> (title: String, value: FocusValue, detail: String) {
        let unavailable = FocusValue.status(String(localized: "Unavailable"))
        if !plan.readable {
            return (String(localized: "Sleep day"), unavailable,
                    String(localized: "Open the app with protected storage available to see your records."))
        }
        if plan.isEmptyHistoricalDay {
            return (String(localized: "This day"), .status(String(localized: "Start with a record")),
                    String(localized: "Add a sleep or wake time"))
        }
        if case .awake(let window) = selection {
            let end = window.end(at: plan.now)
            let minutes = Int(end.timeIntervalSince(window.start) / 60)
            let until = window.nextSleep == nil ? String(localized: "now") : format.time(end)
            return (String(localized: "Awake time"), .duration(minutes), "\(format.time(window.start))–\(until)")
        }
        if plan.isMissingNightContext(selection), let event = plan.lastRecordedDaytimeEvent,
           let time = event.end ?? event.start {
            let detail = event.number.map { String(localized: "Nap \($0) ended") }
                ?? String(localized: "Morning wake recorded")
            return (String(localized: "Last recorded"), .time(format.time(time)), detail)
        }
        guard let event = plan.event(for: selection) else {
            if plan.isHistorical {
                return (String(localized: "Day summary"), plan.overview.recordedMinutes.map(FocusValue.duration) ?? .unconfirmedDuration,
                        String(localized: "Recorded sleep · \(format.day(plan.day))"))
            }
            if let anchor = plan.assessment.anchor {
                let minutes = Int(plan.now.timeIntervalSince(anchor.date) / 60)
                let detail = plan.nextNap.flatMap(\.estimate).map {
                    let remaining = TimeFormat.minutes(max(1, Int(ceil($0.time.timeIntervalSince(plan.now) / 60))))
                    return String(localized: "Next nap \(format.time($0.time)) · In \(remaining)")
                } ?? (plan.forecast.localPlan?.review == nil
                    ? String(localized: "Next nap estimate pending") : String(localized: "Outside the usual nap window"))
                return (String(localized: "Awake now"), .duration(minutes), detail)
            }
            return (String(localized: "Sleep day"), .status(String(localized: "Ready to record")),
                    String(localized: "Start with an actual wake or sleep time."))
        }

        if let estimate = event.estimate {
            let window = estimate.window.map {
                "\(format.time($0.lowerBound))–\(format.end($0.upperBound, after: $0.lowerBound))"
            }
            let detail = [window, estimate.source.homeLabel].compactMap { $0 }.joined(separator: " · ")
            return (title(event), .time(startTime(event)), detail)
        }
        switch event.state {
        case .active:
            let reference: String?
            if event.kind == .nap {
                reference = plan.forecast.napEnd.map { String(localized: "Estimated end \(format.time($0))") }
            } else {
                reference = plan.forecast.morningWake.map {
                    String(localized: "Wake \(format.time($0.time)) · \($0.source.homeLabel)")
                }
            }
            let meta = [event.elapsed == nil ? String(localized: "Elapsed time unconfirmed") : String(localized: "Elapsed"), reference]
                .compactMap { $0 }.joined(separator: " · ")
            return (String(localized: "\(title(event)) · Now \(format.time(plan.now))"),
                    event.elapsed.map(FocusValue.duration) ?? unavailable, meta)
        case .recorded where event.kind == .wake:
            return (title(event), .time(startTime(event)), state(event))
        case .recorded:
            return (title(event), event.minutes.map(FocusValue.duration) ?? unavailable,
                    event.minutes == nil ? String(localized: "\(interval(event)) · Net sleep unconfirmed") :
                        String(localized: "\(interval(event)) · Net sleep"))
        case .review:
            return (title(event), .status(String(localized: "End unconfirmed")),
                    String(localized: "Started at \(startTime(event))"))
        case .missing where event.kind == .wake:
            if plan.isEmptyToday {
                return (title(event), .status(String(localized: "Not recorded")),
                        String(localized: "Choose the time you observed."))
            }
            let detail = plan.assessment.dayBoundary == .morningWake
                ? String(localized: "Confirm the time you observed.") : String(localized: "Record the actual wake when observed.")
            return (title(event), .status(String(localized: "Not recorded")), detail)
        case .missing, .expected:
            if plan.hasIncompleteNight {
                return (title(event), .status(String(localized: "Not recorded")),
                        String(localized: "Enter the date and time this night actually started."))
            }
            let routine = plan.forecast.routineBedtime.map {
                String(localized: "Routine bedtime reference \(format.time($0))")
            }
            let explanation = plan.forecast.unavailability.map { String(localized: String.LocalizationValue($0.rawValue)) }
            let missing = plan.isHistorical ? String(localized: "Not recorded") : String(localized: "Pending")
            return (title(event), .status(missing), routine ?? explanation ?? String(localized: "No bedtime estimate available"))
        }
    }

    func coachTitle(_ selection: Selection) -> String {
        if plan.isMissingNightContext(selection) { return String(localized: "About tonight’s plan") }
        guard let event = plan.coachEvent(for: selection) else { return String(localized: "See coach guidance for this sleep") }
        switch event.kind {
        case .wake: return String(localized: "See coach guidance for morning wake")
        case .nap where event.state == .expected: return String(localized: "See coach guidance for the next nap")
        case .nap where event.state == .active: return String(localized: "See coach guidance for this sleep")
        case .nap: return String(localized: "See coach guidance for this nap")
        case .night where event.state == .expected: return String(localized: "See coach guidance for bedtime")
        case .night: return String(localized: "See coach guidance for this night")
        }
    }

    func coachSubtitle(_ selection: Selection) -> String {
        if plan.isMissingNightContext(selection) { return String(localized: "How a missing record affects guidance") }
        guard let event = plan.coachEvent(for: selection) else {
            return plan.isEmpty ? String(localized: "Available when there is a sleep or wake to review.")
                : String(localized: "Select a sleep or wake for guidance.")
        }
        let day = plan.calendar.isDate(plan.day, inSameDayAs: plan.now)
            ? String(localized: "Today") : format.day(plan.day)
        return String(localized: "\(title(event)) · \(day)")
    }
}

private extension HomePlanPresentation.Action {
    var title: LocalizedStringKey {
        switch self {
        case .addNap, .addNapInWindow: return "Add Nap"
        case .addHistoricalSleep: return "Add sleep"
        case .recordNight: return "Record night sleep"
        case .finishNap: return "Finish Nap"
        case .addBreak: return "Add Break"
        case .endNight(_, let review): return review ? "Review end" : "End Sleep"
        case .editNap: return "Edit Nap"
        case .editWake: return "Edit Morning Wake"
        case .confirmWake: return "Confirm wake time"
        case .recordWake: return "Record morning wake"
        case .stillAwake: return "Still awake"
        case .details: return "View details"
        }
    }

    var symbol: String {
        switch self {
        case .addNap, .addNapInWindow, .addHistoricalSleep: return "plus"
        case .recordNight: return "moon.stars"
        case .finishNap, .endNight: return "stop"
        case .addBreak: return "sun.max"
        case .editNap, .editWake: return "pencil"
        case .confirmWake, .recordWake: return "sunrise"
        case .stillAwake: return "sun.max"
        case .details: return "chevron.right"
        }
    }

    var identifier: String {
        switch self {
        case .addNap, .addNapInWindow: return "home.plan.addNap"
        case .addHistoricalSleep: return "home.plan.addSleep"
        case .recordNight: return "home.plan.recordNight"
        case .finishNap: return "home.plan.finishNap"
        case .addBreak: return "home.plan.addBreak"
        case .endNight: return "home.plan.endSleep"
        case .editNap: return "home.plan.editNap"
        case .editWake: return "home.plan.editWake"
        case .confirmWake, .recordWake: return "home.wake.open"
        case .stillAwake: return "home.plan.stillAwake"
        case .details: return "home.plan.details"
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
/// Explicit offline simulator fixtures; never authorize production prediction eligibility.
enum TodayPlanUITestFixture {
    static var enabled: Bool { ProcessInfo.processInfo.environment["TODAY_PLAN_UI_TESTS"] == "1" }
    static var scenario: String { ProcessInfo.processInfo.environment["TODAY_PLAN_SCENARIO"] ?? "empty" }
    static var showsTestBanner: Bool {
        enabled && !["empty", "missing-night", "historical-empty", "nap-without-bedtime", "coach-bedtime"].contains(scenario)
    }
    @MainActor private static let updateCaptureObserver = NSObject()
    @MainActor private static var refreshAfterUpdateCapture: (@MainActor () -> Void)?

    /// Lets the screenshot test capture the accepted save before the real refresh runs.
    @MainActor static func holdRefreshForScreenshot(then refresh: @escaping @MainActor () -> Void) -> Bool {
        guard enabled, let signal = ProcessInfo.processInfo.environment["TODAY_PLAN_UPDATE_RESUME_NOTIFICATION"] else { return false }
        if refreshAfterUpdateCapture != nil { return true }
        refreshAfterUpdateCapture = refresh
        let observer = Unmanaged.passUnretained(updateCaptureObserver).toOpaque()
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), observer, { _, _, _, _, _ in
            Task { @MainActor in
                TodayPlanUITestFixture.finishUpdateCapture()
            }
        }, signal as CFString, nil, .deliverImmediately)
        return true
    }

    @MainActor private static func finishUpdateCapture() {
        let observer = Unmanaged.passUnretained(updateCaptureObserver).toOpaque()
        CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(), observer)
        let refresh = refreshAfterUpdateCapture
        refreshAfterUpdateCapture = nil
        refresh?()
    }

    private static let correctionReferenceTime = Calendar.current.date(bySettingHour: 12, minute: 7, second: 0, of: Date())!
    private static let missingNightReferenceTime = Calendar.current.date(bySettingHour: 0, minute: 18, second: 0, of: Date())!
    /// Only the correction fixtures use this clock in their editor and save callback.
    static var morningWakeCorrectionNow: Date? {
        guard enabled, scenario.hasPrefix("morning-wake-") else { return nil }
        return correctionReferenceTime
    }
    static var now: Date {
        if scenario == "missing-night" { return missingNightReferenceTime }
        if let correctionNow = morningWakeCorrectionNow { return correctionNow }
        if scenario == "nap-without-bedtime",
           let reference = ProcessInfo.processInfo.environment["TODAY_PLAN_ARC_REFERENCE_NOW"],
           let seconds = TimeInterval(reference) {
            return Date(timeIntervalSince1970: seconds)
        }
        if scenario == "historical-empty" {
            return Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 13, minute: 47))!
        }
        if ["approved-bedtime", "approved-wake-near-bedtime", "coach-bedtime"].contains(scenario) { return atEvening }
        if scenario == "night-before-midnight" {
            return Calendar.current.date(bySettingHour: 20, minute: 31, second: 0, of: eveningSessionStart)!
        }
        if scenario == "night-after-midnight" {
            let morning = Calendar.current.date(byAdding: .day, value: 1, to: eveningSessionStart)!
            return Calendar.current.date(bySettingHour: 1, minute: 55, second: 0, of: morning)!
        }
        let hour = scenario == "morning-grace" ? 7 :
            (["carryover", "overnight-routine", "overnight-estimate"].contains(scenario) ? 1 : 12)
        let minute = scenario == "morning-grace" ? 30 : (hour == 1 ? 55 : 7)
        return Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date())!
    }
    private static var atEvening: Date {
        Calendar.current.date(bySettingHour: 17, minute: 45, second: 0, of: Date())!
    }
    static let parentID = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
    static let historicalNapID = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!
    static let completedNightID = UUID(uuidString: "55555555-5555-5555-5555-555555555555")!
    static let wakeID = UUID(uuidString: "66666666-6666-6666-6666-666666666666")!
    /// Both screenshots use the same persisted ID/start, with clocks on either side of midnight.
    private static var eveningSessionStart: Date {
        let calendar = Calendar.current
        return calendar.date(bySettingHour: 19, minute: 5, second: 0, of: Date())!
    }
    static func at(_ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: now)!
    }
    static func prepare() {
        guard ProcessInfo.processInfo.environment["TODAY_PLAN_RESET"] != "0" else { return }
        let defaults = UserDefaults.standard
        do { try SecureDataStore.shared.eraseAll() }
        catch { return }
        if let domain = Bundle.main.bundleIdentifier { defaults.removePersistentDomain(forName: domain) }
        defaults.set(true, forKey: "authComplete")
        defaults.set(true, forKey: "onboardingComplete")
        SecureDataStore.shared.set(true, forKey: "profileSetupComplete_v1")
        SecureDataStore.shared.set(scenario == "historical-empty" ? "Büşra" : "Alex", forKey: "parentName")
        SecureDataStore.shared.set("Baby", forKey: "babyName")
        if scenario == "empty" { SecureDataStore.shared.set(7.0, forKey: "typicalWakeHour") }
        if scenario.hasPrefix("approved-") || scenario == "coach-bedtime" {
            SecureDataStore.shared.set(Calendar.current.date(byAdding: .month, value: -11, to: now), forKey: "babyBirthDate")
        }
        defaults.set(ProcessInfo.processInfo.environment["TODAY_PLAN_DARK"] == "1" ? "dark" : "light", forKey: "appAppearance")
        if scenario == "missing-night" {
            prepareMissingNight()
            return
        }
        if morningWakeCorrectionNow != nil {
            prepareMorningWakeCorrection()
            return
        }
        var records: [SleepRecord] = []
        var wakes: [DailyWakeRecord] = []
        if ["completed", "completed-event-icons", "active", "reference", "many", "historical-empty"].contains(scenario) {
            wakes = [DailyWakeRecord(id: wakeID, day: Calendar.current.startOfDay(for: now), wakeTime: at(7, 15))]
        }
        switch scenario {
        case "coach-bedtime":
            wakes = [DailyWakeRecord(id: wakeID, day: Calendar.current.startOfDay(for: now), wakeTime: at(8, 30))]
            records = [SleepRecord(id: parentID, date: at(12, 25), duration: 60, createdAt: at(13, 25), endDate: at(13, 25))]
        case "nap-without-bedtime":
            wakes = [DailyWakeRecord(id: wakeID, day: Calendar.current.startOfDay(for: now), wakeTime: at(8, 30))]
            records = [SleepRecord(id: parentID, date: at(12, 25), duration: 60, createdAt: at(13, 25), endDate: at(13, 25))]
        case "approved-active", "approved-awake", "approved-bedtime", "approved-wake-near-bedtime":
            let firstNap = SleepRecord(id: historicalNapID, date: at(8, 35), duration: 64, createdAt: at(8, 35))
            let nextStart = scenario == "approved-active" ? at(11, 43) : at(14, 10)
            let nextNap = SleepRecord(id: parentID, date: nextStart, duration: scenario == "approved-active" ? 0 : 44,
                                      isOngoing: scenario == "approved-active", createdAt: nextStart)
            wakes = [DailyWakeRecord(id: wakeID, day: Calendar.current.startOfDay(for: now), wakeTime: at(6, 48))]
            records = scenario == "approved-awake" ? [firstNap] : [firstNap, nextNap]
            if scenario == "approved-active",
               let previous = Calendar.current.date(byAdding: .day, value: -1, to: at(10, 12)) {
                records.append(SleepRecord(date: previous, duration: 52, createdAt: previous))
            }
        case "completed", "completed-event-icons":
            let nap = SleepRecord(id: parentID, date: at(9), duration: 60, createdAt: at(9))
            records = [nap, SleepRecord(date: at(9, 15), duration: 10, kind: .break, parentNapID: parentID)]
            if scenario == "completed-event-icons" {
                records.append(SleepRecord(id: completedNightID, date: at(2), duration: 315,
                    kind: .nightSleep, createdAt: at(2), endDate: at(7, 15)))
            }
        case "active", "reference":
            records = [SleepRecord(id: parentID, date: at(11, 41), duration: 0, isOngoing: true, createdAt: at(11, 41))]
        case "many":
            wakes = [DailyWakeRecord(day: Calendar.current.startOfDay(for: now), wakeTime: at(4))]
            records = (1...5).map { SleepRecord(date: at(4 + $0), duration: 20, createdAt: at(4 + $0)) }
        case "carryover", "overnight-routine", "overnight-estimate", "morning-grace":
            let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!
            let start = Calendar.current.date(bySettingHour: 18, minute: 45, second: 0, of: yesterday)!
            records = [SleepRecord(id: parentID, date: start, duration: 0, kind: .nightSleep, isOngoing: true, createdAt: start)]
        case "night-before-midnight", "night-after-midnight":
            let base = eveningSessionStart
            let wake = Calendar.current.date(bySettingHour: 7, minute: 15, second: 0, of: base)!
            let nap = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: base)!
            wakes = [DailyWakeRecord(id: wakeID, day: Calendar.current.startOfDay(for: base), wakeTime: wake)]
            records = [SleepRecord(id: historicalNapID, date: nap, duration: 60, createdAt: nap),
                       SleepRecord(id: parentID, date: base, duration: 0, kind: .nightSleep, isOngoing: true, createdAt: base)]
        default: break
        }
        if ["overnight-routine", "overnight-estimate", "morning-grace", "night-before-midnight", "night-after-midnight"].contains(scenario) {
            SecureDataStore.shared.set(7.0, forKey: "typicalWakeHour")
            SecureDataStore.shared.set(0.0, forKey: "typicalWakeMinute")
            SecureDataStore.shared.set(19.0, forKey: "typicalBedHour")
        }
        SleepRecordPersistence().save(records)
        DailyWakeRecordPersistence().save(wakes)
    }

    private static func prepareMissingNight() {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now))!
        func time(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        }
        SecureDataStore.shared.set("Büşra", forKey: "parentName")
        SecureDataStore.shared.set(7.0, forKey: "typicalWakeHour")
        SecureDataStore.shared.set(19.0, forKey: "typicalBedHour")
        let sleeps = SleepRecordPersistence()
        let firstStart = time(10, 5)
        var first = SleepRecordingDraft(defaultDate: firstStart.addingTimeInterval(-60), now: now,
                                       requiresNapTimeConfirmation: true)
        first.start = firstStart
        first.end = time(11, 10)
        first.confirmObservedNapTimes(now: now)
        var submission = RecordingSubmission()
        submission.submit(draft: first, kind: .dayNap, now: now, save: { sleeps.saveRecording($0, now: now) }, dismiss: {})
        let secondStart = time(14, 20)
        _ = sleeps.save((sleeps.load() ?? []) + [SleepRecord(id: parentID, date: secondStart, duration: 60, createdAt: secondStart)])
        _ = DailyWakeRecordPersistence().save([DailyWakeRecord(id: wakeID, day: day, wakeTime: time(7, 10))])
    }

    private static func prepareMorningWakeCorrection() {
        let calendar = Calendar.current
        let sleeps = SleepRecordPersistence()
        let wakes = DailyWakeRecordPersistence()
        let linked = scenario == "morning-wake-linked"
        let recorded = scenario == "morning-wake-recorded"
        let initial = recorded ? at(8, 20) : at(7, 20)
        let morning = DailyWakeRecord(id: wakeID, day: calendar.startOfDay(for: now), wakeTime: initial)
        let previousDay = calendar.date(byAdding: .day, value: -1, to: now)!
        let start = calendar.date(bySettingHour: 20, minute: 30, second: 0, of: previousDay)!
        let night = SleepRecord(id: completedNightID, date: start, duration: 0, kind: .nightSleep,
                                isOngoing: true, createdAt: start)
        guard sleeps.save(linked ? [night] : []), wakes.save([morning]) else { return }
        if recorded { return }

        // Use the real observed-wake workflow to publish evidence and, when linked,
        // complete this exact ongoing night. Matching timestamps alone never create a link.
        guard let existing = wakes.load()?.first(where: { $0.id == wakeID }) else { return }
        let operation: HomeWakeOperation
        if linked {
            guard let original = sleeps.load()?.first(where: { $0.id == completedNightID }) else { return }
            operation = .associated(.init(night: original, morning: now, calendar: calendar))
        } else {
            operation = .independent
        }
        var draft = WakeObservationDraft(initial: initial, existing: existing)
        draft.selected = at(8, 20)
        _ = draft.submit { time, capture in
            let result = SleepWakeTimeWorkflow(selectedWakeTime: time, now: now, calendar: calendar,
                wakeRecords: [], sleepRecords: [], wakePersistence: wakes, sleepPersistence: sleeps,
                capture: capture, homeOperation: operation).execute()
            return result.wakePersistenceSucceeded && result.evidencePublicationSucceeded &&
                (!linked || result.sleepPersistenceSucceeded)
        }
    }
    static func forecast() -> HomePlanForecast? {
        guard enabled else { return nil }
        switch scenario {
        case "reference":
            return HomePlanForecast(nextNap: .init(time: at(14, 36), source: .ageGuidance),
                                    bedtime: .init(time: at(18), source: .ageGuidance))
        case "coach-bedtime":
            let start = at(18, 55)
            return HomePlanForecast(bedtime: .init(time: start, window: start...at(19, 25), source: .ageGuidance),
                                    nextIsBedtime: true)
        case "overnight-estimate":
            return HomePlanForecast(morningWake: .init(time: at(7, 15), source: .ageGuidance))
        default: return nil
        }
    }

    static func coachGuidance(_ result: ScopedSleepGuidance.Result,
                              for request: ScopedSleepGuidance.Request) -> ScopedSleepGuidance.Result {
        guard enabled, scenario == "coach-bedtime",
              ProcessInfo.processInfo.environment["TODAY_PLAN_LONG_COACH_GUIDANCE"] == "1",
              request.event?.kind == .night, request.event?.state == .expected,
              case .guidance(let interpretation, let nextStep) = result else { return result }
        let details = """
        \(interpretation)

        This sleep day has a recorded morning wake and a completed nap. Those observations help explain the spacing between sleeps. They do not establish when the next sleep starts. The evening window stays a planning reference until an actual bedtime is recorded.

        Watch what changes between the last recorded nap and the evening. A calm stretch, a change in activity, or another sleep can affect how the rest of the day unfolds. The same window may feel more or less useful on days with different observations.

        If an additional nap happens, record its actual start and end. A new record can affect the estimate and gives you a clearer way to review this day in Day Detail. Leave any uncertain time open until you have an observation to enter.

        When reviewing the day later, keep the forecast separate from the recorded night. The forecast can explain what the app suggested at the time. The actual sleep and wake entries show what you observed. An incomplete evening entry leaves those two kinds of information separate.

        Use the suggested window together with the cues you actually notice. It remains a general reference for this evening. The next step is to record the observed sleep when it begins and review the wake boundary once you know it.
        """
        return .guidance(interpretation: details, nextStep: nextStep)
    }
}
#endif

/// Both tabs render the same explanation. Leaving the disclosure cancels
/// generation and discards the optional interpretation.
struct PlanExplanationDisclosure: View {
    let plan: PlanExplanation
    var archived: PlanHistory.Entry? = nil
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            if expanded {
                VStack(alignment: .leading, spacing: 12) {
                    let records = archived?.records ?? plan.recordLines
                    if !records.isEmpty {
                        section("Sleep records", records)
                    }
                    section("How I calculated the plan", archived?.rules ?? plan.ruleLines)
                    if !plan.answers.isEmpty || !plan.changedQuestions.isEmpty {
                        Divider()
                        Text(archived == nil ? "Today’s check-in" : "Check-in at the time").font(.subheadline.bold())
                        Text("These answers affect the coaching notes only. They don’t move sleep times.")
                            .foregroundStyle(HomeColor.muted)
                        if !plan.changedQuestions.isEmpty {
                            Text("Updated · " + plan.changedQuestions.map(\.label).joined(separator: ", "))
                                .font(.footnote.bold())
                        }
                        ForEach(plan.answerGroups) { group in
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(group.items, id: \.question) { item in
                                    Text(item.question.prompt).bold()
                                    Text(item.answer.title).foregroundStyle(HomeColor.accent)
                                }
                                Text(group.effects.isEmpty ? "No separate effect on the current note." :
                                     group.effects.joined(separator: " ")).foregroundStyle(HomeColor.muted)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    if archived == nil {
                        let narrative = PlanNarrative(plan)
                        PlanInterpretationView(narrative: narrative).id(narrative)
                    }
                }
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
            }
        } label: {
            let title = archived.map { plan.time($0.date) + " · " + $0.title }
            Label(title ?? (plan.hasChanges ? "Why has my plan changed?" : "How was my plan calculated?"),
                  systemImage: "questionmark.circle")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
        }
        .tint(HomeColor.accent)
        .accessibilityIdentifier("plan.explanation")
    }

    private func section(_ heading: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(heading).font(.subheadline.bold())
            ForEach(lines.indices, id: \.self) { index in
                Text(lines[index]).monospacedDigit()
            }
        }
    }
}

private struct PlanInterpretationView: View {
    let narrative: PlanNarrative
    @State private var requested = false
    @State private var message: String?
    @State private var failed = false
    @State private var allowed = CloudAIPrivacy.isCloudAIAvailable && CloudAIPrivacy.shared.hasConsent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if allowed {
                Divider()
                if let message {
                    Text("AI Coach").bold()
                    Text(message)
                } else if requested {
                    ProgressView("Explaining the plan…")
                } else {
                    if failed { Text("AI Coach is unavailable. The explanation above is still current.") }
                    Button("Explain with AI Coach") { requested = true }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("plan.explanation.ai")
                    Text("Your check-in answers stay on this device.").foregroundStyle(HomeColor.muted)
                }
            }
        }
        .task(id: requested) {
            guard requested, allowed else { return }
            let result = await DefaultSleepCoachLLMAgent().explainPlan(narrative)
            guard !Task.isCancelled, allowed, CloudAIPrivacy.shared.hasConsent else { return }
            message = result
            failed = result == nil
            requested = false
        }
        .onReceive(NotificationCenter.default.publisher(for: .cloudAIConsentDidChange).receive(on: RunLoop.main)) { _ in
            allowed = CloudAIPrivacy.isCloudAIAvailable && CloudAIPrivacy.shared.hasConsent
            message = nil
            requested = false
            failed = false
        }
    }
}
