import SwiftUI

struct HistoryOrbit: View {
    let day: HistoryDay
    let accounting: SleepAccounting
    let action: (HistoryAction) -> Void
    @Environment(\.locale) private var locale

    private struct Segment: Identifiable {
        let record: SleepRecord
        let minutes: Int
        let range: ClosedRange<Double>
        var id: UUID { record.id }
    }

    private func segments() -> [Segment] {
        guard let wake = day.wake, let bed = day.bedtime?.date, bed > wake,
              day.status != .conflict, day.status != .awake else { return [] }
        let span = bed.timeIntervalSince(wake)
        var result: [Segment] = []
        for nap in day.naps {
            guard let end = nap.completedEnd(at: accounting.now), nap.date >= wake, end >= nap.date, end <= bed,
                  let minutes = accounting.completedMinutes(sleepIDs: [nap.id]) else { continue }
            let startFraction = nap.date.timeIntervalSince(wake) / span
            let endFraction = end.timeIntervalSince(wake) / span
            result.append(.init(record: nap, minutes: minutes, range: startFraction...endFraction))
        }
        return result
    }

    var body: some View {
        let items = segments()
        let ranges = items.map(\.range)
        SleepOrbit(segments: ranges, dashed: day.wake == nil || day.bedtime == nil) { geometry in
            if items.count == day.naps.count && geometry.canPlaceLabels(ranges) {
                ForEach(items) { item in
                    Button { action(.edit(item.record)) } label: {
                        SleepOrbitLabel(text: TimeFormat.minutes(item.minutes), width: geometry.labelWidth(for: item.range))
                    }
                    .position(geometry.labelPosition(for: item.range))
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
        } summary: {
            summary
        } endpoint: { sun in
            endpoint(sun)
        }
    }

    private var summary: some View {
        Button { action(.details) } label: {
            SleepOrbitSummary(caption: caption) {
                if let minutes = day.total {
                    HistoryAmount(minutes: minutes)
                } else {
                    Text(day.sleeps.isEmpty ? "No sleep logged" : "Unavailable").homeFont(18, weight: .semibold)
                }
            }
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
            SleepOrbitEndpoint(sun: sun, time: time.map {
                HomeDateFormat(calendar: accounting.calendar, locale: locale).time($0)
            }, verified: verified)
        }.accessibilityValue(verified ? "Verified" : (time == nil ? "Missing" : "Unverified"))
            .accessibilityIdentifier(sun ? "history.overview.wake" : "history.overview.bedtime")
    }
}

/// Both screens supply their own observations and actions to the same drawing.
struct SleepOrbitGeometry {
    let width: CGFloat
    let labelWidth: CGFloat
    let stacked: Bool

    func point(_ fraction: Double) -> CGPoint {
        CGPoint(x: width / 2 - (width / 2 - 43) * CGFloat(cos(.pi * fraction)),
                y: 92 - 71 * CGFloat(sin(.pi * fraction)))
    }

    func curve(_ lower: Double, _ upper: Double) -> Path {
        Path { path in
            path.move(to: point(lower))
            for step in 1...100 {
                path.addLine(to: point(lower + (upper - lower) * Double(step) / 100))
            }
        }
    }

    func labelPosition(for range: ClosedRange<Double>) -> CGPoint {
        let middle = point((range.lowerBound + range.upperBound) / 2)
        return CGPoint(x: middle.x, y: middle.y - 8)
    }

    func labelWidth(for range: ClosedRange<Double>) -> CGFloat {
        let center = labelPosition(for: range).x
        return max(labelWidth, 2 * (center - point(range.lowerBound).x), 2 * (point(range.upperBound).x - center))
    }

    func canPlaceLabels(_ ranges: [ClosedRange<Double>]) -> Bool {
        guard !stacked else { return false }
        var previousRight = -CGFloat.infinity
        for range in ranges {
            guard range.lowerBound > 0.12, range.upperBound < 0.88 else { return false }
            let center = labelPosition(for: range).x
            let radius = labelWidth(for: range) / 2
            guard center - radius - previousRight > 4 else { return false }
            previousRight = center + radius
        }
        return true
    }
}

struct SleepOrbit<Markers: View, Summary: View, Endpoint: View>: View {
    let segments: [ClosedRange<Double>]
    let dashed: Bool
    @ViewBuilder let markers: (SleepOrbitGeometry) -> Markers
    @ViewBuilder let summary: () -> Summary
    @ViewBuilder let endpoint: (Bool) -> Endpoint

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .caption) private var labelWidth: CGFloat = 58

    private var gradient: [Color] {
        scheme == .dark ? [Color(red: 0.694, green: 0.545, blue: 0.878), Color(red: 0.867, green: 0.757, blue: 0.98)] :
            [Color(red: 0.749, green: 0.612, blue: 0.933), Color(red: 0.569, green: 0.392, blue: 0.788)]
    }

    var body: some View {
        let stacked = type >= .xxLarge
        VStack(spacing: 4) {
            GeometryReader { proxy in
                orbit(SleepOrbitGeometry(width: proxy.size.width, labelWidth: labelWidth, stacked: stacked))
            }.frame(height: stacked ? 94 : 64).padding(.top, 6)
            if stacked { summary() }
            HStack(alignment: .top, spacing: 2) {
                endpoint(true)
                if !stacked { summary().offset(y: -16) }
                endpoint(false)
            }
        }
    }

    private func orbit(_ geometry: SleepOrbitGeometry) -> some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                let track = scheme == .dark ? Color(red: 0.345, green: 0.29, blue: 0.388) :
                    Color(red: 0.894, green: 0.843, blue: 0.925)
                context.stroke(geometry.curve(0.045, 0.955), with: .color(track),
                               style: StrokeStyle(lineWidth: 2.5, lineCap: .round,
                                                  dash: dashed ? [3, 5] : []))
                for range in segments {
                    let path = geometry.curve(range.lowerBound, range.upperBound)
                    context.stroke(path, with: .color(HomeColor.ribbon.opacity(0.17)),
                                   style: StrokeStyle(lineWidth: 15, lineCap: .round))
                    context.stroke(path, with: .linearGradient(Gradient(colors: gradient),
                        startPoint: geometry.point(range.lowerBound), endPoint: geometry.point(range.upperBound)),
                        style: StrokeStyle(lineWidth: 8.5, lineCap: .round))
                }
            }.frame(width: geometry.width, height: 100).allowsHitTesting(false)
            markers(geometry)
        }
    }
}

struct SleepOrbitSummary<Value: View>: View {
    let caption: String
    @ViewBuilder let value: () -> Value

    var body: some View {
        VStack(spacing: 3) {
            value()
            Text(caption).homeFont(13, weight: .medium).foregroundStyle(HomeColor.muted)
        }.frame(maxWidth: .infinity, minHeight: 50)
    }
}

struct SleepOrbitLabel: View {
    let text: String
    let width: CGFloat

    var body: some View {
        Text(text).homeFont(12.5, weight: .semibold, relativeTo: .caption)
            .foregroundStyle(HomeColor.accent).padding(.bottom, 26)
            .frame(width: width, height: 48).contentShape(Rectangle())
    }
}

struct SleepOrbitEndpoint: View {
    let sun: Bool
    let time: String?
    let verified: Bool
    var estimated = false
    var missingTitle: LocalizedStringKey? = nil
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(spacing: 2) {
            HistoryArt(sun ? "TodayPlanWakeTime" : "TodayPlanBedtime", 52)
                .opacity(time == nil ? 0.49 : estimated ? 0.72 : 1)
                .overlay(alignment: .bottomTrailing) {
                    if verified {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 13))
                            .foregroundStyle(HomeColor.live).background(HomeColor.card, in: Circle()).padding(3)
                    } else if time == nil || estimated {
                        Circle().strokeBorder(HomeColor.muted.opacity(0.46), style: StrokeStyle(lineWidth: 1, dash: [3,4])).padding(2)
                    }
                }
            if let time {
                Text(time).homeFont(16, weight: .semibold).lineLimit(1).minimumScaleFactor(0.7)
                Text(sun ? "Wake" : estimated ? "Expected bedtime" : "Bedtime").homeFont(12).foregroundStyle(HomeColor.muted)
            } else {
                Text(missingTitle ?? (sun ? "Add wake" : "Add bedtime")).homeFont(12.5, weight: .semibold).foregroundStyle(HomeColor.accent)
            }
        }.frame(maxWidth: type >= .xxLarge ? .infinity : 84)
    }
}
