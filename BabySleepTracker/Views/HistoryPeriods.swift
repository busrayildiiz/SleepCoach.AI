import SwiftUI

private struct HistoryMark: View {
    let status: HistoryDay.Status
    var selected = false
    var body: some View {
        Group {
            if status == .empty {
                Capsule().fill(selected ? HomeColor.primaryInk : HomeColor.muted).frame(width: 7, height: 1.5)
            } else if status == .unavailable {
                Text("?").font(.caption)
            } else if status.review {
                Circle().strokeBorder(selected ? HomeColor.primaryInk : HomeColor.warm, lineWidth: 1.6).frame(width: 7, height: 7)
            } else {
                Circle().fill(selected ? HomeColor.primaryInk : HomeColor.ribbon).frame(width: 5, height: 5)
            }
        }.frame(height: 8)
    }
}

struct HistoryDateButton: View {
    let day: HistoryDay
    var selected = false
    let today: Bool
    var month = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                if !month {
                    Text(day.id, format: .dateTime.weekday(.abbreviated)).homeFont(12, weight: .medium)
                        .foregroundStyle(selected ? HomeColor.primaryInk : HomeColor.muted)
                }
                Text(day.id, format: .dateTime.day()).homeFont(month ? 16 : 18, weight: .semibold)
                    .foregroundStyle(selected ? HomeColor.primaryInk : (today ? HomeColor.accent : HomeColor.ink))
                HistoryMark(status: day.status, selected: selected)
            }.lineLimit(1).minimumScaleFactor(0.65)
                .frame(maxWidth: .infinity, minHeight: month ? 46 : 67)
                .background(selected ? HomeColor.primary : .clear, in: RoundedRectangle(cornerRadius: 19))
                .overlay {
                    if today && !selected {
                        RoundedRectangle(cornerRadius: 16).strokeBorder(HomeColor.accent.opacity(0.65), lineWidth: 1)
                    }
                }.padding(.horizontal, 2).contentShape(Rectangle())
        }.accessibilityLabel(day.id.formatted(date: .complete, time: .omitted))
            .accessibilityValue((today ? "Today. " : "") + day.status.explanation)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("history." + (month ? "month." : "strip.") + String(Int(day.id.timeIntervalSince1970)))
    }
}

private struct PeriodNavigation: View {
    let next: Bool
    let move: (Int) -> Void
    var body: some View {
        HStack(spacing: 0) {
            ForEach([-1, 1], id: \.self) { step in
                Button { move(step) } label: {
                    Image(systemName: step < 0 ? "chevron.backward" : "chevron.forward")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.disabled(step > 0 && !next)
                    .accessibilityLabel(step < 0 ? "Previous period" : "Next period")
                    .accessibilityIdentifier(step < 0 ? "history.previous" : "history.next")
            }
        }.foregroundStyle(HomeColor.accent)
    }
}

private struct HistoryReviewList: View {
    let items: [HistoryDay]
    let week: Bool
    let select: (Date) -> Void

    var body: some View {
        if !items.isEmpty {
            HistoryCard {
                HStack {
                    HistoryHeading(art: "TodayPlanHeader", title: week ? "Excluded days" : "To review")
                    if !week { Text(items.count == 1 ? "1 day" : "\(items.count) days").homeFont(13, weight: .semibold) }
                }
                ForEach(items) { item in
                    if item.id != items.first?.id { Divider().padding(.leading, 44) }
                    Button { select(item.id) } label: {
                        HStack(spacing: 10) {
                            HistoryArt(item.status == .empty ? "HomeSleepOverview" :
                                        (item.status == .wake ? "TodaySleepMorningUnconfirmed" : "TodaySleepLikelyNext"), 36)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.id, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                                    .homeFont(15, weight: .semibold)
                                Text(item.status.explanation).homeFont(12.5).foregroundStyle(HomeColor.muted)
                            }.multilineTextAlignment(.leading)
                            Spacer()
                            if week {
                                Text(item.status == .empty ? "Add" : (item.status.review ? "Review" : "View"))
                                    .homeFont(14, weight: .semibold)
                                    .foregroundStyle(item.status.review ? HomeColor.warm : HomeColor.ink)
                            }
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(HomeColor.accent)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.accessibilityIdentifier("history.review.\(Int(item.id.timeIntervalSince1970))")
                }
            }
        }
    }
}

struct HistoryMonthCard: View {
    let days: [HistoryDay]
    let period: HistoryPeriod
    let date: Date
    let navigate: (Int) -> Void
    let select: (Date) -> Void
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let cal = period.calendar
        let dates = period.month(date)
        let symbols = cal.shortStandaloneWeekdaySymbols
        let layout = type >= .xLarge ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 0))
        HistoryCard(hero: true) {
            layout {
                HistoryHeading(art: "HomeSleepOverview", title: date.formatted(.dateTime.month(.wide).year()))
                HStack(spacing: 0) {
                    PeriodNavigation(next: !cal.isDate(date, equalTo: period.today, toGranularity: .month), move: navigate)
                    Button { select(period.today) } label: {
                        Text("Today").homeFont(13, weight: .semibold).padding(9)
                            .background(HomeColor.inset, in: Capsule()).frame(minHeight: 44)
                    }.foregroundStyle(HomeColor.accent).accessibilityIdentifier("history.month.today")
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 0), count: 7), spacing: 6) {
                ForEach(0..<7, id: \.self) { offset in
                    Text(symbols[(cal.firstWeekday - 1 + offset) % 7]).homeFont(12, weight: .medium)
                        .foregroundStyle(HomeColor.muted).lineLimit(1).minimumScaleFactor(0.55)
                }
                ForEach(0..<period.leadingSpaces(dates.first ?? date), id: \.self) { _ in Color.clear.frame(height: 1) }
                ForEach(days) { item in
                    HistoryDateButton(day: item, today: item.id == period.today, month: true) { select(item.id) }
                }
                ForEach(dates.filter { $0 > period.today }, id: \.self) { future in
                    Text(future, format: .dateTime.day()).homeFont(16).foregroundStyle(HomeColor.muted.opacity(0.48))
                        .frame(minHeight: 46).accessibilityHidden(true)
                }
            }
            Divider()
            layout {
                legend(.recorded, "Recorded")
                legend(.nightEnd, "Review")
                legend(.empty, "No records")
            }
        }
        HistoryReviewList(items: days.reversed().filter { $0.status.review }, week: false, select: select)
    }

    private func legend(_ status: HistoryDay.Status, _ title: String) -> some View {
        HStack(spacing: 5) { HistoryMark(status: status); Text(title).homeFont(12) }
            .foregroundStyle(HomeColor.muted).padding(.horizontal, 6)
    }
}

struct HistoryWeekCard: View {
    let days: [HistoryDay]
    let calendar: Calendar
    let end: Date
    let today: Date
    let navigate: (Int) -> Void
    let pick: () -> Void
    let select: (Date) -> Void
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.locale) private var locale
    private var week: HistoryWeek { .init(samples: days.compactMap(\.sample), calendar: calendar) }
    private var step: Int { max(5, Int(ceil(Double(week.samples.map(\.total).max() ?? 0) / 180))) }
    private var amber: Color { Color(red: 0.91, green: 0.72, blue: 0.45) }
    private var layout: AnyLayout {
        type >= .xxLarge ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 8))
    }

    var body: some View {
        HistoryCard(hero: true) {
            layout {
                HistoryHeading(art: "HomeSleepOverviewSummary", title: "Weekly average")
                Button(action: pick) {
                    HStack {
                        Text((days.first?.id ?? end)..<end, format: .interval.month(.abbreviated).day())
                        Image(systemName: "chevron.down").font(.caption)
                    }.homeFont(13, weight: .semibold).frame(minHeight: 44)
                }.accessibilityIdentifier("history.week.period")
            }
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    if let average = week.average(\.total) {
                        HistoryAmount(minutes: average)
                        Text(week.samples.count == 1 ? "Recorded sleep · 1 day" : "Recorded sleep · \(week.samples.count) days")
                            .homeFont(13).foregroundStyle(HomeColor.muted)
                    } else {
                        Text("No measurable days").homeFont(18, weight: .semibold)
                    }
                    Text("Missing records can affect the average.").homeFont(12).foregroundStyle(HomeColor.muted)
                }
                Spacer()
                if !type.isAccessibilitySize { HistoryArt("TodayPlanBedtime", 80) }
            }
            ViewThatFits(in: .horizontal) {
                chart.frame(minWidth: 342)
                ScrollView(.horizontal, showsIndicators: true) { chart.frame(width: 342) }
            }
            layout {
                legend(HomeColor.ribbon, "Night sleep")
                legend(amber, "Naps")
                legend(nil, "Excluded")
            }
            Divider()
            layout {
                metric("TodayPlanWakeTime", "Avg. wake", clock(week.clock(\.wake)))
                metric("TodaySleepZzzCloud", "Avg. nap total", week.average(\.naps).map(TimeFormat.minutes))
                metric("TodayPlanBedtime", "Avg. bedtime", clock(week.clock(\.bedtime)))
            }
            PeriodNavigation(next: end < today, move: navigate)
        }
        HistoryReviewList(items: days.reversed().filter { $0.sample == nil }, week: true, select: select)
    }

    private func clock(_ value: Int?) -> String? {
        guard let value else { return nil }
        return calendar.date(from: DateComponents(hour: value / 60, minute: value % 60))
            .map { HomeDateFormat(calendar: calendar, locale: locale).time($0) }
    }

    private func metric(_ art: String, _ caption: String, _ value: String?) -> some View {
        VStack(spacing: 4) {
            HistoryArt(art, 36)
            Text(caption).homeFont(12).foregroundStyle(HomeColor.muted)
            Text(value ?? "–").homeFont(16, weight: .semibold)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }

    private func legend(_ color: Color?, _ title: String) -> some View {
        HStack(spacing: 5) {
            if let color { Circle().fill(color).frame(width: 8, height: 8) }
            else { RoundedRectangle(cornerRadius: 3).stroke(style: StrokeStyle(dash: [2, 2])).frame(width: 10, height: 10) }
            Text(title).homeFont(12)
        }.foregroundStyle(HomeColor.muted)
    }

    private var chart: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach([3,2,1,0], id: \.self) { multiple in
                    HStack {
                        Text("\(multiple * step)h").homeFont(11).frame(width: 30, alignment: .trailing)
                        Rectangle().fill(HomeColor.line).frame(height: 1)
                    }.frame(height: 16)
                    if multiple != 0 { Spacer() }
                }
            }.frame(height: 178).offset(y: -8).accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach(days) { item in
                    Button { select(item.id) } label: {
                        VStack(spacing: 5) {
                            bar(item).frame(height: 162, alignment: .bottom)
                            Text(item.id, format: .dateTime.weekday(.abbreviated)).homeFont(11.5)
                            Text(item.id, format: .dateTime.day()).homeFont(13, weight: .semibold)
                        }.lineLimit(1).minimumScaleFactor(0.55).frame(maxWidth: .infinity).contentShape(Rectangle())
                    }.accessibilityLabel(item.id.formatted(date: .complete, time: .omitted))
                        .accessibilityValue(item.sample.map {
                            "\(TimeFormat.minutes($0.total)), night \(TimeFormat.minutes($0.night)), naps \(TimeFormat.minutes($0.naps))"
                        } ?? "Excluded. " + item.status.explanation)
                        .accessibilityIdentifier("history.bar.\(Int(item.id.timeIntervalSince1970))")
                }
            }.padding(.leading, 34)
        }.padding(.top, 8).foregroundStyle(HomeColor.muted)
    }

    @ViewBuilder private func bar(_ item: HistoryDay) -> some View {
        if let sample = item.sample {
            let factor = CGFloat(162) / CGFloat(step * 180)
            VStack(spacing: 0) {
                Rectangle().fill(amber).frame(height: CGFloat(sample.naps) * factor)
                LinearGradient(colors: [HomeColor.ribbon, HomeColor.primary], startPoint: .top, endPoint: .bottom)
                    .frame(height: CGFloat(sample.night) * factor)
            }.frame(width: 23).clipShape(RoundedRectangle(cornerRadius: 8))
        } else {
            Text(item.status == .empty ? "–" : "?").homeFont(14, weight: .semibold)
                .frame(width: 23, height: 124)
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(style: StrokeStyle(dash: [3,4])))
                .foregroundStyle(item.status == .empty ? HomeColor.muted : HomeColor.warm)
        }
    }
}
