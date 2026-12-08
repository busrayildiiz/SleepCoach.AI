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
    @Environment(\.dynamicTypeSize) private var dynamicType
    @AccessibilityFocusState private var titleFocused: Bool
    @State private var result: ScopedSleepGuidance.Result?
    @State private var retry = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(destination.title)
                        .homeFont(20, weight: .semibold, relativeTo: .title3)
                        .foregroundStyle(HomeColor.heading)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($titleFocused)
                    Spacer(minLength: 8)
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
                Text(destination.subtitle)
                    .homeFont(12, relativeTo: .footnote)
                    .foregroundStyle(HomeColor.muted)
                content
                Button("Done") { dismiss() }
                    .buttonStyle(HomeActionStyle(primary: true))
                    .padding(.top, 4)
            }
            .foregroundStyle(HomeColor.ink)
            .padding(16)
            .background(HomeColor.card, in: RoundedRectangle(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(HomeColor.line).allowsHitTesting(false) }
            .padding(.horizontal, 12)
            .padding(.vertical, 22)
        }
        .background(HomeColor.stage.ignoresSafeArea())
        .presentationDetents(dynamicType.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .accessibilityIdentifier("home.coach.sheet")
        .onAppear { titleFocused = true }
        .task(id: retry) { @MainActor in
            result = nil
            guard let request = retry == 0 ? destination.request : refresh(),
                  request.key.profile == destination.request.key.profile,
                  request.key.day == destination.request.key.day,
                  request.key.scope == destination.request.key.scope else {
                result = .stale
                return
            }
            let response = await orchestrator.scopedGuidance(for: request)
            guard !Task.isCancelled else { return }
            result = response
        }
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
            paragraph("What the records show", interpretation)
            paragraph("Your next step", nextStep)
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

    private func paragraph(_ heading: LocalizedStringKey, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(heading)
                .homeFont(13, weight: .semibold, relativeTo: .subheadline)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .homeFont(13, relativeTo: .subheadline)
                .foregroundStyle(HomeColor.muted)
                .lineSpacing(4)
        }
        .accessibilityIdentifier("home.coach.paragraph")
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
                .accessibilityIdentifier("home.update.scroll")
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
