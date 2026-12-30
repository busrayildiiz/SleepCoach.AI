import SwiftUI

struct HistorySleepStrip: View {
    let day: HistoryDay
    let calendar: Calendar
    let now: Date
    var metric: HistoryMapMetric = .total

    var body: some View {
        let bars = HistoryStripSegment.segments(day: day, calendar: calendar, now: now)
        Canvas { context, size in
            for bar in bars {
                let width = max(2.5, size.width * CGFloat(bar.end - bar.start))
                let x = min(size.width - width, size.width * CGFloat(bar.start))
                let rect = CGRect(x: x, y: 0, width: width, height: size.height)
                let path = Path(roundedRect: rect, cornerRadius: bar.kind == .break ? 1.5 : 3.5)
                let dim = (metric == .night && bar.owner == .dayNap) || (metric == .naps && bar.owner == .nightSleep)
                context.opacity = dim ? 0.26 : 1
                switch bar.kind {
                case .dayNap:
                    context.fill(path, with: .color(HistoryPalette.nap))
                case .nightSleep:
                    let gradient = Gradient(colors: [HistoryPalette.night, HomeColor.ribbon])
                    context.fill(path, with: .linearGradient(gradient, startPoint: rect.origin,
                                                              endPoint: CGPoint(x: rect.maxX, y: 0)))
                case .break:
                    context.stroke(path, with: .color(HomeColor.card), lineWidth: 2)
                    context.fill(path, with: .color(HistoryPalette.awake))
                }
            }
        }
        .background(HomeColor.track.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .accessibilityHidden(true)
    }
}

struct HistoryWeekCard: View {
    let days: [HistoryDay]
    let calendar: Calendar
    let end: Date
    let today: Date
    let now: Date
    let navigate: (Int) -> Void
    let pick: () -> Void
    let select: (Date) -> Void

    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.locale) private var locale
    @State private var showAverage = false
    private var week: HistoryWeek { .init(samples: days.compactMap(\.sample), calendar: calendar) }
    private var stacked: Bool { type >= .xxLarge }
    private var dateWidth: CGFloat { stacked ? 0 : 60 }
    private var totalWidth: CGFloat { stacked ? 0 : 68 }
    private var format: HomeDateFormat { .init(calendar: calendar, locale: locale) }

    var body: some View {
        HistoryCard(dayOverview: true) {
            VStack(spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        heading.fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        controls.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(spacing: 0) { heading; controls }
                }
                HStack {
                    average
                    Spacer(minLength: 0)
                    if !stacked { HistoryArt("TodaySleepNightActive", 78) }
                }
                axis
                VStack(spacing: 0) {
                    ForEach(days) { item in row(item) }
                }
                .background { if !stacked { guides } }
                legend.padding(.top, 6)
            }
        }
        .sheet(isPresented: $showAverage) {
            HistoryAverageSheet(days: days, calendar: calendar, select: select)
        }
        HistoryCard {
            let layout = stacked ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 4))
            layout {
                metric("HistoryWake", "Avg. wake", format.historyClock(week.clock(\.wake)))
                metric("TodaySleepZzzCloud", "Avg. naps", week.average(\.naps).map(TimeFormat.minutes))
                metric("HistoryBedtime", "Avg. bedtime", format.historyClock(week.clock(\.bedtime)))
            }
        }
    }

    private var heading: some View {
        HistoryHeading(art: "HistorySummary", title: "Weekly average")
    }

    private var controls: some View {
        HStack(spacing: 0) {
            step(-1)
            Button(action: pick) {
                HStack(spacing: 3) {
                    Text((days.first?.id ?? end)..<end, format: .interval.month(.abbreviated).day())
                        .homeFont(13, weight: .semibold)
                    Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(HomeColor.accent)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Select week ending \(format.fullDay(end))")
            .accessibilityIdentifier("history.week.period")
            step(1)
        }
    }

    private func step(_ direction: Int) -> some View {
        let disabled = direction > 0 && end >= today
        return Button { navigate(direction) } label: {
            Image(systemName: direction < 0 ? "chevron.backward" : "chevron.forward")
                .font(.subheadline.weight(.semibold)).foregroundStyle(HomeColor.accent)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .disabled(disabled).opacity(disabled ? 0.35 : 1)
        .accessibilityLabel(direction < 0 ? "Previous week" : "Next week")
        .accessibilityIdentifier(direction < 0 ? "history.previous" : "history.next")
    }

    private var average: some View {
        let count = week.samples.count
        let label = count == 7 ? "All 7 days recorded" : (count == 0 ? "No complete days" : "Based on \(count) of 7 days")
        return Button { showAverage = true } label: {
            VStack(alignment: .leading, spacing: 4) {
                if let total = week.average(\.total) {
                    HistoryAmount(minutes: total)
                } else {
                    Text("—").homeFont(35, weight: .semibold).accessibilityHidden(true)
                }
                HStack(spacing: 4) {
                    Text(label).homeFont(13, weight: .medium)
                        .foregroundStyle(count == 7 ? HomeColor.muted : HomeColor.warm)
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(HomeColor.accent)
                }
            }.multilineTextAlignment(.leading).padding(.vertical, 4).contentShape(Rectangle())
        }
        .accessibilityHint("Review days included in this average.")
        .accessibilityIdentifier("history.week.average")
    }

    private var axis: some View {
        GeometryReader { proxy in
            ForEach(HistoryStripSegment.ticks, id: \.self) { hour in
                if !type.isAccessibilitySize || hour == 0 || hour == 26 {
                    Text(axisLabel(hour)).homeFont(10.5, weight: .semibold, relativeTo: .caption2)
                        .fixedSize()
                        .position(x: tickX(hour, width: proxy.size.width), y: proxy.size.height / 2)
                }
            }
        }
        .foregroundStyle(HomeColor.muted)
        .frame(height: type.isAccessibilitySize ? 38 : 24)
        .padding(.leading, dateWidth).padding(.trailing, totalWidth)
        .accessibilityHidden(true)
    }

    private func axisLabel(_ offset: Int) -> String {
        let hour = (6 + offset) % 24
        if locale.hourCycle == .zeroToTwentyThree || locale.hourCycle == .oneToTwentyFour {
            return String(format: "%02d", hour)
        }
        let clock = hour % 12 == 0 ? 12 : hour % 12
        return "\(clock)" + (hour < 12 ? "am" : "pm")
    }

    private func tickX(_ hour: Int, width: CGFloat) -> CGFloat {
        let margin: CGFloat = type.isAccessibilitySize ? 35 : (stacked ? 16 : 0)
        return min(width - margin, max(margin, width * CGFloat(hour) / 26))
    }

    private var guides: some View {
        GeometryReader { proxy in
            ForEach(HistoryStripSegment.ticks, id: \.self) { hour in
                let x = tickX(hour, width: proxy.size.width)
                Path { path in
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: proxy.size.height))
                }
                .stroke(HomeColor.line, style: StrokeStyle(lineWidth: 1, dash: hour == 0 || hour == 26 ? [] : [3, 3]))
            }
        }.padding(.leading, dateWidth).padding(.trailing, totalWidth).accessibilityHidden(true)
    }

    private func row(_ day: HistoryDay) -> some View {
        Button { select(day.id) } label: {
            Group {
                if stacked {
                    VStack(spacing: 7) {
                        HStack { dateLabel(day); Spacer(); trailing(day) }
                        ribbon(day)
                    }.padding(.vertical, 10)
                } else {
                    HStack(spacing: 0) {
                        dateLabel(day).frame(width: dateWidth, alignment: .leading)
                        ribbon(day)
                        trailing(day).frame(width: totalWidth, alignment: .trailing)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(day.id.formatted(date: .complete, time: .omitted))
        .accessibilityValue(summary(day))
        .accessibilityHint("View daily records.")
        .accessibilityIdentifier("history.bar.\(Int(day.id.timeIntervalSince1970))")
    }

    private func summary(_ day: HistoryDay) -> String {
        guard let sample = day.sample else { return day.status.explanation }
        var result = "\(TimeFormat.minutes(sample.total)), night \(TimeFormat.minutes(sample.night)), naps \(TimeFormat.minutes(sample.naps))"
        if let awake = day.awake, awake > 0 { result += ", awake \(TimeFormat.minutes(awake))" }
        return result
    }

    private func dateLabel(_ day: HistoryDay) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(day.id, format: format.base.weekday(.abbreviated))
                .homeFont(12, weight: .medium).foregroundStyle(HomeColor.muted)
            Text(day.id, format: format.base.day()).homeFont(13, weight: .semibold)
        }.lineLimit(1).minimumScaleFactor(0.75)
    }

    @ViewBuilder private func trailing(_ day: HistoryDay) -> some View {
        if let sample = day.sample {
            Text(TimeFormat.minutes(sample.total)).homeFont(13, weight: .semibold)
                .lineLimit(1).minimumScaleFactor(0.75)
        } else {
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(HomeColor.accent)
        }
    }

    @ViewBuilder private func ribbon(_ day: HistoryDay) -> some View {
        if day.sample != nil {
            HistorySleepStrip(day: day, calendar: calendar, now: now).frame(height: 15)
        } else {
            HStack(spacing: 6) {
                if day.needsHistoryReview {
                    Circle().strokeBorder(HomeColor.warm, lineWidth: 1.5).frame(width: 8, height: 8)
                } else {
                    Text(day.status == .empty ? "–" : "…")
                }
                Text(day.status == .night ? "Missing night sleep" : day.status.explanation)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .homeFont(12, weight: .medium).foregroundStyle(HomeColor.muted)
            .frame(maxWidth: .infinity, minHeight: 28).background(HomeColor.card)
        }
    }

    private var legend: some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 18))
        return layout {
            key(HistoryPalette.night, "Night sleep")
            key(HistoryPalette.nap, "Naps")
            key(HistoryPalette.awake, "Awake")
        }
    }

    private func key(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).homeFont(12, weight: .medium).foregroundStyle(HomeColor.muted)
        }
    }

    private func metric(_ art: String, _ title: String, _ value: String?) -> some View {
        VStack(spacing: 2) {
            HistoryArt(art, 35)
            Text(title).homeFont(12, weight: .medium).foregroundStyle(HomeColor.muted)
            Text(value ?? "–").homeFont(16, weight: .semibold)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }
}
