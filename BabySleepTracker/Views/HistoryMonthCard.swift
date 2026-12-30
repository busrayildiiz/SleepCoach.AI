import SwiftUI

struct HistoryMonthCard: View {
    let days: [HistoryDay]
    let period: HistoryPeriod
    let date: Date
    let now: Date
    @Binding var metric: HistoryMapMetric
    let navigate: (Int) -> Void
    let focus: (Date) -> Void
    let select: (Date) -> Void

    @Environment(\.dynamicTypeSize) private var type
    @State private var summary = false
    private var calendar: Calendar { period.calendar }
    private var averages: HistoryWeek { .init(samples: days.compactMap(\.sample), calendar: calendar) }
    private var empty: Bool { !days.isEmpty && days.allSatisfy { $0.status == .empty } }
    private var canAdvance: Bool { !calendar.isDate(date, equalTo: period.today, toGranularity: .month) }

    var body: some View {
        HistoryCard(dayOverview: true) {
            header
            if days.contains(where: { $0.status == .unavailable }) {
                Text(HistoryDay.Status.unavailable.explanation)
                    .homeFont(15).foregroundStyle(HomeColor.muted).padding(.vertical)
            } else {
                if empty {
                    VStack(spacing: 5) {
                        HistoryArt("TodaySleepNightActive", 65)
                        Text("No sleep recorded").homeFont(18, weight: .semibold)
                        Text("Choose a day to add a record.").homeFont(13).foregroundStyle(HomeColor.muted)
                    }
                } else {
                    filters
                }
                grid
                if !averages.samples.isEmpty { legend }
            }
        }
        if !empty, let item = days.first(where: { $0.id == date }), item.status != .unavailable {
            MonthDayPreview(day: item, period: period, now: now, metric: metric) { select(item.id) }
                .id("history.month.preview")
            summaryButton
                .sheet(isPresented: $summary) {
                    HistoryAverageSheet(days: days, calendar: calendar, monthly: true, select: select)
                }
        }
    }

    private var header: some View {
        let layout = type >= .xLarge ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            if empty {
                HStack {
                    HistoryCalendarIcon(size: 22)
                    Text("SLEEP CALENDAR").homeFont(12, weight: .bold).foregroundStyle(HomeColor.accent)
                }.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HistoryHeading(art: "HistorySummary", title: "Daily averages")
            }
            HStack(spacing: 0) {
                step(-1)
                step(1)
                Button { select(period.today) } label: {
                    Text("Today").homeFont(13, weight: .semibold)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(HomeColor.inset, in: Capsule()).frame(minHeight: 44)
                }.accessibilityIdentifier("history.month.today")
            }.foregroundStyle(HomeColor.accent)
        }
    }

    private func step(_ direction: Int) -> some View {
        let disabled = direction > 0 && !canAdvance
        return Button { navigate(direction) } label: {
            Image(systemName: direction < 0 ? "chevron.backward" : "chevron.forward")
                .font(.subheadline.weight(.semibold))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .disabled(disabled).opacity(disabled ? 0.35 : 1)
        .accessibilityLabel(direction < 0 ? "Previous month" : "Next month")
        .accessibilityIdentifier(direction < 0 ? "history.previous" : "history.next")
    }

    private var filters: some View {
        let stats = averages
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 7)) : AnyLayout(HStackLayout(spacing: 7))
        return layout {
            ForEach(HistoryMapMetric.allCases, id: \.self) { option in
                let chosen = metric == option
                let value = stats.average(option.field).map(TimeFormat.minutes)
                let shape = RoundedRectangle(cornerRadius: 17)
                Button { metric = option } label: {
                    VStack(spacing: 2) {
                        Text(option.rawValue).homeFont(12.5, weight: .semibold)
                            .foregroundStyle(chosen ? HomeColor.accent : HomeColor.muted)
                        Text(value ?? "–").homeFont(16, weight: .bold)
                            .foregroundStyle(chosen ? HomeColor.accent : HomeColor.ink)
                            .lineLimit(1).minimumScaleFactor(0.72)
                    }
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background(chosen ? HomeColor.inset : HomeColor.card.opacity(0.82), in: shape)
                    .overlay(shape.strokeBorder(chosen ? HomeColor.ribbon : HomeColor.line, lineWidth: 1.2))
                    .contentShape(shape)
                }
                .accessibilityLabel("\(option.rawValue), daily average")
                .accessibilityValue(value ?? "No complete days")
                .accessibilityAddTraits(chosen ? .isSelected : [])
                .accessibilityIdentifier("history.month.metric." + option.rawValue.lowercased())
            }
        }
    }

    private var grid: some View {
        let dates = period.month(date)
        let symbols = calendar.shortStandaloneWeekdaySymbols
        let leading = period.leadingSpaces(dates.first ?? date)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 0), count: 7),
                         spacing: 0) {
            ForEach(0..<7, id: \.self) { index in
                Text(symbols[(calendar.firstWeekday - 1 + index) % 7])
                    .homeFont(12, weight: .semibold).foregroundStyle(HomeColor.muted)
                    .lineLimit(1).minimumScaleFactor(0.55).frame(minHeight: 24)
                    .accessibilityHidden(true)
            }
            ForEach((-leading)..<0, id: \.self) { _ in Color.clear.frame(height: 1) }
            ForEach(days) { item in
                let selected = item.id == date
                MonthDayCell(item: item, metric: metric, selected: selected, today: item.id == period.today,
                             opensDay: selected || empty) {
                    if selected || empty { select(item.id) } else { focus(item.id) }
                }
            }
            ForEach(dates.filter { $0 > period.today }, id: \.self) { future in
                Text(future, format: .dateTime.day()).homeFont(15, weight: .semibold)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .foregroundStyle(HomeColor.muted.opacity(0.4)).frame(minHeight: 46).accessibilityHidden(true)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var legend: some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 13))
        return layout {
            ForEach(HistoryMapMetric.Tone.allCases, id: \.self) { tone in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 4).fill(tone.background).frame(width: 11, height: 11)
                    Text(metric.legend(tone)).homeFont(12, weight: .medium, relativeTo: .caption)
                        .foregroundStyle(HomeColor.muted)
                }
            }
        }.accessibilityHidden(true) // Each cell already announces its exact recorded duration.
    }

    private var summaryButton: some View {
        let count = averages.samples.count
        let review = days.filter(\.needsHistoryReview).count
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 8))
        return Button { summary = true } label: {
            HistoryCard {
                HStack(spacing: 10) {
                    HistoryCalendarIcon(size: 22)
                    layout {
                        Text(count == 1 ? "1 complete day" : "\(count) complete days")
                            .homeFont(15, weight: .bold)
                        if type < .xxLarge { Spacer(minLength: 0) }
                        Text("\(review) to review").homeFont(14, weight: .semibold).foregroundStyle(HomeColor.warm)
                    }
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(HomeColor.accent)
                }.frame(maxWidth: .infinity, minHeight: 28).contentShape(Rectangle())
            }
        }
        .accessibilityHint("View month summary.")
        .accessibilityIdentifier("history.month.summary")
    }
}

private extension HistoryMapMetric.Tone {
    var background: Color {
        switch self {
        case .light: return HomeColor.adaptive(0xEEE4FB, 0x40344E)
        case .middle: return HomeColor.adaptive(0xD4BDF4, 0x735893)
        case .deep: return HomeColor.adaptive(0x875DBC, 0xC7A6F3)
        }
    }

    var foreground: Color {
        switch self {
        case .light: return HomeColor.adaptive(0x674791, 0xEEE1FC)
        case .middle: return HomeColor.adaptive(0x4C336D, 0xFFF6FF)
        case .deep: return HomeColor.adaptive(0xFFFFFF, 0x2B1A40)
        }
    }
}

private struct MonthDayCell: View {
    let item: HistoryDay
    let metric: HistoryMapMetric
    let selected: Bool
    let today: Bool
    let opensDay: Bool
    let action: () -> Void

    private var tone: HistoryMapMetric.Tone? { item.sample.map(metric.tone(for:)) }
    private var background: Color {
        if let tone { return tone.background }
        if item.needsHistoryReview { return HomeColor.breakTile }
        return item.status == .empty ? HomeColor.adaptive(0xF8F4F8, 0x302A35) : HomeColor.card
    }

    private var foreground: Color {
        if let tone { return tone.foreground }
        if item.needsHistoryReview { return HomeColor.warm }
        return today ? HomeColor.accent : HomeColor.muted
    }

    private var value: String {
        let prefix = today ? "Today. " : ""
        if let sample = item.sample {
            return prefix + metric.rawValue + " " + TimeFormat.minutes(sample[keyPath: metric.field])
        }
        return prefix + item.status.explanation
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13)
        return Button(action: action) {
            Text(item.id, format: .dateTime.day())
                .homeFont(15.5, weight: .bold).foregroundStyle(foreground)
                .lineLimit(1).minimumScaleFactor(0.65)
                .padding(.bottom, tone == nil ? 6 : 0)
                .frame(maxWidth: 40, minHeight: 39)
                .overlay(alignment: .bottom) { indicator.padding(.bottom, 4) }
                .background(background, in: shape)
                .overlay {
                    if item.status == .empty {
                        shape.strokeBorder(HomeColor.line, style: StrokeStyle(lineWidth: 1.1, dash: [3, 2]))
                    } else if today {
                        shape.strokeBorder(HomeColor.ribbon, lineWidth: 1.1)
                    }
                }
                .overlay {
                    if selected {
                        RoundedRectangle(cornerRadius: 16).stroke(HomeColor.accent, lineWidth: 1.7).padding(-2.5)
                    }
                }
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: 46)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(item.id.formatted(date: .complete, time: .omitted))
        .accessibilityValue(value)
        .accessibilityHint(opensDay ? "Open daily records." : "Preview this day.")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("history.month.\(Int(item.id.timeIntervalSince1970))")
    }

    @ViewBuilder private var indicator: some View {
        if item.needsHistoryReview {
            Circle().strokeBorder(HomeColor.warm, lineWidth: 1.4).frame(width: 6, height: 6)
        } else if item.status == .empty || (item.status == .overnight && !item.showsLiveProgress) {
            Capsule().fill(HomeColor.muted).frame(width: 6, height: 1.5)
        } else if item.sample == nil {
            Circle().fill(HomeColor.live).frame(width: 5, height: 5)
        }
    }
}

private struct MonthDayPreview: View {
    let day: HistoryDay
    let period: HistoryPeriod
    let now: Date
    let metric: HistoryMapMetric
    let open: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorScheme) private var scheme
    private var format: HomeDateFormat { .init(calendar: period.calendar, locale: locale) }
    private var dateText: String {
        day.id == period.today ? "Today" : day.id.formatted(format.base.weekday(.abbreviated).month(.abbreviated).day())
    }
    private var layout: AnyLayout {
        type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 6))
    }

    var body: some View {
        Button(action: open) {
            HistoryCard {
                HStack(spacing: 7) {
                    layout {
                        Text(dateText).homeFont(15.5, weight: .bold)
                        if type < .xxLarge { Spacer(minLength: 0) }
                        HStack(spacing: 5) {
                            if day.sample != nil {
                                Text(metric.rawValue).homeFont(12.5, weight: .medium).foregroundStyle(HomeColor.muted)
                            }
                            Text(value).homeFont(16, weight: .bold)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(HomeColor.accent)
                }
                if let sample = day.sample {
                    HistorySleepStrip(day: day, calendar: period.calendar, now: now, metric: metric)
                        .frame(height: 17)
                    layout {
                        stamp("HistoryWake", "Wake", sample.wake)
                        if type < .xxLarge { Spacer(minLength: 0) }
                        stamp("HistoryBedtime", "Bedtime", sample.bedtime)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 10) {
                        if day.status == .empty {
                            HistoryCalendarIcon(size: 24).frame(width: 36)
                        } else if day.status == .night {
                            HistoryArt("HistoryBedtimeMissing", 40).opacity(scheme == .dark ? 0.60 : 0.70)
                        } else if day.status == .wake {
                            HistoryArt("HistoryWakeMissing", 40).opacity(scheme == .dark ? 0.60 : 0.70)
                        } else if day.active != nil || day.overnight != nil {
                            HistoryArt(day.active?.kind == .dayNap ? "TodaySleepZzzCloud" : "TodaySleepNightActive", 40)
                        } else {
                            HistoryCalendarIcon(size: 24).frame(width: 36)
                        }
                        Text(note).homeFont(13.5, weight: .medium).foregroundStyle(HomeColor.muted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                }
            }
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .accessibilityHint("Open daily records.")
        .accessibilityIdentifier("history.month.preview")
    }

    private var value: String {
        if let sample = day.sample { return TimeFormat.minutes(sample[keyPath: metric.field]) }
        if day.status == .empty { return "Add a record" }
        if day.needsHistoryReview { return "Review" }
        if let minutes = day.total { return TimeFormat.minutes(minutes) + " so far" }
        return "View day"
    }

    private var note: String {
        if day.status == .empty { return "No sleep recorded for this day." }
        if day.status == .night { return "Add night sleep to complete this day." }
        if let active = day.active, !day.needsHistoryReview {
            let label = active.kind == .dayNap ? "Nap" : "Night sleep"
            return "\(label) in progress since \(format.historyTime(active.date))"
        }
        return day.status.explanation
    }

    private func stamp(_ art: String, _ label: String, _ date: Date) -> some View {
        HStack(spacing: 4) {
            HistoryArt(art, 26)
            Text("\(label) \(format.historyTime(date))").homeFont(12.5, weight: .semibold, relativeTo: .caption)
                .foregroundStyle(HomeColor.muted)
        }
    }
}
