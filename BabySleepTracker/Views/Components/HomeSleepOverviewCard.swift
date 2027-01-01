import SwiftUI

struct HomeSleepOverviewCard: View {
    let plan: HomePlanPresentation
    let compact: Bool
    var pausedAt: Date? = nil
    var pausedNightMinutes: Int? = nil
    let onDetails: () -> Void

    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicType

    private var format: HomeDateFormat { .init(calendar: plan.calendar, locale: locale) }
    private var metrics: HomeSleepOverview { plan.overview }
    private var displayedNight: Int? { pausedAt == nil ? metrics.nightMinutes : pausedNightMinutes }
    private var displayedTotal: Int? {
        guard pausedAt != nil else { return metrics.recordedMinutes }
        guard let all = metrics.recordedMinutes, let night = metrics.nightMinutes,
              let pausedNightMinutes, all >= night else { return nil }
        return all - night + pausedNightMinutes
    }
    private var hasSleepRecords: Bool { metrics.napCount > 0 || metrics.hasNight }

    var body: some View {
        if !plan.isHistorical {
            LearningProgressEntry(compact: true)
        }
        VStack(alignment: .leading, spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 4) {
                totalValue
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
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 16)
            }

            if !plan.isEmptyHistoricalDay {
                wakeScope
            }
            detailsButton
        }
        .foregroundStyle(HomeColor.ink)
        .padding(.horizontal, compact ? 12 : 16)
        .padding(.vertical, compact ? 14 : 16)
        .modifier(HomeCardSurface(overview: true))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.sleepOverview")
    }

    private var header: some View {
        let title = HomeSectionLabel(title: "SLEEP OVERVIEW", art: .overview)
        let day = Text(format.day(plan.day))
            .homeFont(12, relativeTo: .footnote)
            .foregroundStyle(HomeColor.muted)
            .accessibilityLabel(Text(format.fullDay(plan.day)))
            .accessibilityIdentifier("home.overview.date")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { title.fixedSize(); Spacer(minLength: 0); day.fixedSize() }
            VStack(alignment: .leading, spacing: 6) { title; day }
        }
    }

    @ViewBuilder private var wakeScope: some View {
        Rectangle().fill(HomeColor.line).frame(height: 1)
            .padding(.top, 14)
            .accessibilityHidden(true)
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
        .homeFont(12, relativeTo: .footnote)
        .padding(.top, 11)
    }

    private var detailsButton: some View {
        Button(action: onDetails) {
            HStack(spacing: 5) {
                if plan.isEmptyHistoricalDay { detailsChevron }
                Text("View day details")
                if !plan.isEmptyHistoricalDay { detailsChevron }
            }
            .homeFont(14, weight: .medium, relativeTo: .subheadline)
            .foregroundStyle(plan.isEmptyHistoricalDay ? HomeColor.ink : HomeColor.accent)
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
        .padding(.top, plan.isEmptyHistoricalDay ? 16 : 12)
    }

    private var detailsChevron: some View {
        Image(systemName: "chevron.right")
            .homeFont(9, weight: .medium, relativeTo: .caption)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var tiles: some View {
        countTile("Naps", id: "naps", count: metrics.napCount, note: napNote)
        countTile("Awake breaks", id: "breaks", count: metrics.breakCount, note: breakNote, warm: true)
        tile("Night sleep", id: "night") {
            if !plan.readable {
                metricNote(String(localized: "Unavailable"), color: HomeColor.empty)
            } else if let minutes = displayedNight {
                HomeDuration(TimeFormat.minutes(minutes), number: 19, unit: 12)
                metricNote(pausedAt != nil ? "Awake now" : metrics.ongoingNight ? String(localized: "In progress") : String(localized: "Recorded"))
            } else {
                metricNote(metrics.hasNight ? String(localized: "Time unconfirmed") : String(localized: "Not recorded"),
                           color: HomeColor.empty)
                    .padding(.top, 6)
            }
        }
    }

    private func tile<Value: View>(_ label: LocalizedStringKey, id: String, warm: Bool = false,
                                   @ViewBuilder value: () -> Value) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).homeFont(12, relativeTo: .footnote)
                .foregroundStyle(warm ? HomeColor.warm : HomeColor.muted)
            value()
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 10)
        .padding(.horizontal, 9)
        .frame(maxWidth: .infinity, minHeight: plan.isEmptyHistoricalDay ? 72 : 80,
               maxHeight: dynamicType.isAccessibilitySize ? nil : .infinity, alignment: .topLeading)
        .background(warm ? HomeColor.breakTile : HomeColor.metric, in: RoundedRectangle(cornerRadius: 13))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.overview.\(id)")
    }

    private func countTile(_ label: LocalizedStringKey, id: String, count: Int, note: String, warm: Bool = false) -> some View {
        tile(label, id: id, warm: warm) {
            if plan.readable {
                Text(count.formatted())
                    .homeFont(19, weight: .medium, relativeTo: .headline)
                    .monospacedDigit()
                    .foregroundStyle(HomeColor.value)
                metricNote(note)
            } else {
                metricNote(String(localized: "Unavailable"), color: HomeColor.empty)
            }
        }
    }

    private func metricNote(_ text: String, color: Color = HomeColor.muted) -> some View {
        Text(text).homeFont(12, relativeTo: .footnote).foregroundStyle(color)
    }

    private var napNote: String {
        if metrics.ongoingNap { return String(localized: "1 in progress") }
        if metrics.napCount == 0 { return String(localized: "None recorded") }
        if !plan.isHistorical, !plan.hasIncompleteNight, let total = metrics.recordedMinutes,
           !metrics.hasNight || metrics.nightMinutes != nil, total >= (metrics.nightMinutes ?? 0) {
            return TimeFormat.minutes(total - (metrics.nightMinutes ?? 0))
        }
        return plan.hasIncompleteNight ? String(localized: "Recorded naps") : String(localized: "Recorded")
    }

    private var breakNote: String {
        if plan.isEmptyHistoricalDay { return String(localized: "None recorded") }
        if let minutes = metrics.breakMinutes { return TimeFormat.minutes(minutes) }
        return metrics.breakCount > 0 ? String(localized: "Time unconfirmed") : String(localized: "None recorded")
    }

    @ViewBuilder private var totalValue: some View {
        if plan.readable, let minutes = displayedTotal {
            HomeDuration(total(minutes), number: 26, unit: 17)
        } else if plan.readable && hasSleepRecords {
            Text("—").homeFont(16).foregroundStyle(HomeColor.empty)
                .accessibilityLabel(Text("Duration unconfirmed"))
        } else {
            Text(plan.readable ? "No sleep recorded" : "Unavailable")
                .homeFont(19, weight: .medium, relativeTo: .headline)
                .foregroundStyle(HomeColor.empty)
        }
    }

    private var totalLabel: String {
        if !plan.readable { return String(localized: "Sleep records unavailable") }
        if !hasSleepRecords { return String(localized: "A total will appear when a record is added.") }
        if displayedTotal == nil { return String(localized: "No confirmed sleep duration") }
        if pausedAt != nil { return "Sleep before this wake · Timer running" }
        if plan.hasIncompleteNight { return String(localized: "Recorded daytime sleep") }
        if !plan.isHistorical || metrics.includesElapsedSleep { return String(localized: "Recorded sleep so far") }
        return String(localized: "Recorded net sleep")
    }

    private func total(_ minutes: Int) -> String {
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

    private var scopeLabel: some View { Text(scope).foregroundStyle(HomeColor.value).monospacedDigit() }

    private var completeness: String {
        guard plan.readable else { return String(localized: "Protected records could not be read.") }
        switch metrics.limitation {
        case .conflict: return String(localized: "Some sleep records overlap and need review.")
        case .unresolvedBreak: return String(localized: "An unconfirmed awake break may affect these totals.")
        default: break
        }
        if pausedAt != nil {
            return String(localized: "Sleep is counted up to the start of this waking.")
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
