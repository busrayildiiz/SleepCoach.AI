import SwiftUI

struct HomeCoachDestination: Identifiable {
    let id = UUID()
    let request: ScopedSleepGuidance.Request
    let title: String
    let subtitle: String
}

struct HomeCoachSheet: View {
    let destination: HomeCoachDestination
    @ObservedObject var orchestrator: SleepCoachOrchestrator
    let refresh: () -> ScopedSleepGuidance.Request?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var titleFocused: Bool
    @State private var result: ScopedSleepGuidance.Result?
    @State private var displayedRequest: ScopedSleepGuidance.Request?
    @State private var fittedHeight: CGFloat?
    @State private var retry = 0

    var body: some View {
        ViewThatFits(in: .vertical) {
            card { details }
            card {
                ScrollView { details }
                    .frame(minHeight: 44, idealHeight: 44)
                    .accessibilityIdentifier("home.coach.scroll")
            }
            ScrollView { card { details } }
                .accessibilityIdentifier("home.coach.scroll")
        }
        .padding(.horizontal, 12)
        .padding(.top, HomeCoachSheetMetrics.grabberSpace)
        .padding(.bottom, HomeCoachSheetMetrics.bottomGap)
        .background(HomeColor.stage.ignoresSafeArea())
        .background(alignment: .bottom) {
            HomeCoachContentDetent(height: fittedHeight, reduceMotion: reduceMotion)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
        .presentationDragIndicator(.visible)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.coach.sheet")
        .onPreferenceChange(CoachSheetHeightPreference.self) { heights in
            guard let header = heights[.header], let details = heights[.details], let footer = heights[.footer],
                  let height = HomeCoachSheetMetrics.contentHeight(header: header, details: details, footer: footer),
                  fittedHeight != height else { return }
            fittedHeight = height
        }
        .onAppear { titleFocused = true }
        .task(id: retry) { await loadGuidance() }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20)
        return VStack(alignment: .leading, spacing: HomeCoachSheetMetrics.spacing) {
            header.fixedSize(horizontal: false, vertical: true).coachSheetHeight(.header)
            content()
            Button("Done") { dismiss() }
                .buttonStyle(HomeActionStyle(primary: true))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("home.coach.done")
                .coachSheetHeight(.footer)
        }
        .foregroundStyle(HomeColor.ink)
        .padding(HomeCoachSheetMetrics.cardPadding)
        .background(HomeColor.card, in: shape)
        .overlay { shape.strokeBorder(HomeColor.line).allowsHitTesting(false) }
    }

    private var art: HomeArt {
        switch destination.request.event?.kind {
        case .wake: return .morningWake
        case .night: return .bedtime
        case .nap: return .nap
        case nil: return .coach
        }
    }

    @ViewBuilder private var header: some View {
        if dynamicType.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    art.image(size: 42)
                    Spacer(minLength: 8)
                    close
                }
                heading
            }
        } else {
            HStack(spacing: 12) {
                art.image(size: 42)
                heading.frame(maxWidth: .infinity, alignment: .leading)
                close
            }
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(destination.title)
                .homeFont(19, weight: .semibold, relativeTo: .title3)
                .foregroundStyle(HomeColor.heading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($titleFocused)
            Text(destination.subtitle)
                .homeFont(12, relativeTo: .footnote)
                .foregroundStyle(HomeColor.muted)
        }
    }

    private var close: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .homeFont(14, weight: .semibold)
                .frame(width: 44, height: 44)
                .background(HomeColor.inset, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
        .accessibilityIdentifier("home.coach.close")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let request = displayedRequest, let event = request.event, let estimate = event.estimate {
                estimatePanel(estimate, event: event, calendar: request.key.calendar)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .coachSheetHeight(.details)
    }

    @MainActor private func loadGuidance() async {
        result = nil
        displayedRequest = nil
        let initialKey = destination.request.key
        guard let request = retry == 0 ? destination.request : refresh(),
              request.key.profile == initialKey.profile, request.key.day == initialKey.day,
              request.key.calendar == initialKey.calendar, request.key.scope == initialKey.scope else {
            result = .stale
            return
        }
        let response = await orchestrator.scopedGuidance(for: request)
        guard !Task.isCancelled else { return }
        switch response {
        case .guidance, .insufficient:
            guard refresh()?.key == request.key else {
                result = .stale
                return
            }
            displayedRequest = request
        case .unavailable, .stale: break
        }
        #if DEBUG && targetEnvironment(simulator)
        result = TodayPlanUITestFixture.coachGuidance(response, for: request)
        #else
        result = response
        #endif
    }

    @ViewBuilder private var content: some View {
        switch result {
        case .none:
            HStack(spacing: 8) {
                ProgressView().tint(HomeColor.accent)
                Text("Reviewing your records…")
            }
            .homeFont(13, relativeTo: .subheadline)
        case .guidance(let interpretation, let nextStep):
            paragraph(interpretationTitle, interpretation)
            paragraph("Your next step", nextStep)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(HomeColor.coach, in: RoundedRectangle(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(HomeColor.coachLine).allowsHitTesting(false) }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("home.coach.nextStep")
            if let source = displayedRequest?.event?.estimate?.source, let basis = basis(for: source) {
                Text(basis).homeFont(12, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
            }
        case .insufficient(let explanation):
            paragraph("More information needed", explanation)
        case .unavailable:
            paragraph("Guidance unavailable", String(localized: "The app couldn’t read the saved records. Try again when they are available."))
            Button("Try again") { retry += 1 }.buttonStyle(HomeActionStyle())
        case .stale:
            paragraph("Records changed", String(localized: "Refresh to review the latest information for this selection."))
            Button("Refresh guidance") { retry += 1 }.buttonStyle(HomeActionStyle())
        }
    }

    private var interpretationTitle: LocalizedStringKey {
        guard let event = displayedRequest?.event, event.estimate != nil else { return "What the records show" }
        return event.kind == .night ? "A gentle guide for this evening" : "About this estimate"
    }

    private func estimatePanel(_ estimate: HomePlanForecast.Estimate, event: HomePlanPresentation.Event,
                               calendar: Calendar) -> some View {
        let format = HomeDateFormat(calendar: calendar, locale: locale)
        let time = estimate.window.map {
            "\(format.time($0.lowerBound))–\(format.end($0.upperBound, after: $0.lowerBound))"
        } ?? format.time(estimate.time)
        let label: LocalizedStringKey
        switch event.kind {
        case .night: label = estimate.window == nil ? "Suggested bedtime" : "Suggested bedtime window"
        case .nap: label = estimate.window == nil ? "Suggested nap time" : "Suggested nap window"
        case .wake: label = estimate.window == nil ? "Expected wake time" : "Expected wake window"
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                estimateTime(label, time).fixedSize()
                Spacer(minLength: 0)
                sourceBadge(estimate.source).fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                estimateTime(label, time)
                sourceBadge(estimate.source)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.coach.estimate")
    }

    private func estimateTime(_ label: LocalizedStringKey, _ time: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).homeFont(12, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
            Text(time).homeFont(20, weight: .medium, relativeTo: .title3)
                .monospacedDigit().foregroundStyle(HomeColor.value)
                .accessibilityIdentifier("home.coach.estimateTime")
        }
    }

    private func sourceBadge(_ source: SleepPlanningSource) -> some View {
        let label: String
        switch source {
        case .ageGuidance: label = String(localized: "Age-based")
        case .recordedEstimate: label = String(localized: "Age and records")
        case .activityEstimate: label = String(localized: "Age and current sleep")
        case .routine: label = String(localized: "Routine-based")
        case .recorded, .currentActivity: label = String(localized: "Estimate")
        }
        return Text(label)
            .homeFont(12, relativeTo: .footnote)
            .foregroundStyle(HomeColor.accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(HomeColor.card, in: Capsule())
            .accessibilityIdentifier("home.coach.estimateSource")
    }

    private func basis(for source: SleepPlanningSource) -> LocalizedStringKey? {
        switch source {
        case .ageGuidance: return "Based on age guidance."
        case .recordedEstimate: return "Based on age guidance and the recorded sleep or wake."
        case .activityEstimate: return "Based on age guidance and the current sleep."
        case .routine: return "Based on the saved sleep routine."
        case .recorded, .currentActivity: return nil
        }
    }

    private func paragraph(_ heading: LocalizedStringKey, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(heading)
                .homeFont(14, weight: .medium, relativeTo: .subheadline)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .homeFont(14, relativeTo: .body)
                .foregroundStyle(HomeColor.muted)
                .lineSpacing(4)
        }
        .accessibilityIdentifier("home.coach.paragraph")
    }
}

struct HomeCoachSheetMetrics {
    static let spacing: CGFloat = 12
    static let cardPadding: CGFloat = 16
    static let grabberSpace: CGFloat = 24
    static let bottomGap: CGFloat = 12

    static func contentHeight(header: CGFloat, details: CGFloat, footer: CGFloat) -> CGFloat? {
        guard [header, details, footer].allSatisfy({ $0.isFinite && $0 > 0 }) else { return nil }
        let height = header + details + footer + spacing * 2 + cardPadding * 2 + grabberSpace + bottomGap
        return height.isFinite ? height.rounded(.up) : nil
    }

    static func detentHeight(content: CGFloat, maximum: CGFloat) -> CGFloat {
        min(content, maximum)
    }
}

private struct CoachSheetHeightPreference: PreferenceKey {
    enum Part: Hashable { case header, details, footer }
    static let defaultValue: [Part: CGFloat] = [:]

    static func reduce(value: inout [Part: CGFloat], nextValue: () -> [Part: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: max)
    }
}

private extension View {
    func coachSheetHeight(_ part: CoachSheetHeightPreference.Part) -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: CoachSheetHeightPreference.self, value: [part: geometry.size.height])
            }
        }
    }
}

/// Use the system's maximum detent so the home indicator and other safe areas are accounted for once.
private struct HomeCoachContentDetent: UIViewControllerRepresentable {
    let height: CGFloat?
    let reduceMotion: Bool

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.update(height: height, reduceMotion: reduceMotion)
    }

    final class Controller: UIViewController {
        private let identifier = UISheetPresentationController.Detent.Identifier("home.coach.content")
        private weak var configuredSheet: UISheetPresentationController?
        private var preferredHeight: CGFloat?
        private var appliedHeight: CGFloat?
        private var reduceMotion = false

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            applyDetent()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            applyDetent()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            applyDetent()
        }

        func update(height: CGFloat?, reduceMotion: Bool) {
            self.reduceMotion = reduceMotion
            preferredHeight = height
            applyDetent()
        }

        private func applyDetent() {
            let ancestors = sequence(first: self as UIViewController, next: \.parent)
            guard let height = preferredHeight,
                  let presenter = ancestors.first(where: { $0.presentationController?.presentedViewController === $0 }),
                  let sheet = presenter.presentationController as? UISheetPresentationController else { return }
            let isConfigured = configuredSheet === sheet && sheet.detents.first?.identifier == identifier
            guard !isConfigured || height != appliedHeight else { return }
            configuredSheet = sheet
            appliedHeight = height
            let identifier = identifier
            let setDetent = {
                sheet.detents = [.custom(identifier: identifier) { context in
                    HomeCoachSheetMetrics.detentHeight(content: height, maximum: context.maximumDetentValue)
                }]
                sheet.selectedDetentIdentifier = identifier
            }
            if isConfigured && !reduceMotion { sheet.animateChanges(setDetent) }
            else { setDetent() }
        }
    }
}

extension View {
    func homePlanUpdate(_ update: HomePlanUpdate?, onDismiss: @escaping () -> Void,
                        onRetry: @escaping () -> Void) -> some View {
        allowsHitTesting(update == nil)
            .accessibilityHidden(update != nil)
            .blur(radius: update == nil ? 0 : 2)
            .overlay {
                if let update {
                    GeometryReader { viewport in
                        let panelWidth = max(0, min(380, viewport.size.width - 32, viewport.size.width * 348 / 420))
                        ZStack {
                            HomeColor.scrim.ignoresSafeArea().accessibilityHidden(true)
                            HomePlanUpdatePanel(update: update, onDismiss: onDismiss, onRetry: onRetry)
                                .id(update.id)
                                .frame(width: panelWidth)
                                .padding(.vertical, 12)
                        }
                        .frame(width: viewport.size.width, height: viewport.size.height, alignment: .center)
                    }
                }
            }
    }
}

private struct HomePlanUpdatePanel: View {
    let update: HomePlanUpdate
    let onDismiss: () -> Void
    let onRetry: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SecureStorage("babyName") private var babyName: String = ""
    @AccessibilityFocusState private var headerFocused: Bool

    private var format: HomeDateFormat { .init(calendar: update.calendar, locale: locale) }

    private var context: String {
        let subject: String
        switch update.subject {
        case .sleep(.nightSleep): subject = String(localized: "Night sleep")
        case .sleep(.dayNap): subject = String(localized: "Nap")
        case .sleep(.break): subject = String(localized: "Awake break")
        case .morningWake: subject = String(localized: "Wake time saved")
        case .deletion: subject = String(localized: "Sleep record deleted")
        }
        let days = update.days.map(format.day).formatted(.list(type: .and))
        return String(localized: "\(subject) · \(days)")
    }

    private var title: String {
        switch update.result {
        case nil:
            let name = babyName.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? String(localized: "Updating your plan") : String(localized: "Updating \(name)’s plan")
        case .some:
            if update.subject == .deletion { return String(localized: "Record deleted") }
            if case .complete(let changes, false) = update.result, !changes.isEmpty {
                return String(localized: "Changes saved")
            }
            return String(localized: "Record saved")
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 26)
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }
        }
        .background(HomeColor.card, in: shape)
        .clipShape(shape)
        .overlay { shape.strokeBorder(HomeColor.line).allowsHitTesting(false) }
        .shadow(color: HomeColor.shadow, radius: 24, y: 10)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("home.update")
        .accessibilityAction(.escape) { onDismiss() }
        .onAppear { headerFocused = true }
        .onChange(of: update.result != nil) { finished in
            guard finished else { return }
            let announcement: String
            if case .unavailable = update.result {
                announcement = String(localized: "\(title). Plan refresh unavailable.")
            } else {
                announcement = title
            }
            UIAccessibility.post(notification: .announcement, argument: announcement)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            switch update.result {
            case nil:
                progress
            case .complete(let changes, let guidanceNeedsRefresh):
                if changes.isEmpty {
                    Text("No related details changed.")
                        .homeFont(14)
                        .foregroundStyle(HomeColor.muted)
                } else {
                    changeList(changes)
                }
                if guidanceNeedsRefresh {
                    notice("Coach guidance needs a refresh.", detail: savedMessage)
                        .accessibilityIdentifier("home.update.guidance")
                }
                done
            case .unavailable(let canRetry):
                notice("Plan refresh unavailable", detail: "Protected records could not be read.")
                    .accessibilityIdentifier("home.update.failure")
                if canRetry {
                    Button("Retry refresh", action: onRetry).buttonStyle(HomeActionStyle())
                }
                done
            }
        }
        .foregroundStyle(HomeColor.ink)
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var header: some View {
        if dynamicType.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    HomeArt.coach.image(size: 38)
                    Spacer(minLength: 0)
                    if update.result == nil { close }
                }
                heading
            }
        } else {
            HStack(alignment: .top, spacing: 12) {
                HomeArt.coach.image(size: 38)
                heading.frame(maxWidth: .infinity, alignment: .leading)
                if update.result == nil { close }
            }
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .homeFont(20, weight: .semibold, relativeTo: .title3)
                .foregroundStyle(HomeColor.heading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("home.update.status")
                .accessibilityFocused($headerFocused)
            Text(context)
                .homeFont(12, relativeTo: .footnote)
                .foregroundStyle(HomeColor.muted)
                .accessibilityIdentifier("home.update.context")
        }
    }

    private var close: some View {
        Button(action: onDismiss) {
            Image(systemName: "xmark")
                .homeFont(12, weight: .medium)
                .foregroundStyle(HomeColor.muted)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close update")
        .accessibilityIdentifier("home.update.close")
    }

    private var savedMessage: LocalizedStringKey {
        update.subject == .deletion ? "Your record has been deleted." : "Your changes are saved."
    }

    @ViewBuilder private var progress: some View {
        HStack(spacing: 12) {
            Group {
                if reduceMotion { Image(systemName: "ellipsis.circle").foregroundStyle(HomeColor.accent) }
                else { ProgressView().tint(HomeColor.accent) }
            }
            .accessibilityHidden(true)
            Text("Recalculating all details…").homeFont(14)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.update.progress")
        Text(savedMessage)
            .homeFont(12, relativeTo: .footnote)
            .foregroundStyle(HomeColor.muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    private func changeList(_ changes: [HomePlanChange]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What changed")
                .textCase(.uppercase)
                .tracking(1)
                .homeFont(11, weight: .medium, relativeTo: .caption)
                .foregroundStyle(HomeColor.muted)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(changes.enumerated()), id: \.offset) { index, change in
                if index > 0 { Rectangle().fill(HomeColor.line).frame(height: 1).accessibilityHidden(true) }
                changeRow(change)
            }
        }
    }

    private func changeRow(_ change: HomePlanChange) -> some View {
        let current = description(change.after, on: change.day)
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: change.field.symbol)
                .homeFont(15)
                .foregroundStyle(HomeColor.accent)
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text("\(change.field.title) · \(format.day(change.day))").homeFont(14)
                if let previous = change.before {
                    Text("\(description(previous, on: change.day)) → \(current)")
                        .homeFont(14).monospacedDigit().foregroundStyle(HomeColor.value)
                } else {
                    Text(current).homeFont(14).monospacedDigit().foregroundStyle(HomeColor.value)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.update.change")
    }

    private func description(_ value: HomePlanChange.Value, on day: Date) -> String {
        switch value {
        case .time(let time): return format.end(time, after: day)
        case .duration(let minutes): return TimeFormat.minutes(minutes)
        case .estimate(let estimate):
            let time = format.end(estimate.time, after: day)
            let window = estimate.window.map { range in
                "\(format.end(range.lowerBound, after: day))–\(format.end(range.upperBound, after: day))"
            }
            return [time, window, estimate.source.homeLabel].compactMap { $0 }.joined(separator: " · ")
        case .coverage(.confirmedComplete): return String(localized: "Daytime recording reviewed")
        case .coverage(.incomplete): return String(localized: "Daytime recording marked incomplete")
        case .coverage(.unknown): return String(localized: "Daytime recording needs review")
        case .timeUnconfirmed: return String(localized: "Time unconfirmed")
        case .durationUnavailable(.missing): return String(localized: "No recorded sleep total")
        case .durationUnavailable(.unresolved): return String(localized: "Total not available · Sleep duration needs confirmation")
        case .durationUnavailable(.unresolvedBreak): return String(localized: "Total not available · An awake break needs confirmation")
        case .durationUnavailable(.conflict): return String(localized: "Total not available · Some records overlap")
        case .durationUnavailable: return String(localized: "Sleep total not available")
        case .estimateUnavailable: return String(localized: "Estimate no longer available")
        }
    }

    private func notice(_ title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle").foregroundStyle(HomeColor.warm).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).homeFont(14)
                Text(detail).homeFont(12, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HomeColor.coach, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(HomeColor.coachLine).allowsHitTesting(false) }
        .accessibilityElement(children: .combine)
    }

    private var done: some View {
        Button("Done", action: onDismiss)
            .buttonStyle(HomeActionStyle(primary: true, minHeight: 46))
            .accessibilityIdentifier("home.update.done")
    }
}

private extension HomePlanChange.Field {
    var title: String {
        switch self {
        case .napStart: return String(localized: "Nap start")
        case .napEnd: return String(localized: "Nap end")
        case .nightStart: return String(localized: "Night sleep start")
        case .nightEnd: return String(localized: "Night sleep end")
        case .recordedSleep: return String(localized: "Recorded sleep")
        case .morningWake: return String(localized: "Morning wake")
        case .followingWake: return String(localized: "Wake ending this sleep day")
        case .daytimeCoverage: return String(localized: "Daytime review")
        case .nextNap: return String(localized: "Next nap")
        case .bedtime: return String(localized: "Expected bedtime")
        case .expectedMorningWake: return String(localized: "Expected morning wake")
        case .estimatedNapEnd: return String(localized: "Estimated nap end")
        }
    }

    var symbol: String {
        switch self {
        case .nightStart, .nightEnd, .bedtime: return "moon"
        case .morningWake, .followingWake, .expectedMorningWake: return "sunrise"
        case .daytimeCoverage: return "checklist"
        default: return "clock"
        }
    }
}
