import SwiftUI

struct HomeSleepOverviewCard: View {
    let plan: HomePlanPresentation
    let compact: Bool
    let onDetails: () -> Void

    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicType

    private var format: HomeDateFormat { .init(calendar: plan.calendar, locale: locale) }
    private var metrics: HomeSleepOverview { plan.overview }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 4) {
                Text(total)
                    .homeFont(31, weight: .bold, relativeTo: .largeTitle)
                    .tracking(-0.9)
                    .monospacedDigit()
                    .accessibilityIdentifier("home.overview.total")
                Text(totalLabel)
                    .homeFont(12, relativeTo: .footnote)
                    .foregroundStyle(HomeColor.muted)
            }
            .padding(.top, 14)

            if dynamicType.isAccessibilitySize {
                VStack(spacing: 8) { tiles }
                    .padding(.top, 16)
            } else {
                HStack(alignment: .top, spacing: compact ? 8 : 10) { tiles }
                    .padding(.top, 16)
            }

            Divider().overlay(HomeColor.line)
                .padding(.top, 14)
            VStack(alignment: .leading, spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Text("Wake to next wake").foregroundStyle(HomeColor.muted).fixedSize()
                        scopeLabel.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Wake to next wake").foregroundStyle(HomeColor.muted)
                        scopeLabel
                    }
                }
                Text(completeness).foregroundStyle(HomeColor.muted)
            }
            .homeFont(11, relativeTo: .caption)
            .padding(.top, 11)

            Button(action: onDetails) {
                HStack(spacing: 5) {
                    Text("View day details")
                    Image(systemName: "chevron.right")
                        .homeFont(9, weight: .semibold, relativeTo: .caption)
                        .accessibilityHidden(true)
                }
                .homeFont(13, weight: .semibold, relativeTo: .subheadline)
                .foregroundStyle(HomeColor.accent)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(HomeColor.card, in: RoundedRectangle(cornerRadius: 22))
                .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(HomeColor.line).allowsHitTesting(false) }
                .contentShape(RoundedRectangle(cornerRadius: 22))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.overview.details")
            .padding(.top, 12)
        }
        .foregroundStyle(HomeColor.ink)
        .padding(.horizontal, compact ? 12 : 16)
        .padding(.vertical, compact ? 14 : 16)
        .modifier(HomeCardSurface(overview: true))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.sleepOverview")
    }

    private var header: some View {
        let title = HomeSectionLabel(title: "SLEEP OVERVIEW", art: .overview, tracking: 0.5)
        let day = Text(format.day(plan.day))
            .homeFont(11, relativeTo: .caption)
            .foregroundStyle(HomeColor.muted)
            .accessibilityLabel(Text(format.fullDay(plan.day)))
            .accessibilityIdentifier("home.overview.date")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { title.fixedSize(); Spacer(minLength: 0); day.fixedSize() }
            VStack(alignment: .leading, spacing: 6) { title; day }
        }
    }

    @ViewBuilder private var tiles: some View {
        tile("Naps", value: plan.readable ? metrics.napCount.formatted() : "—",
             note: metrics.ongoingNap ? String(localized: "1 in progress") :
                    metrics.napCount == 0 ? String(localized: "None recorded") :
                    plan.hasIncompleteNight ? String(localized: "Recorded naps") : String(localized: "Recorded"))
        tile("Awake breaks", value: plan.readable ? metrics.breakCount.formatted() : "—",
             note: metrics.breakMinutes.map(TimeFormat.minutes) ?? (metrics.breakCount > 0
                    ? String(localized: "Time unconfirmed") : String(localized: "None recorded")), warm: true)
        tile("Night sleep", value: metrics.nightMinutes.map(TimeFormat.minutes) ?? "—",
             note: metrics.ongoingNight ? String(localized: "In progress") : metrics.hasNight
                    ? (metrics.nightMinutes == nil ? String(localized: "Time unconfirmed") : String(localized: "Recorded"))
                    : String(localized: "Not recorded"))
    }

    private func tile(_ label: LocalizedStringKey, value: String, note: String, warm: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).homeFont(11, relativeTo: .caption)
                .foregroundStyle(warm ? HomeColor.warm : HomeColor.muted)
            Text(value)
                .homeFont(compact ? 17 : 18, weight: .semibold, relativeTo: .headline)
                .tracking(-0.35)
                .monospacedDigit()
            Text(plan.readable ? note : String(localized: "Unavailable"))
                .homeFont(11, relativeTo: .caption)
                .foregroundStyle(HomeColor.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 10)
        .padding(.horizontal, 9)
        .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
        .background(warm ? HomeColor.breakTile : HomeColor.metric, in: RoundedRectangle(cornerRadius: 13))
        .accessibilityElement(children: .combine)
    }

    private var totalLabel: String {
        if !plan.readable { return String(localized: "Sleep records unavailable") }
        if metrics.recordedMinutes == nil { return String(localized: "No confirmed sleep duration") }
        if plan.hasIncompleteNight { return String(localized: "Recorded daytime sleep") }
        if !plan.isHistorical || metrics.includesElapsedSleep { return String(localized: "Recorded sleep so far") }
        return String(localized: "Recorded net sleep")
    }

    private var total: String {
        guard let minutes = metrics.recordedMinutes else { return "—" }
        if plan.hasIncompleteNight, minutes >= 60, (1...9).contains(minutes % 60) {
            let remainder = (minutes % 60).formatted(.number.precision(.integerLength(2)).locale(locale))
            return String(localized: "\(minutes / 60)h \(remainder)m")
        }
        return TimeFormat.minutes(minutes)
    }

    private var scope: String {
        let wake = metrics.wake.map(format.time) ?? String(localized: "Wake unconfirmed")
        let following = metrics.followingWake.map { format.end($0, after: plan.day) } ?? String(localized: "next wake pending")
        return "\(wake) → \(following)"
    }

    private var scopeLabel: some View { Text(scope).foregroundStyle(HomeColor.ink).monospacedDigit() }

    private var completeness: String {
        guard plan.readable else { return String(localized: "Protected records could not be read.") }
        switch metrics.limitation {
        case .conflict: return String(localized: "Some sleep records overlap and need review.")
        case .unresolvedBreak: return String(localized: "An unconfirmed awake break may affect these totals.")
        default: break
        }
        if metrics.includesElapsedSleep {
            return String(localized: "Ongoing sleep is counted up to now.")
        }
        if metrics.limitation == .unresolved { return String(localized: "A sleep end still needs confirmation.") }
        if plan.hasIncompleteNight { return String(localized: "Night sleep is missing; this day is incomplete.") }
        if metrics.coverage == .confirmedComplete { return String(localized: "Daytime recording reviewed.") }
        if metrics.coverage == .incomplete { return String(localized: "Daytime recording marked incomplete.") }
        return String(localized: "Recording coverage is unconfirmed.")
    }
}
