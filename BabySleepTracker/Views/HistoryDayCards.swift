import SwiftUI

enum HistoryAction {
    case showDay(Date), details, nap, night, wake, edit(SleepRecord), coach
}

struct HistoryArt: View {
    let name: String
    let size: CGFloat
    init(_ name: String, _ size: CGFloat) { self.name = name; self.size = size }

    var body: some View {
        Image(name).renderingMode(.original).resizable().scaledToFit()
            .frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct HistoryCard<Content: View>: View {
    let hero: Bool
    let content: Content
    init(hero: Bool = false, @ViewBuilder content: () -> Content) {
        self.hero = hero
        self.content = content()
    }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24)
        VStack(spacing: 12) { content }
            .frame(maxWidth: .infinity).padding(.horizontal, 16).padding(.vertical, 14)
            .background {
                ZStack {
                    HomeColor.card
                    if hero {
                        RadialGradient(colors: [HomeColor.wash, .clear], center: .topTrailing, startRadius: 0, endRadius: 209)
                        RadialGradient(colors: [HomeColor.ribbon.opacity(0.09), .clear], center: .bottomLeading,
                                       startRadius: 0, endRadius: 290)
                    }
                }.clipShape(shape).shadow(color: HomeColor.shadow.opacity(0.6), radius: 9, y: 4)
            }.overlay(shape.strokeBorder(HomeColor.line, lineWidth: 0.85).allowsHitTesting(false))
    }
}

struct HistoryHeading: View {
    let art: String
    let title: String
    var body: some View {
        HStack(spacing: 6) {
            HistoryArt(art, 36)
            Text(title.uppercased()).tracking(1.1).homeFont(11.5, weight: .semibold, relativeTo: .caption)
                .foregroundStyle(HomeColor.accent).accessibilityAddTraits(.isHeader)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct HistoryAmount: View {
    let minutes: Int
    @ScaledMetric var size: CGFloat = 37
    private func number(_ value: Int, _ unit: String) -> Text {
        Text(value.formatted()).font(.system(size: size, weight: .semibold, design: .rounded)) +
            Text(unit).font(.system(size: size * 0.59, weight: .medium, design: .rounded))
    }
    var body: some View {
        HStack(spacing: 5) {
            if minutes >= 60 { number(minutes / 60, "h") }
            if minutes < 60 || minutes % 60 != 0 { number(minutes % 60, "m") }
        }.lineLimit(1).minimumScaleFactor(0.55).accessibilityElement(children: .ignore)
            .accessibilityLabel(TimeFormat.minutes(minutes))
    }
}

struct HistoryDayCards: View {
    let day: HistoryDay
    let accounting: SleepAccounting
    let coachFocus: AccessibilityFocusState<Bool>.Binding
    let action: (HistoryAction) -> Void
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.locale) private var locale
    @State private var add = false
    @State private var pendingRecord: (day: Date, option: HistoryDay.RecordOption)?
    private var empty: Bool { day.status == .empty }
    private var date: String { day.id.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
    private var shortDate: String { day.id.formatted(.dateTime.month(.abbreviated).day()) }
    private var layout: AnyLayout {
        type >= .xxLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
    }

    var body: some View {
        HistoryCard(hero: true) {
            layout {
                HistoryHeading(art: "HomeSleepOverviewSummary", title: "Sleep overview")
                Button { action(.details) } label: {
                    HStack(spacing: 6) { Text(date); arrow }.homeFont(13, weight: .semibold)
                        .foregroundStyle(HomeColor.muted).frame(minHeight: 44)
                }.accessibilityIdentifier("history.overview.date")
            }
            if day.status == .unavailable {
                Text(day.status.explanation).fixedSize(horizontal: false, vertical: true)
            } else {
                if day.status == .overnight, let night = day.overnight {
                    HistoryArt("TodaySleepNightActive", 54)
                    if let minutes = night.minutes {
                        HistoryAmount(minutes: minutes)
                        Text("Sleep since midnight").homeFont(14).foregroundStyle(HomeColor.muted)
                    }
                    Text(night.record.isOngoing ? "Night sleep in progress" : "Night sleep from yesterday")
                        .homeFont(16, weight: .semibold)
                } else {
                    HistoryOrbit(day: day, accounting: accounting, action: action)
                }
                if empty {
                    Text("Add any sleep you remember for \(shortDate).")
                        .homeFont(13, weight: .semibold).foregroundStyle(HomeColor.warm)
                        .frame(maxWidth: .infinity).padding(12)
                        .background(HomeColor.breakTile, in: RoundedRectangle(cornerRadius: 14))
                } else if day.status != .overnight {
                    metrics
                    if day.status.review || day.status == .unverified { review }
                }
            }
        }
        if day.status != .unavailable {
            if day.id == accounting.calendar.startOfDay(for: accounting.now) {
                DailyCheckInInvitation(day: day.id, calendar: accounting.calendar, hasNaps: !day.naps.isEmpty)
                    .id(day.id)
            }
            HistoryCard {
                HStack {
                    HistoryHeading(art: "TodayPlanHeader", title: empty ? "Add a record" : "Sleep records")
                    if !day.sleeps.isEmpty || day.overnight != nil {
                        Button { add = true } label: {
                            Label("Add", systemImage: "plus").homeFont(13, weight: .semibold)
                                .foregroundStyle(HomeColor.accent).padding(.horizontal, 13).padding(.vertical, 7)
                                .background(HomeColor.inset, in: Capsule())
                                .frame(minWidth: 44, minHeight: 46)
                                .contentShape(Rectangle())
                        }.accessibilityIdentifier("history.records.add")
                            .sheet(isPresented: $add, onDismiss: openPendingRecord) {
                                recordPicker
                            }
                    }
                }
                if let night = day.overnight {
                    let dates = HomeDateFormat(calendar: accounting.calendar, locale: locale)
                    let end = night.record.completedEnd(at: accounting.now).map { dates.time($0) } ?? "Ongoing"
                    row("TodaySleepNightActive", "Night sleep · continued",
                        dates.time(day.id) + " – " + end,
                        night.minutes.map(TimeFormat.minutes) ?? "Review",
                        "overnight") { action(.showDay(night.record.date)) }
                    Text("Started \(dates.day(night.record.date)) at \(dates.time(night.record.date)). Counted on that day.")
                        .homeFont(12.5).foregroundStyle(HomeColor.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if day.sleeps.isEmpty && day.overnight == nil {
                    recordOptions
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(day.sleeps.enumerated()), id: \.element.id) { index, sleep in
                            if index > 0 { Divider().padding(.leading, 44) }
                            sleepRow(sleep)
                            ForEach(day.breaks.filter { $0.parentNapID == sleep.id }) { record in
                                breakRow(record)
                            }
                        }
                    }
                }
            }
            if !empty && !day.status.review {
                HomeCoachInvitation(title: String(localized: "Coach for this day"),
                                    subtitle: String(localized: "See how naps and bedtime fit together.")) { action(.coach) }
                    .accessibilityFocused(coachFocus).accessibilityIdentifier("history.records.coach")
            }
        }
    }

    private var recordPicker: some View {
        VStack(spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Add a record").homeFont(22, weight: .bold, relativeTo: .title2)
                        .accessibilityAddTraits(.isHeader)
                    Text(date).homeFont(14).foregroundStyle(HomeColor.muted)
                }
                Spacer()
                Button { add = false } label: {
                    Image(systemName: "xmark").font(.subheadline.bold())
                        .foregroundStyle(HomeColor.accent)
                        .frame(width: 34, height: 34).background(HomeColor.inset, in: Circle())
                        .frame(width: 46, height: 46).contentShape(Rectangle())
                }
                .accessibilityLabel("Close")
                .accessibilityIdentifier("history.records.close")
            }
            .padding(.horizontal, 20)
            ScrollView {
                HistoryCard(hero: true) { recordOptions }
                    .padding(.horizontal, 14).padding(.vertical, 6)
            }
        }
        .padding(.top, 24)
        .foregroundStyle(HomeColor.ink)
        .buttonStyle(.plain)
        .background(HomeColor.stage.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .presentationDetents(type >= .xxLarge ? [.large] : [.height(CGFloat(150 + 62 * day.recordOptions.count)), .large])
    }

    private var recordOptions: some View {
        VStack(spacing: 0) {
            ForEach(day.recordOptions, id: \.self) { option in
                if option != day.recordOptions.first { Divider().padding(.leading, 45) }
                switch option {
                case .wake:
                    recordRow(option, "TodayPlanWakeTime", "Morning wake", "When did the day start?")
                case .nap:
                    recordRow(option, "TodaySleepNapActive", "Nap", "Add a daytime sleep")
                case .night:
                    recordRow(option, "TodaySleepNightActive", "Night sleep", "Add bedtime and wake time")
                }
            }
        }
    }

    private func recordRow(_ option: HistoryDay.RecordOption, _ art: String,
                           _ title: String, _ subtitle: String) -> some View {
        row(art, title, subtitle, "", option.rawValue) {
            if add {
                pendingRecord = (day.id, option)
                add = false
            } else {
                openRecord(option)
            }
        }
    }

    // Present the existing editor only after SwiftUI has released the picker sheet.
    private func openPendingRecord() {
        defer { pendingRecord = nil }
        guard let pendingRecord, pendingRecord.day == day.id,
              day.recordOptions.contains(pendingRecord.option) else { return }
        openRecord(pendingRecord.option)
    }

    private func openRecord(_ option: HistoryDay.RecordOption) {
        switch option {
        case .wake: action(.wake)
        case .nap: action(.nap)
        case .night: action(.night)
        }
    }

    private var arrow: some View {
        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(HomeColor.accent)
    }

    private var metrics: some View {
        let count = day.naps.count
        let pauses = day.breaks.count
        return layout {
            tile(count == 0 && day.daytime == nil ? "Naps" : (count == 1 ? "1 nap" : "\(count) naps"),
                 day.daytime.map(TimeFormat.minutes) ?? "Unknown")
            tile("Night sleep", day.night.map(TimeFormat.minutes) ?? (day.status == .nightEnd ? "End missing" : "Unknown"))
            tile(pauses == 0 ? "Awake breaks" : (pauses == 1 ? "1 awake break" : "\(pauses) awake breaks"),
                 day.awake.map(TimeFormat.minutes) ?? (pauses == 0 ? "None logged" : "Review"), warm: true)
        }
    }

    private func tile(_ label: String, _ amount: String, warm: Bool = false) -> some View {
        VStack(spacing: 5) {
            Text(label).homeFont(12, weight: .semibold).foregroundStyle(warm ? HomeColor.warm : HomeColor.muted)
            Text(amount).homeFont(amount.first?.isNumber == true ? 16 : 12, weight: .semibold)
                .foregroundStyle(warm ? HomeColor.warm : HomeColor.ink)
        }.multilineTextAlignment(.center).padding(4).frame(maxWidth: .infinity, minHeight: 62)
            .background(warm ? HomeColor.breakTile : HomeColor.inset, in: RoundedRectangle(cornerRadius: 14))
            .accessibilityElement(children: .combine)
    }

    private var endPrompt: String {
        guard let next = accounting.calendar.date(byAdding: .day, value: 1, to: day.id),
              next <= accounting.now else { return "Confirm the observed end time." }
        return "Confirm the wake time for " + HomeDateFormat(calendar: accounting.calendar, locale: locale).day(next) + "."
    }

    private var review: some View {
        let missing = day.status == .nightEnd
        return Button {
            switch day.status {
            case .nightEnd, .napEnd:
                if let sleep = day.sleeps.first(where: { $0.needsEndReview(at: accounting.now) }) { action(.edit(sleep)) }
                else { action(.details) }
            case .wake: action(.wake)
            case .night: action(.night)
            case .awake:
                if let record = day.breaks.first(where: { $0.needsEndReview(at: accounting.now) }) { action(.edit(record)) }
                else { action(.details) }
            default: action(.details)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "clock.badge.questionmark").font(.title2).foregroundStyle(HomeColor.warm)
                VStack(alignment: .leading, spacing: 3) {
                    Text(missing ? "When did night sleep end?" : day.status.explanation).homeFont(14, weight: .semibold)
                    Text(missing ? endPrompt : "Review this day").homeFont(12.5)
                        .foregroundStyle(HomeColor.muted)
                }
                Spacer()
                arrow
            }.padding(12).background(HomeColor.breakTile, in: RoundedRectangle(cornerRadius: 17))
        }.accessibilityIdentifier("history.overview.review")
    }

    private func interval(_ record: SleepRecord) -> String {
        let dates = HomeDateFormat(calendar: accounting.calendar, locale: locale)
        let start = dates.time(record.date)
        guard let end = record.completedEnd(at: accounting.now) else {
            return start + (day.active?.id == record.id ? " – Ongoing" : " – End missing")
        }
        return start + " – " + dates.end(end, after: record.date)
    }

    private func sleepRow(_ sleep: SleepRecord) -> some View {
        let nap = sleep.kind == .dayNap
        let index = (day.naps.firstIndex { $0.id == sleep.id } ?? 0) + 1
        let minutes = day.active?.id == sleep.id ? day.activeNapMinutes : accounting.completedMinutes(sleepIDs: [sleep.id])
        let amount = minutes.map(TimeFormat.minutes)
        return row(nap ? "TodaySleepNapActive" : "TodaySleepNightActive", nap ? "Nap \(index)" : "Night sleep",
                   interval(sleep), amount ?? (day.active?.id == sleep.id ? "Ongoing" : "Review"),
                   sleep.id.uuidString) { action(.edit(sleep)) }
    }

    private func row(_ art: String, _ title: String, _ subtitle: String, _ amount: String,
                     _ id: String, onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            HStack(spacing: 9) {
                HistoryArt(art, 36)
                layout {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).homeFont(15, weight: .semibold)
                        Text(subtitle).homeFont(12.5).foregroundStyle(HomeColor.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if !amount.isEmpty {
                        Text(amount).homeFont(14, weight: .semibold)
                            .foregroundStyle(amount == "Review" ? HomeColor.warm : HomeColor.ink)
                    }
                }
                arrow
            }.multilineTextAlignment(.leading).frame(minHeight: 58).contentShape(Rectangle())
        }.accessibilityIdentifier("history.records." + id)
    }

    private func breakRow(_ record: SleepRecord) -> some View {
        Button { action(.edit(record)) } label: {
            HStack {
                Image(systemName: "arrow.turn.down.right")
                layout {
                    Text("Awake").homeFont(12.5, weight: .semibold)
                    Text(interval(record)).homeFont(12).frame(maxWidth: .infinity, alignment: .leading)
                    if let end = record.completedEnd(at: accounting.now) {
                        Text(TimeFormat.minutes(Int(end.timeIntervalSince(record.date) / 60))).homeFont(14, weight: .semibold)
                    }
                }
                arrow
            }.padding(.horizontal, 10).frame(minHeight: 44).foregroundStyle(HomeColor.warm)
                .background(HomeColor.breakTile, in: RoundedRectangle(cornerRadius: 12))
        }.padding(.leading, type.isAccessibilitySize ? 0 : 44).padding(.bottom, 4)
            .accessibilityIdentifier("history.break." + record.id.uuidString)
    }
}
