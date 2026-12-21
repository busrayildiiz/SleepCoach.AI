import SwiftUI

struct HistoryOrbit: View {
    let day: HistoryDay
    let accounting: SleepAccounting
    let action: (HistoryAction) -> Void
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .caption) private var labelWidth: CGFloat = 58

    private struct Segment: Identifiable {
        let record: SleepRecord
        let minutes: Int
        let start: Double
        let end: Double
        var id: UUID { record.id }
        var middle: Double { (start + end) / 2 }
    }

    private func segments() -> [Segment] {
        guard let wake = day.wake, let bed = day.bedtime?.date, bed > wake,
              day.status != .conflict, day.status != .awake else { return [] }
        let span = bed.timeIntervalSince(wake)
        var result: [Segment] = []
        for nap in day.naps {
            guard let end = nap.completedEnd(at: accounting.now), nap.date >= wake, end <= bed,
                  let minutes = accounting.completedMinutes(sleepIDs: [nap.id]) else { continue }
            result.append(.init(record: nap, minutes: minutes, start: nap.date.timeIntervalSince(wake) / span,
                                end: end.timeIntervalSince(wake) / span))
        }
        return result
    }

    private func point(_ fraction: Double, _ width: CGFloat) -> CGPoint {
        CGPoint(x: width / 2 - (width / 2 - 43) * CGFloat(cos(.pi * fraction)),
                y: 92 - 71 * CGFloat(sin(.pi * fraction)))
    }

    private func curve(_ lower: Double, _ upper: Double, _ width: CGFloat) -> Path {
        Path { path in
            path.move(to: point(lower, width))
            for step in 1...100 {
                path.addLine(to: point(lower + (upper - lower) * Double(step) / 100, width))
            }
        }
    }

    private var gradient: [Color] {
        scheme == .dark ? [Color(red: 0.694, green: 0.545, blue: 0.878), Color(red: 0.867, green: 0.757, blue: 0.98)] :
            [Color(red: 0.749, green: 0.612, blue: 0.933), Color(red: 0.569, green: 0.392, blue: 0.788)]
    }

    var body: some View {
        let stacked = type >= .xxLarge
        VStack(spacing: 4) {
            GeometryReader { proxy in
                orbit(width: proxy.size.width)
            }.frame(height: stacked ? 94 : 64).padding(.top, 6)
            if stacked { summary }
            HStack(alignment: .top, spacing: 2) {
                endpoint(true)
                if !stacked { summary.offset(y: -16) }
                endpoint(false)
            }
        }
    }

    private func orbit(width: CGFloat) -> some View {
        let items = segments()
        let targets = items.map { item -> ClosedRange<CGFloat> in
            let center = point(item.middle, width).x
            let radius = max(labelWidth / 2, center - point(item.start, width).x, point(item.end, width).x - center)
            return (center - radius)...(center + radius)
        }
        let fit = type < .xxLarge && items.count == day.naps.count &&
            zip(targets, targets.dropFirst()).allSatisfy { $1.lowerBound - $0.upperBound > 4 } &&
            items.allSatisfy { $0.start > 0.12 && $0.end < 0.88 }
        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                let track = scheme == .dark ? Color(red: 0.345, green: 0.29, blue: 0.388) :
                    Color(red: 0.894, green: 0.843, blue: 0.925)
                context.stroke(curve(0.045, 0.955, width), with: .color(track),
                               style: StrokeStyle(lineWidth: 2.5, lineCap: .round,
                                                  dash: day.wake == nil || day.bedtime == nil ? [3, 5] : []))
                for item in items {
                    let path = curve(item.start, item.end, width)
                    context.stroke(path, with: .color(HomeColor.ribbon.opacity(0.17)),
                                   style: StrokeStyle(lineWidth: 15, lineCap: .round))
                    context.stroke(path, with: .linearGradient(Gradient(colors: gradient),
                        startPoint: point(item.start, width), endPoint: point(item.end, width)),
                        style: StrokeStyle(lineWidth: 8.5, lineCap: .round))
                }
            }.frame(width: width, height: 100).allowsHitTesting(false)
            if fit {
                ForEach(items) { item in
                    let p = point(item.middle, width)
                    let left = point(item.start, width).x
                    let right = point(item.end, width).x
                    Button { action(.edit(item.record)) } label: {
                        Text(TimeFormat.minutes(item.minutes)).homeFont(12.5, weight: .semibold, relativeTo: .caption)
                            .foregroundStyle(HomeColor.accent).padding(.bottom, 26)
                            .frame(width: max(labelWidth, 2 * max(p.x - left, right - p.x)), height: 48).contentShape(Rectangle())
                    }
                    .position(x: p.x, y: p.y - 8)
                    .accessibilityLabel("Edit nap, \(TimeFormat.minutes(item.minutes))")
                    .accessibilityIdentifier("history.arc." + item.id.uuidString)
                }
            } else if !day.naps.isEmpty, let minutes = day.daytime {
                Button { action(day.naps.count == 1 ? .edit(day.naps[0]) : .details) } label: {
                    Text("\(day.naps.count) \(day.naps.count == 1 ? "nap" : "naps") · \(TimeFormat.minutes(minutes))")
                        .homeFont(12.5, weight: .semibold).foregroundStyle(HomeColor.accent)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }.offset(y: -20).accessibilityHint("Individual times are in Sleep Records")
            }
        }
    }

    private var summary: some View {
        Button { action(.details) } label: {
            VStack(spacing: 3) {
                if let minutes = day.total {
                    HistoryAmount(minutes: minutes)
                } else {
                    Text(day.sleeps.isEmpty ? "No sleep logged" : "Unavailable").homeFont(18, weight: .semibold)
                }
                Text(caption).homeFont(13, weight: .medium).foregroundStyle(HomeColor.muted)
            }.frame(maxWidth: .infinity, minHeight: 50)
        }.accessibilityIdentifier("history.overview.total")
            .accessibilityHint("Open day details. Recorded sleep includes nights starting this day. The arc shows naps only.")
    }

    private var caption: String {
        if day.total == nil { return day.id.formatted(.dateTime.month().day()) }
        if day.active != nil || accounting.calendar.isDate(day.id, inSameDayAs: accounting.now) { return "Sleep so far" }
        if day.night == nil && day.daytime != nil { return "Daytime sleep only" }
        if day.status == .napEnd { return "Partial record" }
        return "Recorded sleep"
    }

    private func endpoint(_ sun: Bool) -> some View {
        let time = sun ? day.wake : day.bedtime?.date
        let verified = sun ? day.verifiedWake : day.verifiedBedtime
        return Button {
            if sun { action(.wake) }
            else if let bed = day.bedtime { action(.edit(bed)) }
            else { action(.night) }
        } label: {
            VStack(spacing: 2) {
                HistoryArt(sun ? "TodayPlanWakeTime" : "TodayPlanBedtime", 52)
                    .opacity(time == nil ? 0.49 : 1)
                    .overlay(alignment: .bottomTrailing) {
                        if verified {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 13))
                                .foregroundStyle(HomeColor.live).background(HomeColor.card, in: Circle()).padding(3)
                        } else if time == nil {
                            Circle().strokeBorder(HomeColor.muted.opacity(0.46), style: StrokeStyle(lineWidth: 1, dash: [3,4])).padding(2)
                        }
                    }
                if let time {
                    Text(HomeDateFormat(calendar: accounting.calendar, locale: locale).time(time)).homeFont(16, weight: .semibold).lineLimit(1).minimumScaleFactor(0.7)
                    Text(sun ? "Wake" : "Bedtime").homeFont(12).foregroundStyle(HomeColor.muted)
                } else {
                    Text(sun ? "Add wake" : "Add bedtime").homeFont(12.5, weight: .semibold).foregroundStyle(HomeColor.accent)
                }
            }.frame(maxWidth: type >= .xxLarge ? .infinity : 84)
        }.accessibilityValue(verified ? "Verified" : (time == nil ? "Missing" : "Unverified"))
            .accessibilityIdentifier(sun ? "history.overview.wake" : "history.overview.bedtime")
    }
}
