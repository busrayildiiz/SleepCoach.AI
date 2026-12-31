import SwiftUI

extension HomePlanPresentation {
    /// Only the selected, current planner result can drive Home's countdown and explanation.
    func prediction(for selection: Selection) -> Event? {
        guard readable, !isHistorical, !isEmptyDay, !needsNightRecord,
              assessment.active == nil, assessment.anchor != nil else { return nil }
        if selection == .now { return nextNap }
        guard let item = event(for: selection), item.state == .expected else { return nil }
        return item
    }

    var usualBedtime: Date? {
        guard needsNightRecord, !isPastCalendarDay else { return nil }
        return evaluation.routine?.bedtime(on: day, calendar: calendar)
    }

    func isBedtimeWindow(_ selection: Selection) -> Bool {
        guard let item = prediction(for: selection), item.kind == .night, let estimate = item.estimate else { return false }
        return now >= (estimate.window?.lowerBound ?? estimate.time)
    }

    func dashboardActions(for selection: Selection) -> [Action] {
        if isMissingNightContext(selection) && !isPastCalendarDay { return [.stillAwake, .recordNight] }
        if prediction(for: selection) != nil, actions(for: .now) == [.addNap, .recordNight] {
            return [.addNap, .recordNight]
        }
        return actions(for: selection)
    }

    func countdown(for event: Event) -> String? {
        guard let estimate = event.estimate else { return nil }
        let isNight = event.kind == .night
        if let window = estimate.window, window.contains(now) {
            return isNight ? "Time to wind down?" : "The nap window is here"
        }
        let minutes = Int(ceil(estimate.time.timeIntervalSince(now) / 60))
        guard minutes > 0 else { return isNight ? "Ready for bedtime?" : "Watch for sleepy cues" }
        return (isNight ? "Bedtime in about " : "Next nap in about ") + TimeFormat.minutes(minutes)
    }
}

extension HomeDateFormat {
    func dashboardTime(_ date: Date) -> String {
        date.formatted(base.hour().minute(.twoDigits))
    }

    func dashboardWindow(_ window: ClosedRange<Date>) -> String {
        let formatter = DateIntervalFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateTemplate = calendar.isDate(window.lowerBound, inSameDayAs: window.upperBound) ? "jm" : "MMMdjm"
        return formatter.string(from: window.lowerBound, to: window.upperBound)
    }
}

struct HomeForecastFocus: View {
    let copy: HomePlanCopy
    let event: HomePlanPresentation.Event
    let estimate: HomePlanForecast.Estimate
    let showAwake: Bool
    let restoreEstimate: () -> Void
    @State private var explaining = false
    @Environment(\.dynamicTypeSize) private var type
    private var format: HomeDateFormat { copy.format }
    private var isNight: Bool { event.kind == .night }
    private var inWindow: Bool { estimate.window?.contains(copy.plan.now) == true }
    private var title: String {
        if inWindow { return isNight ? "Bedtime window" : "Nap window" }
        return isNight ? "Expected bedtime" : "Next nap"
    }
    private var time: String {
        if inWindow, let window = estimate.window { return format.dashboardWindow(window) }
        return "~" + format.dashboardTime(estimate.time)
    }
    private var hint: String {
        if !inWindow, let window = estimate.window { return format.dashboardWindow(window) }
        return "How it’s estimated"
    }

    var body: some View {
        if showAwake, let anchor = copy.plan.assessment.anchor {
            Button(action: restoreEstimate) {
                VStack(spacing: 4) {
                    HomeDuration(TimeFormat.minutes(max(0, Int(copy.plan.now.timeIntervalSince(anchor.date) / 60))),
                                 number: 31, unit: 18)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text("Time awake").homeFont(13).foregroundStyle(HomeColor.muted)
                    Text("Show estimate").homeFont(12, weight: .semibold).foregroundStyle(HomeColor.accent)
                }.frame(maxWidth: .infinity, minHeight: 64)
            }
            .accessibilityIdentifier("home.plan.showEstimate")
        } else {
            Button { explaining = true } label: {
                VStack(spacing: 3) {
                    Text(title.uppercased()).tracking(0.9).homeFont(11, weight: .bold, relativeTo: .caption)
                        .foregroundStyle(HomeColor.accent).lineLimit(1).minimumScaleFactor(0.72)
                    Text(time).homeFont(inWindow ? 25 : 32, weight: .bold, relativeTo: .title2)
                        .foregroundStyle(HomeColor.heading).lineLimit(type.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.58)
                    HStack(spacing: 4) {
                        Text(hint).homeFont(12, weight: .medium).foregroundStyle(HomeColor.muted)
                            .lineLimit(2).minimumScaleFactor(0.78)
                        Image(systemName: "info.circle").font(.caption).foregroundStyle(HomeColor.accent)
                    }
                }.multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 66)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(title + ", " + time + ", " + hint)
            .accessibilityHint("Show the basis of this estimate.")
            .accessibilityIdentifier("home.plan.estimate")
            .sheet(isPresented: $explaining) { explanation }
            .onChange(of: estimate) { _ in explaining = false }
        }
    }

    private var explanation: some View {
        VStack(spacing: 12) {
            ScrollView {
                VStack(spacing: 12) {
                    Text(isNight ? "Bedtime estimate" : "Next nap estimate")
                        .homeFont(16, weight: .bold).accessibilityAddTraits(.isHeader)
                    Text(format.dashboardTime(estimate.time)).homeFont(34, weight: .bold, relativeTo: .title)
                    if let window = estimate.window {
                        Text(format.dashboardWindow(window)).homeFont(15).foregroundStyle(HomeColor.muted)
                    }
                    if let anchor = copy.plan.assessment.anchor, estimate.time > anchor.date {
                        let duration = TimeFormat.minutes(Int(estimate.time.timeIntervalSince(anchor.date) / 60))
                        let source = copy.plan.naps.contains { $0.end == anchor.date } ? "the last nap ended" : "morning wake"
                        Text("This estimate is about \(duration) after \(source) at \(format.dashboardTime(anchor.date)). Follow your baby’s cues as the time approaches.")
                            .homeFont(15).multilineTextAlignment(.center).padding(.vertical, 6)
                    }
                    if let last = copy.plan.naps.last, let start = last.start, let end = last.end {
                        row("Last nap", format.dashboardWindow(start...end))
                        Divider()
                    }
                    row("Based on", estimate.source.homeLabel)
                }.padding(.top, 12)
            }
            Button("Done") { explaining = false }
                .buttonStyle(HomeActionStyle(primary: true, minHeight: 48))
                .accessibilityIdentifier("home.plan.estimate.done")
        }
        .padding(22).foregroundStyle(HomeColor.ink)
        .background(HomeColor.stage.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .presentationDetents(type >= .xxLarge ? [.large] : [.height(424), .large])
    }

    private func row(_ title: String, _ value: String) -> some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return layout {
            Text(title).homeFont(13).foregroundStyle(HomeColor.muted)
            if type < .xxLarge { Spacer() }
            Text(value).homeFont(14, weight: .semibold)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}
