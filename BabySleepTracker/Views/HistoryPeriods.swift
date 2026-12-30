import SwiftUI

enum HistoryPalette {
    static let control = HomeColor.adaptive(0xEDE6ED, 0x302938)
    static let nap = HomeColor.adaptive(0xC2A6F0, 0xE2CCFE)
    static let night = HomeColor.adaptive(0x8553BB, 0xA686D7)
    static let awake = HomeColor.adaptive(0xF4AF54, 0xF1C072)
}

// Use the device clock convention for the chart, its labels and the drill-down.
extension HomeDateFormat {
    func historyTime(_ date: Date) -> String {
        date.formatted(base.hour().minute(.twoDigits))
    }

    func historyEnd(_ date: Date, after start: Date) -> String {
        let time = historyTime(date)
        return calendar.isDate(date, inSameDayAs: start) ? time : time + " · " + day(date)
    }

    func historyClock(_ minutes: Int?) -> String? {
        guard let minutes else { return nil }
        return calendar.date(from: DateComponents(hour: minutes / 60, minute: minutes % 60)).map(historyTime)
    }
}

struct HistoryCalendarIcon: View {
    let size: CGFloat

    var body: some View {
        Image(systemName: "calendar").font(.system(size: size, weight: .medium))
            .foregroundStyle(HomeColor.accent).accessibilityHidden(true)
    }
}

extension HistoryDay {
    var needsHistoryReview: Bool { status.review || status == .unverified }
}

private struct HistoryMark: View {
    let status: HistoryDay.Status
    var selected = false
    var body: some View {
        Group {
            if status == .empty {
                Capsule().fill(selected ? HomeColor.primaryInk : HomeColor.muted).frame(width: 7, height: 1.5)
            } else if status == .unavailable {
                Text("?").font(.caption)
            } else if status.review || status == .unverified {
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
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Text(day.id, format: .dateTime.weekday(.abbreviated)).homeFont(12, weight: .semibold)
                    .foregroundStyle(selected ? HomeColor.primaryInk : (today ? HomeColor.accent : HomeColor.muted))
                Text(day.id, format: .dateTime.day()).homeFont(18, weight: .semibold)
                    .foregroundStyle(selected ? HomeColor.primaryInk : (today ? HomeColor.accent : HomeColor.ink))
                HistoryMark(status: day.status, selected: selected)
            }.lineLimit(1).minimumScaleFactor(0.65)
                .frame(maxWidth: .infinity, minHeight: 65)
                .background(selected ? HomeColor.primary : .clear, in: RoundedRectangle(cornerRadius: 18))
                .overlay {
                    if today && !selected {
                        RoundedRectangle(cornerRadius: 18).strokeBorder(HomeColor.accent.opacity(0.65), lineWidth: 1)
                    }
                }.padding(.horizontal, 2).contentShape(Rectangle())
        }.accessibilityLabel(day.id.formatted(date: .complete, time: .omitted))
            .accessibilityValue((today ? "Today. " : "") + day.status.explanation)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("history.strip." + String(Int(day.id.timeIntervalSince1970)))
    }
}

struct HistoryReviewList: View {
    let items: [HistoryDay]
    let week: Bool
    let select: (Date) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if !items.isEmpty {
            HistoryCard {
                HStack {
                    HistoryHeading(art: "HistoryPlan", title: week ? "Excluded days" : "To review")
                    if !week { Text(items.count == 1 ? "1 day" : "\(items.count) days").homeFont(13, weight: .semibold) }
                }
                ForEach(items) { item in
                    if item.id != items.first?.id { Divider().padding(.leading, 44) }
                    Button { select(item.id) } label: {
                        HStack(spacing: 10) {
                            if item.status == .empty || item.status == .unavailable {
                                HistoryCalendarIcon(size: 22).frame(width: 36)
                            } else if item.status == .night || item.status == .wake {
                                HistoryArt(item.status == .night ? "HistoryBedtimeMissing" : "HistoryWakeMissing", 36)
                                    .opacity(scheme == .dark ? 0.60 : 0.70)
                            } else if item.status == .overnight || item.status == .nightEnd {
                                HistoryArt("TodaySleepNightActive", 36)
                            } else {
                                HistoryArt(item.active?.kind == .dayNap ? "TodaySleepNapActive" : "HistoryPlan", 36)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.id, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                                    .homeFont(15, weight: .semibold)
                                Text(item.status.explanation).homeFont(12.5).foregroundStyle(HomeColor.muted)
                            }.multilineTextAlignment(.leading)
                            Spacer()
                            if week {
                                Text(item.status == .empty ? "Add" : (item.needsHistoryReview ? "Review" : "View"))
                                    .homeFont(14, weight: .semibold)
                                    .foregroundStyle(item.needsHistoryReview ? HomeColor.warm : HomeColor.ink)
                            }
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(HomeColor.accent)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.accessibilityIdentifier("history.review.\(Int(item.id.timeIntervalSince1970))")
                }
            }
        }
    }
}

struct HistoryAverageSheet: View {
    let days: [HistoryDay]
    let calendar: Calendar
    var monthly = false
    let select: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var type

    private var averages: HistoryWeek { .init(samples: days.compactMap(\.sample), calendar: calendar) }
    private var excluded: [HistoryDay] {
        days.reversed().filter { monthly ? $0.needsHistoryReview : $0.sample == nil }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let first = days.first?.id, let last = days.last?.id {
                        if monthly {
                            Text(first, format: .dateTime.month(.wide).year())
                        } else {
                            Text(first..<last, format: .interval.month(.abbreviated).day().year())
                        }
                    }
                    if days.contains(where: { $0.status == .unavailable }) {
                        Text(HistoryDay.Status.unavailable.explanation)
                    } else {
                        explanation
                        if !averages.samples.isEmpty { values }
                        if monthly {
                            let empty = days.filter { $0.status == .empty }.count
                            Text("\(excluded.count) to review · \(empty) without records")
                                .homeFont(13, weight: .medium)
                        }
                        HistoryReviewList(items: excluded, week: !monthly) { date in
                            dismiss()
                            select(date)
                        }
                        .foregroundStyle(HomeColor.ink)
                    }
                }
                .homeFont(14, weight: .medium)
                .foregroundStyle(HomeColor.muted)
                .multilineTextAlignment(.center)
                .padding(18)
            }
            .background(HomeColor.stage.ignoresSafeArea())
            .navigationTitle(monthly ? "Month summary" : "Week summary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("history.summary.done")
                }
            }
        }
        .buttonStyle(.plain)
        .tint(HomeColor.accent)
        .presentationDragIndicator(.visible)
    }

    private var explanation: some View {
        let count = averages.samples.count
        let message = count == 0 ? "No complete days to average yet." :
            "Averages include \(count) complete \(count == 1 ? "day" : "days")."
        return Text(message + " Night sleep counts toward the day it starts. Time awake is deducted.")
    }

    private var values: some View {
        let stats = averages
        let format = HomeDateFormat(calendar: calendar, locale: locale)
        return VStack(spacing: 12) {
            row("Avg. daily sleep", stats.average(\.total).map(TimeFormat.minutes))
            Divider()
            row("Avg. night sleep", stats.average(\.night).map(TimeFormat.minutes))
            Divider()
            row("Avg. daytime sleep", stats.average(\.naps).map(TimeFormat.minutes))
            Divider()
            row("Avg. wake time", format.historyClock(stats.clock(\.wake)))
            Divider()
            row("Avg. bedtime", format.historyClock(stats.clock(\.bedtime)))
        }
        .padding(16)
        .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 18))
    }

    private func row(_ label: String, _ value: String?) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
        return layout {
            Text(label)
            if !type.isAccessibilitySize { Spacer() }
            Text(value ?? "–").fontWeight(.bold).foregroundStyle(HomeColor.ink)
        }
        .accessibilityElement(children: .combine)
    }
}
