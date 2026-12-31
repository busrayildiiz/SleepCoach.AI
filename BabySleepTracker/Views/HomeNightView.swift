import SwiftUI

/// The live night stays on its starting day, including wakings after midnight.
struct HomeNightView: View {
    let night: HomeNightSession
    let format: HomeDateFormat
    let onAction: (HomeNightAction) -> Void

    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorScheme) private var scheme
    @State private var showingDetails = false
    @State private var pending: (night: UUID, action: HomeNightAction)?

    private var awake: Bool { night.wakeStart != nil }
    private var stacked: Bool { type >= .xxLarge }
    private var amber: Color { Color(hex: scheme == .dark ? 0xF2C079 : 0xE4A346) }
    private var layout: AnyLayout {
        stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5)) : AnyLayout(HStackLayout(spacing: 8))
    }

    private func clock(_ date: Date) -> String {
        date.formatted(format.base.hour().minute(.twoDigits))
    }

    private func minutes(_ start: Date, _ end: Date) -> Int {
        max(0, Int(end.timeIntervalSince(start) / 60))
    }

    private func interval(_ start: Date, _ end: Date) -> String {
        clock(start) + " – " + clock(end)
    }

    private var heading: String {
        if awake { return night.babyName.isEmpty ? "Awake now" : "\(night.babyName) is awake" }
        return night.lastSaved == nil ? "Sleeping now" : "Back asleep"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            layout {
                Text(heading)
                    .homeFont(19, weight: .bold, relativeTo: .title3)
                    .foregroundStyle(HomeColor.heading)
                    .accessibilityLabel(awake || night.lastSaved != nil ? heading : "Sleeping now · Night sleep")
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("home.plan.status")
                    .frame(maxWidth: .infinity, alignment: .leading)
                badge
            }
            .padding(.top, 5)
            layout {
                timing.frame(maxWidth: .infinity, alignment: .leading)
                Button { showingDetails = true } label: {
                    HStack(spacing: 5) {
                        Text("View details").homeFont(13, weight: .semibold)
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }
                    .foregroundStyle(HomeColor.accent)
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .fixedSize(horizontal: !stacked, vertical: true)
                .accessibilityIdentifier("home.plan.details")
            }
            arc
            controls.padding(.top, 8)
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showingDetails, onDismiss: performPending) { details }
        .onChange(of: night.record.id) { _ in
            pending = nil
            showingDetails = false
        }
    }

    @ViewBuilder private var badge: some View {
        if !awake && night.lastSaved != nil {
            Button { onAction(.undoBreak) } label: {
                Label("Undo", systemImage: "arrow.counterclockwise")
                    .homeFont(12, weight: .semibold).foregroundStyle(HomeColor.accent)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(HomeColor.card.opacity(0.8), in: Capsule())
                    .overlay(Capsule().strokeBorder(HomeColor.line))
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Undo last night waking")
            .accessibilityIdentifier("home.plan.undoBreak")
        } else {
            HStack(spacing: 5) {
                Circle().fill(awake ? amber : HomeColor.live).frame(width: 7, height: 7)
                Text("Live").homeFont(12, weight: .semibold, relativeTo: .caption)
            }
            .foregroundStyle(awake ? HomeColor.warm : HomeColor.live)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(awake ? HomeColor.breakTile : HomeColor.liveBackground, in: Capsule())
        }
    }

    @ViewBuilder private var timing: some View {
        if let start = night.wakeStart {
            Button { onAction(.editWake) } label: {
                HStack(spacing: 6) {
                    Text("Since \(clock(start))").homeFont(13).foregroundStyle(HomeColor.value)
                    Image(systemName: "pencil").foregroundStyle(HomeColor.accent)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Edit wake time, \(clock(start))")
            .accessibilityIdentifier("home.plan.editWakeStart")
        } else if let saved = night.lastSaved, let end = saved.completedEnd(at: night.now) {
            Text("\(TimeFormat.minutes(minutes(saved.date, end))) awake · \(interval(saved.date, end))")
                .homeFont(12.5).foregroundStyle(HomeColor.value)
        } else {
            Text("Since \(clock(night.record.date))").homeFont(13).foregroundStyle(HomeColor.value)
        }
    }

    private var controls: some View {
        layout {
            if let start = night.wakeStart {
                action("Undo wake", icon: "arrow.counterclockwise", id: "undoWake", command: .discard)
                let ready = minutes(start, night.now) > 0
                action("Back asleep", icon: "moon.stars", id: "backAsleep", primary: true, command: .backAsleep)
                    .disabled(!ready).opacity(ready ? 1 : 0.55)
                    .accessibilityHint(ready ? "Save this waking." : "Available after one minute.")
            } else {
                action("End Sleep", icon: "stop", id: "endSleep", command: .endSleep)
                action("Woke up", icon: "eye", id: "wokeUp", primary: true, command: .begin)
            }
        }
    }

    private func action(_ title: String, icon: String, id: String, primary: Bool = false,
                        command: HomeNightAction) -> some View {
        Button { onAction(command) } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(title).fontWeight(.semibold)
            }
        }
        .buttonStyle(HomeActionStyle(primary: primary, minHeight: 46))
        .accessibilityLabel(title)
        .accessibilityIdentifier("home.plan." + id)
    }

    private var arc: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let geometry = SleepOrbitGeometry(width: proxy.size.width, labelWidth: 52, stacked: stacked)
                track(geometry)
            }
            .frame(height: stacked ? 98 : 62)
            if stacked { timer.padding(.bottom, 12) }
            HStack(alignment: .top, spacing: 1) {
                endpoint(morning: false)
                if !stacked { timer.offset(y: -24) }
                Button { onAction(.endSleep) } label: { endpoint(morning: true) }
                    .accessibilityLabel("Confirm morning wake")
                    .accessibilityIdentifier("home.plan.morning")
            }
        }
    }

    private func endpoint(morning: Bool) -> some View {
        VStack(spacing: 1) {
            Image(morning ? "HomeWakeMissing" : "HomeBedtime")
                .resizable().scaledToFit().frame(width: 55, height: 55)
                .opacity(morning ? (scheme == .dark ? 0.60 : 0.70) : 1)
                .accessibilityHidden(true)
            Text(morning ? "Morning" : clock(night.record.date))
                .homeFont(13, weight: .semibold).foregroundStyle(HomeColor.accent)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: stacked ? .infinity : 84)
        .contentShape(Rectangle())
    }

    private var timer: some View {
        let amount = night.wakeStart.map { minutes($0, night.now) } ?? night.netMinutes
        return VStack(spacing: 4) {
            Group {
                if let amount, !awake || amount > 0 {
                    HistoryAmount(minutes: amount).accessibilityAddTraits(.isStaticText)
                } else {
                    Text(awake ? "Just woke up" : "Unavailable").homeFont(18, weight: .semibold)
                }
            }
            .foregroundStyle(HomeColor.heading)
            .accessibilityIdentifier("home.plan.focus.value")
            Text(awake ? "Time awake" : "Sleep so far")
                .homeFont(13.5, weight: .medium).foregroundStyle(awake ? HomeColor.warm : HomeColor.muted)
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.plan.focus")
    }

    private struct Waking: Identifiable {
        let id: UUID
        let start: Date
        let end: Date
        var live = false
    }

    private var wakings: [Waking] {
        var rows = night.breaks.compactMap { record -> Waking? in
            guard let end = record.completedEnd(at: night.now) else { return nil }
            return Waking(id: record.id, start: record.date, end: end)
        }
        if let start = night.wakeStart {
            rows.append(Waking(id: night.record.id, start: start, end: night.now, live: true))
        }
        return rows
    }

    private func track(_ geometry: SleepOrbitGeometry) -> some View {
        // Leave a dashed tail when the night outlasts the routine time. The
        // horizon controls only the drawing, never the duration or wake time.
        let tail = night.now.addingTimeInterval(40 * 60)
        let end = max(night.morning ?? tail, tail)
        let span = max(1, end.timeIntervalSince(night.record.date))
        func position(_ date: Date) -> Double {
            min(0.952, max(0.048, date.timeIntervalSince(night.record.date) / span))
        }
        let progress = position(night.now)
        let intervals = wakings
        let bands = intervals.map { interval in
            let start = position(interval.start)
            let stop = position(interval.end)
            let midpoint = (start + stop) / 2
            return max(0.048, min(start, midpoint - 0.009))...min(0.952, max(stop, midpoint + 0.009))
        }
        let dark = scheme == .dark
        let gradient = Gradient(colors: [Color(hex: dark ? 0x8E6AB7 : 0xAC83E0), Color(hex: dark ? 0xD1B4F1 : 0xC0A0E9)])
        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                let line = Color(hex: dark ? 0x655674 : 0xE2D5ED)
                context.stroke(geometry.curve(0.046, 0.954), with: .color(line),
                               style: StrokeStyle(lineWidth: 2.8, lineCap: .round, dash: [3, 5]))
                context.stroke(geometry.curve(0.047, progress),
                               with: .linearGradient(gradient, startPoint: geometry.point(0), endPoint: geometry.point(1)),
                               style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
                for band in bands {
                    let path = geometry.curve(band.lowerBound, band.upperBound)
                    context.stroke(path, with: .color(amber.opacity(0.23)), style: StrokeStyle(lineWidth: 15, lineCap: .round))
                    context.stroke(path, with: .color(amber), style: StrokeStyle(lineWidth: 8.7, lineCap: .round))
                }
                if !awake && (intervals.last.map { night.now.timeIntervalSince($0.end) > 1800 } ?? true) {
                    let dot = geometry.point(progress)
                    let path = Path(ellipseIn: CGRect(x: dot.x - 5, y: dot.y - 5, width: 10, height: 10))
                    context.stroke(path, with: .color(HomeColor.accent.opacity(0.14)), lineWidth: 6)
                    context.fill(path, with: .color(HomeColor.accent))
                    context.stroke(path, with: .color(HomeColor.card), lineWidth: 1.8)
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
            if !stacked {
                ForEach(intervals.indices, id: \.self) { index in
                    let band = bands[index]
                    let point = geometry.point((band.lowerBound + band.upperBound) / 2)
                    let item = intervals[index]
                    let nextX = bands.indices.contains(index + 1) ? geometry.labelPosition(for: bands[index + 1]).x : .infinity
                    if point.x > 56 && point.x < geometry.width - 56 && nextX - point.x > 52 {
                        Button {
                            if item.live { onAction(.editWake) } else { showingDetails = true }
                        } label: {
                            Text(item.live ? clock(item.start) : TimeFormat.minutes(minutes(item.start, item.end)))
                                .homeFont(12.5, weight: .semibold, relativeTo: .caption)
                                .foregroundStyle(HomeColor.warm).lineLimit(1).minimumScaleFactor(0.8)
                                .padding(.bottom, 17).frame(width: item.live ? 80 : 52, height: 44)
                                .contentShape(Rectangle())
                        }
                        .position(x: point.x, y: point.y - 12)
                        .accessibilityLabel("Night waking at \(clock(item.start))")
                        .accessibilityHint(item.live ? "Edit the wake time." : "View night details.")
                    }
                }
            }
        }
        .frame(width: geometry.width, height: 100)
    }

    private func queue(_ command: HomeNightAction) {
        pending = (night.record.id, command)
        showingDetails = false
    }

    private func performPending() {
        defer { pending = nil }
        guard let pending, pending.night == night.record.id else { return }
        onAction(pending.action)
    }

    private var details: some View {
        VStack(spacing: 12) {
            Text("Night details").homeFont(17, weight: .bold, relativeTo: .headline)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    summary
                    HStack {
                        Text("Night wakings").homeFont(16, weight: .bold)
                        Spacer()
                        Text(wakings.count.formatted()).homeFont(13, weight: .bold)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .foregroundStyle(HomeColor.warm).background(HomeColor.breakTile, in: Capsule())
                    }
                    .accessibilityElement(children: .combine)
                    if wakings.isEmpty && night.breaks.isEmpty {
                        Text("No night wakings recorded.").homeFont(14).foregroundStyle(HomeColor.muted)
                    }
                    ForEach(wakings) { item in
                        Button { queue(item.live ? .editWake : .details) } label: {
                            row(title: item.live ? "\(clock(item.start)) – Now" : interval(item.start, item.end),
                                note: item.live ? "Awake now" : days(item.start, item.end),
                                amount: TimeFormat.minutes(minutes(item.start, item.end)), wake: true)
                        }
                        .accessibilityHint(item.live ? "Edit the wake time." : "Open day details to edit this waking.")
                    }
                    if night.breaks.contains(where: { $0.completedEnd(at: night.now) == nil }) {
                        Text("Review incomplete wakings in day details.").homeFont(14).foregroundStyle(HomeColor.warm)
                    }
                    Button { queue(.addEarlier) } label: {
                        Label("Add earlier wake", systemImage: "plus")
                    }
                    .buttonStyle(HomeActionStyle(minHeight: 46))
                    .accessibilityIdentifier("home.plan.addBreak")
                    if !night.naps.isEmpty {
                        Text("Daytime naps").homeFont(16, weight: .bold)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(night.naps) { event in
                            Button { queue(.details) } label: {
                                row(title: event.number.map { "Nap \($0)" } ?? "Nap", note: napTime(event),
                                    amount: event.minutes.map(TimeFormat.minutes) ?? "Review", wake: false)
                            }
                            .accessibilityIdentifier("home.plan.event." + event.id)
                        }
                    }
                    Button { queue(.details) } label: {
                        Text("View day details")
                            .homeFont(14, weight: .semibold).foregroundStyle(HomeColor.accent)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("home.plan.night.dayDetails")
                }
                .padding(.bottom, 8)
            }
            .accessibilityIdentifier("home.plan.night.scroll")
            Button("Done") { showingDetails = false }
                .buttonStyle(HomeActionStyle(primary: true, minHeight: 48))
                .accessibilityIdentifier("home.plan.night.done")
        }
        .buttonStyle(.plain)
        .foregroundStyle(HomeColor.ink)
        .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 12)
        .background(HomeColor.card.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .presentationDetents(stacked || !night.naps.isEmpty || wakings.count > 1 ? [.large] : [.height(520), .large])
    }

    private func days(_ start: Date, _ end: Date) -> String {
        if format.calendar.isDate(start, inSameDayAs: end) { return format.day(start) }
        return format.day(start) + " – " + format.day(end)
    }

    private func napTime(_ nap: HomePlanPresentation.Event) -> String {
        guard let start = nap.start else { return "Start missing" }
        if let end = nap.end { return interval(start, end) }
        return clock(start) + " · End missing"
    }

    private func row(title: String, note: String, amount: String, wake: Bool) -> some View {
        HStack(spacing: 10) {
            if !type.isAccessibilitySize {
                Image(systemName: wake ? "eye" : "moon.stars")
                    .foregroundStyle(wake ? HomeColor.warm : HomeColor.accent)
                    .frame(width: 36, height: 36)
                    .background(wake ? HomeColor.breakTile : HomeColor.inset, in: RoundedRectangle(cornerRadius: 13))
            }
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).homeFont(14, weight: .semibold)
                    Text(note).homeFont(12.5).foregroundStyle(HomeColor.muted)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text(amount).homeFont(14, weight: .bold)
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(HomeColor.muted)
        }.multilineTextAlignment(.leading).frame(minHeight: 44).contentShape(Rectangle())
    }

    private var summary: some View {
        let elapsed = minutes(night.record.date, night.now)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image("HomeBedtime").resizable().scaledToFit().frame(width: 43, height: 43).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(format.night(night.record.date)).homeFont(16, weight: .bold)
                    Text("\(clock(night.record.date)) – Now").homeFont(13).foregroundStyle(HomeColor.muted)
                }
            }
            Canvas { context, size in
                let rect = CGRect(origin: .zero, size: size)
                context.fill(Path(rect), with: .color(HomeColor.ribbon))
                let span = max(1, night.now.timeIntervalSince(night.record.date))
                for item in wakings {
                    let offset = item.start.timeIntervalSince(night.record.date) / span
                    let width = min(size.width, max(3, size.width * CGFloat(item.end.timeIntervalSince(item.start) / span)))
                    let x = min(size.width - width, max(0, size.width * CGFloat(offset)))
                    let mark = CGRect(x: x, y: 0, width: width, height: size.height)
                    context.fill(Path(mark), with: .color(amber))
                }
            }.frame(height: 9).clipShape(Capsule()).accessibilityHidden(true)
            layout {
                metric(awake ? "Sleep before this wake" : "Sleep so far", night.netMinutes)
                metric("Awake", night.netMinutes.map { max(0, elapsed - $0) }, warm: true)
                metric("Elapsed", elapsed)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 20))
    }

    private func metric(_ title: String, _ amount: Int?, warm: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(amount.map(TimeFormat.minutes) ?? "–")
                .homeFont(18, weight: .bold).foregroundStyle(warm ? HomeColor.warm : HomeColor.heading)
                .lineLimit(1).minimumScaleFactor(0.65)
            Text(title).homeFont(12, relativeTo: .caption)
                .foregroundStyle(warm ? HomeColor.warm : HomeColor.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title + ", " + (amount.map(TimeFormat.minutes) ?? "Unavailable"))
    }
}
