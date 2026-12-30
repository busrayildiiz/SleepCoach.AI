import SwiftUI

/// The Day strip uses the actual elapsed time between the wake and the last
/// sleep end. A missing boundary must never turn into an estimated bedtime.
struct HistoryDayTimeline {
    let start: Date
    let end: Date
    private let activeID: UUID?

    init?(day: HistoryDay, now: Date) {
        guard let wake = day.wake, let last = day.sleeps.last, let first = day.sleeps.first,
              day.status != .conflict, day.status != .awake, day.status != .night, day.total != nil,
              wake <= first.date, day.bedtime == nil || day.bedtime?.id == last.id,
              day.sleeps.allSatisfy({ $0.id == day.active?.id || $0.completedEnd(at: now) != nil }),
              let stop = last.id == day.active?.id ? now : last.completedEnd(at: now),
              stop > wake else { return nil }
        start = wake
        end = stop
        activeID = day.active?.id
    }

    func fraction(_ date: Date) -> Double {
        min(1, max(0, date.timeIntervalSince(start) / end.timeIntervalSince(start)))
    }

    struct Mark: Identifiable {
        let record: SleepRecord
        let stop: Date
        let bar: CGRect
        let target: CGRect
        var id: UUID { record.id }
    }

    // Lay out sleeps and breaks separately so breaks remain tappable over their parent.
    // Neighbouring targets share the space between intervals without covering each other.
    func marks(for records: [SleepRecord], width: CGFloat) -> [Mark] {
        func x(_ date: Date) -> CGFloat { width * CGFloat(fraction(date)) }
        let intervals = records.compactMap { record -> (record: SleepRecord, stop: Date)? in
            guard let stop = record.id == activeID ? end : record.completedEnd(at: end) else { return nil }
            return (record, stop)
        }
        return intervals.enumerated().map { index, interval in
            let record = interval.record
            let left = x(record.date)
            let right = x(interval.stop)
            let previous = index > 0 ? (x(intervals[index - 1].stop) + left) / 2 : 0
            let next = index + 1 < intervals.count ? (right + x(intervals[index + 1].record.date)) / 2 : width
            let center = (left + right) / 2
            let lower = max(previous, min(left, center - 22))
            let upper = min(next, max(right, center + 22))
            let target = CGRect(x: lower, y: 0, width: max(0, upper - lower), height: 44)
            let size = min(target.width, max(record.kind == .break ? 5 : 7, right - left))
            let origin = max(lower, min(upper - size, center - size / 2))
            return Mark(record: record, stop: interval.stop,
                        bar: CGRect(x: origin, y: 14, width: size, height: 16), target: target)
        }
    }
}

struct HistoryDayBand: View {
    let day: HistoryDay
    let accounting: SleepAccounting
    let action: (HistoryAction) -> Void
    let showBreak: (UUID) -> Void
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorScheme) private var scheme

    private var dates: HomeDateFormat { .init(calendar: accounting.calendar, locale: locale) }

    var body: some View {
        let span = HistoryDayTimeline(day: day, now: accounting.now)
        HStack(spacing: 6) {
            Button { action(.details) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    if let total = day.total {
                        HistoryAmount(minutes: total)
                    } else {
                        Text(day.sleeps.isEmpty ? "No sleep logged" : "Unavailable").homeFont(18, weight: .semibold)
                    }
                    HStack(spacing: 5) {
                        if day.active != nil {
                            Circle().fill(HomeColor.live).frame(width: 6, height: 6)
                        }
                        Text(caption).homeFont(13, weight: .medium).foregroundStyle(HomeColor.muted)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel((day.total.map(TimeFormat.minutes) ??
                (day.sleeps.isEmpty ? "No sleep logged" : "Unavailable")) + ". " + caption)
            .accessibilityIdentifier("history.overview.total")
            .accessibilityHint("Open day details. Night sleep counts toward the day it starts.")
            if !type.isAccessibilitySize {
                let symbol = day.bedtime != nil ? "TodaySleepNightActive" : "TodaySleepNapActive"
                if span == nil, day.sleeps.count == 1, let nap = day.naps.first {
                    Button { action(.edit(nap)) } label: { artwork(symbol) }
                        .accessibilityLabel((day.active?.id == nap.id ? "Finish nap, " : "Edit nap, ") + dates.historyTime(nap.date))
                        .accessibilityIdentifier("history.arc." + nap.id.uuidString)
                } else {
                    artwork(symbol)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 4)
        if let span, let last = day.sleeps.last {
            VStack(spacing: 0) {
                stamps(span, last: last)
                strip(span)
            }
        } else {
            let layout = type >= .xxLarge ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
            layout {
                endpoint(wake: true)
                endpoint(wake: false)
            }
        }
    }

    private func artwork(_ name: String) -> some View {
        HistoryArt(name, 100).frame(width: 100, height: 80)
            .shadow(color: HomeColor.ribbon.opacity(0.13), radius: 10, y: 5)
    }

    private var caption: String {
        if day.active != nil { return "Live · Sleep so far" }
        if day.total == nil { return dates.day(day.id) }
        if day.status == .napEnd || day.status == .nightEnd { return "Partial record" }
        if accounting.calendar.isDate(day.id, inSameDayAs: accounting.now) { return "Sleep so far" }
        if day.night == nil && day.daytime != nil { return "Daytime sleep only" }
        return "Recorded sleep"
    }

    private func changeBedtime() {
        if let bed = day.bedtime { action(.edit(bed)) }
        else { action(.night) }
    }

    private func endpoint(wake: Bool) -> some View {
        let time = wake ? day.wake : day.bedtime?.date
        let verified = wake ? day.verifiedWake : day.verifiedBedtime
        let symbol = wake ? "HistoryWake" : "HistoryBedtime"
        return Button {
            if wake { action(.wake) } else { changeBedtime() }
        } label: {
            HStack(spacing: 6) {
                HistoryArt(time == nil ? symbol + "Missing" : symbol, 40)
                    .opacity(time == nil ? (scheme == .dark ? 0.60 : 0.70) : 1)
                Text(time.map(dates.historyTime) ?? (wake ? "Add wake" : "Add bedtime"))
                    .homeFont(14, weight: .semibold)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: wake || type >= .xxLarge ? .leading : .trailing)
            .foregroundStyle(HomeColor.accent)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(wake ? "Morning wake" : "Bedtime")
        .accessibilityValue(time.map { dates.historyTime($0) + (verified ? ", verified" : ", unverified") } ?? "Missing")
        .accessibilityIdentifier(wake ? "history.overview.wake" : "history.overview.bedtime")
    }

    private func stamps(_ span: HistoryDayTimeline, last: SleepRecord) -> some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        let live = last.id == day.active?.id
        let next = !accounting.calendar.isDate(span.start, inSameDayAs: span.end)
        return layout {
            stamp(dates.historyTime(span.start), "Wake", align: .leading) { action(.wake) }
                .accessibilityValue(day.verifiedWake ? "Verified" : "Unverified")
                .accessibilityIdentifier("history.overview.wake")
            if let night = day.bedtime {
                stamp(dates.historyTime(night.date), "Bedtime", align: .center, onTap: changeBedtime)
                    .accessibilityValue(day.verifiedBedtime ? "Verified" : "Unverified")
                    .accessibilityIdentifier("history.overview.bedtime")
            } else {
                Button("Add bedtime", action: changeBedtime)
                    .homeFont(13, weight: .semibold).foregroundStyle(HomeColor.accent)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: type >= .xxLarge ? .leading : .center)
                    .accessibilityIdentifier("history.overview.bedtime")
            }
            stamp(live ? "Now" : dates.historyTime(span.end),
                  live ? "In progress" : next ? "Next day" : (last.kind == .nightSleep ? day.nightEndTitle : "Nap end"),
                  align: .trailing) { action(.edit(last)) }
                .accessibilityIdentifier("history.overview.end")
        }
    }

    private func stamp(_ time: String, _ label: String, align: HorizontalAlignment,
                       onTap: @escaping () -> Void) -> some View {
        let edge: HorizontalAlignment = type >= .xxLarge ? .leading : align
        return Button(action: onTap) {
            VStack(alignment: edge, spacing: 1) {
                Text(time).homeFont(13, weight: .semibold)
                Text(label).homeFont(11.5, weight: .medium).foregroundStyle(HomeColor.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: Alignment(horizontal: edge, vertical: .center))
            .contentShape(Rectangle())
        }
    }

    private func strip(_ span: HistoryDayTimeline) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 7).fill(HistoryPalette.control)
                    .frame(height: 16)
                ForEach(span.marks(for: day.sleeps, width: proxy.size.width)) { segment($0) }
                ForEach(span.marks(for: day.breaks, width: proxy.size.width)) { segment($0) }
            }
            .frame(height: 44)
        }
        .frame(height: 44)
    }

    private func segment(_ mark: HistoryDayTimeline.Mark) -> some View {
        let record = mark.record
        let pause = record.kind == .break
        let nap = record.kind == .dayNap
        let shape = RoundedRectangle(cornerRadius: pause ? 2 : 6)
        let label = pause ? "Awake break" : nap ? "Nap" : "Night sleep"
        let color = pause ? HistoryPalette.awake : nap ? HistoryPalette.nap : HistoryPalette.night
        let fill = LinearGradient(colors: [color, record.kind == .nightSleep ? HomeColor.ribbon : color],
                                  startPoint: .leading, endPoint: .trailing)
        return Button {
            if pause { showBreak(record.id) } else { action(.edit(record)) }
        } label: {
            shape.fill(fill)
                .overlay {
                    if pause { shape.stroke(HomeColor.card, lineWidth: 1.5) }
                }
                .frame(width: mark.bar.width, height: mark.bar.height)
                .offset(x: mark.bar.midX - mark.target.midX)
                .frame(width: mark.target.width, height: mark.target.height)
                .contentShape(Rectangle())
        }
        .position(x: mark.target.midX, y: mark.target.midY)
        .accessibilityLabel(label + ", " + dates.historyTime(record.date) + " – " +
            (record.id == day.active?.id ? "Ongoing" : dates.historyEnd(mark.stop, after: record.date)))
        .accessibilityIdentifier("history.arc." + record.id.uuidString)
    }
}

/// Home and the empty History day share the arc geometry.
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
