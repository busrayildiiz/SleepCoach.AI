import Combine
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
    let dayOverview: Bool
    let content: Content

    init(hero: Bool = false, dayOverview: Bool = false, @ViewBuilder content: () -> Content) {
        self.hero = hero
        self.dayOverview = dayOverview
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24)
        VStack(spacing: dayOverview ? 5 : 12) { content }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16).padding(.top, dayOverview ? 9 : 14).padding(.bottom, 14)
            .background {
                ZStack {
                    HomeColor.card
                    if dayOverview {
                        HistoryHorizon()
                            .frame(maxHeight: 210)
                            .frame(maxHeight: .infinity, alignment: .top)
                    } else if hero {
                        RadialGradient(colors: [HomeColor.wash, .clear], center: .topTrailing, startRadius: 0, endRadius: 209)
                        RadialGradient(colors: [HomeColor.ribbon.opacity(0.09), .clear], center: .bottomLeading,
                                       startRadius: 0, endRadius: 290)
                    }
                }.clipShape(shape).shadow(color: HomeColor.shadow.opacity(0.6), radius: 9, y: 4)
            }.overlay(shape.strokeBorder(HomeColor.line, lineWidth: 0.85).allowsHitTesting(false))
    }
}

private struct HistoryHorizon: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .topTrailing) {
            EllipticalGradient(colors: [HomeColor.ribbon.opacity(0.12), .clear], center: .topTrailing,
                               startRadiusFraction: 0, endRadiusFraction: 0.84)
            RadialGradient(colors: [HistoryPalette.awake.opacity(scheme == .dark ? 0.14 : 0.29), .clear],
                           center: UnitPoint(x: 0.76, y: 0.25), startRadius: 0, endRadius: 150)
            Canvas { context, size in
                var bank = Path()
                bank.move(to: CGPoint(x: 0, y: 112))
                bank.addCurve(to: CGPoint(x: 62, y: 77), control1: CGPoint(x: 17, y: 78), control2: CGPoint(x: 42, y: 67))
                bank.addCurve(to: CGPoint(x: 106, y: 53), control1: CGPoint(x: 69, y: 54), control2: CGPoint(x: 91, y: 44))
                bank.addCurve(to: CGPoint(x: 154, y: 14), control1: CGPoint(x: 109, y: 30), control2: CGPoint(x: 131, y: 11))
                bank.addLine(to: CGPoint(x: size.width, y: size.height))
                bank.closeSubpath()
                context.fill(bank, with: .linearGradient(Gradient(colors: [.white.opacity(scheme == .dark ? 0.08 : 0.48), .clear]),
                                                        startPoint: .zero, endPoint: CGPoint(x: 0, y: 108)))
            }
            .frame(width: 154, height: 112)
            .padding(.top, 35)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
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
    @Environment(\.colorScheme) private var scheme
    @State private var detail: Detail?
    @State private var pendingEdit: (day: Date, id: UUID)?
    @State private var add = false
    @State private var pendingRecord: (day: Date, option: HistoryDay.RecordOption)?
    private var empty: Bool { day.status == .empty }
    private var dates: HomeDateFormat { .init(calendar: accounting.calendar, locale: locale) }
    private var date: String { day.id.formatted(dates.base.weekday(.abbreviated).month(.abbreviated).day()) }
    private var layout: AnyLayout {
        type >= .xxLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
    }

    private enum Detail: Identifiable, Hashable {
        case naps, night, breaks, pause(UUID)
        var id: Self { self }
    }

    var body: some View {
        HistoryCard(dayOverview: true) {
            layout {
                HistoryHeading(art: "HistorySummary", title: "Sleep overview")
                Button { action(.details) } label: {
                    HStack(spacing: 6) { Text(date); arrow }.homeFont(13, weight: .semibold)
                        .foregroundStyle(HomeColor.muted).frame(minHeight: 44)
                }.accessibilityIdentifier("history.overview.date")
            }
            if day.status == .unavailable {
                Text(day.status.explanation).fixedSize(horizontal: false, vertical: true)
            } else if day.status == .overnight, let night = day.overnight {
                HistoryArt("TodaySleepNightActive", 54)
                if let minutes = night.minutes {
                    HistoryAmount(minutes: minutes)
                    Text("Sleep since midnight").homeFont(14).foregroundStyle(HomeColor.muted)
                }
                Text(night.record.isOngoing ? "Night sleep in progress" : "Night sleep from yesterday")
                    .homeFont(16, weight: .semibold)
            } else if empty {
                emptyDay
            } else {
                HistoryDayBand(day: day, accounting: accounting, action: action) { detail = .pause($0) }
                metrics
            }
        }
        .sheet(item: $detail, onDismiss: openPendingEdit) { choice in detailSheet(choice) }
        .onChange(of: day.id) { _ in detail = nil }
        .onChange(of: day.status) { status in
            if status == .unavailable { detail = nil }
        }
        if day.needsHistoryReview { review }
        if day.status != .unavailable {
            if day.id == accounting.calendar.startOfDay(for: accounting.now) {
                DailyCheckInInvitation(day: day.id, calendar: accounting.calendar, hasNaps: !day.naps.isEmpty)
                    .id(day.id)
            }
            HistoryCard {
                HStack {
                    HistoryHeading(art: "HistoryPlan", title: empty ? "Add a record" : "Sleep records")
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
                    let end = night.record.completedEnd(at: accounting.now).map { dates.historyTime($0) } ?? "Ongoing"
                    row("TodaySleepNightActive", "Night sleep · continued",
                        dates.historyTime(day.id) + " – " + end,
                        night.minutes.map(TimeFormat.minutes) ?? "Review",
                        "overnight") { action(.showDay(night.record.date)) }
                    Text("Started \(dates.day(night.record.date)) at \(dates.historyTime(night.record.date)). Counted on that day.")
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
                    recordRow(option, "HistoryWake", "Morning wake", "When did the day start?")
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

    @ViewBuilder private var emptyDay: some View {
        SleepOrbit(segments: [], dashed: true) { _ in
            EmptyView()
        } summary: {
            Button { action(.details) } label: {
                Text("No sleep logged").homeFont(17, weight: .semibold)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }.accessibilityIdentifier("history.overview.total")
        } endpoint: { sun in
            Button { action(sun ? .wake : .night) } label: {
                VStack(spacing: 2) {
                    HistoryArt(sun ? "HistoryWakeMissing" : "HistoryBedtimeMissing", 49)
                        .opacity(scheme == .dark ? 0.60 : 0.70)
                        .padding(3)
                        .overlay(Circle().strokeBorder(HomeColor.muted.opacity(0.46),
                                                       style: StrokeStyle(lineWidth: 1, dash: [3, 4])))
                    Text(sun ? "Add wake" : "Add bedtime").homeFont(12.5, weight: .semibold)
                        .foregroundStyle(HomeColor.accent)
                }
                .frame(maxWidth: type >= .xxLarge ? .infinity : 84)
            }
            .accessibilityIdentifier(sun ? "history.overview.wake" : "history.overview.bedtime")
        }
        Text("Add any sleep you remember for \(dates.day(day.id)).")
            .homeFont(13, weight: .medium).foregroundStyle(HomeColor.warm)
            .frame(maxWidth: .infinity).padding(12)
            .background(HomeColor.breakTile, in: RoundedRectangle(cornerRadius: 14))
    }

    private var metrics: some View {
        let count = day.naps.count
        let pauses = day.breaks.count
        let stack = type >= .xxLarge
        let arrangement = stack ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 0))
        return arrangement {
            metric(count == 0 && day.daytime == nil ? "Naps" : (count == 1 ? "1 nap" : "\(count) naps"),
                   day.daytime.map(TimeFormat.minutes) ?? "Unknown", color: HistoryPalette.nap) {
                if day.naps.isEmpty { action(.nap) } else { detail = .naps }
            }.accessibilityIdentifier("history.overview.naps")
            if !stack { Divider().frame(height: 44) }
            metric("Night sleep", day.night.map(TimeFormat.minutes) ?? (day.status == .nightEnd ? "End missing" : "Unknown"),
                   color: HistoryPalette.night) {
                if day.bedtime == nil { action(.night) } else { detail = .night }
            }.accessibilityIdentifier("history.overview.night")
            if !stack { Divider().frame(height: 44) }
            metric(pauses == 0 ? "Awake breaks" : (pauses == 1 ? "1 awake break" : "\(pauses) awake breaks"),
                   day.awake.map(TimeFormat.minutes) ?? (pauses == 0 ? "None logged" : "Review"),
                   color: HistoryPalette.awake, brief: true) { detail = .breaks }
                .accessibilityIdentifier("history.overview.awake")
        }
    }

    private func metric(_ label: String, _ amount: String, color: Color, brief: Bool = false,
                        onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            VStack(spacing: 5) {
                HStack(spacing: 4) {
                    Circle().fill(color).frame(width: brief ? 6 : 8, height: brief ? 6 : 8)
                    Text(label).homeFont(brief ? 11.75 : 12, weight: .medium).foregroundStyle(HomeColor.muted)
                }
                Text(amount).homeFont(amount.first?.isNumber == true ? (brief ? 15.5 : 17) : 12, weight: .semibold)
                    .foregroundStyle(brief ? HomeColor.warm : HomeColor.ink)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity, minHeight: 47)
            .contentShape(Rectangle())
        }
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
                Image(systemName: day.status == .night ? "moon.stars" : "clock.badge.questionmark").font(.title2).foregroundStyle(HomeColor.warm)
                VStack(alignment: .leading, spacing: 3) {
                    Text(missing ? "When did night sleep end?" : day.status.explanation).homeFont(14, weight: .semibold)
                    Text(missing ? endPrompt : day.status == .night ? "Add bedtime to complete this day." : "Review this day").homeFont(12.5)
                        .foregroundStyle(HomeColor.muted)
                }
                Spacer()
                arrow
            }.padding(12).background(HomeColor.breakTile, in: RoundedRectangle(cornerRadius: 17))
        }.accessibilityIdentifier("history.overview.review")
    }

    private func interval(_ record: SleepRecord) -> String {
        let start = dates.historyTime(record.date)
        guard let end = record.completedEnd(at: accounting.now) else {
            return start + (day.active?.id == record.id ? " – Ongoing" : " – End missing")
        }
        return start + " – " + dates.historyEnd(end, after: record.date)
    }

    private func sleepAmount(_ sleep: SleepRecord) -> String {
        guard day.status != .conflict, day.status != .awake else { return "Review" }
        if day.active?.id == sleep.id {
            let live = sleep.kind == .dayNap ? day.activeNapMinutes : day.night
            return live.map(TimeFormat.minutes) ?? "Ongoing"
        }
        return accounting.completedMinutes(sleepIDs: [sleep.id]).map(TimeFormat.minutes) ?? "Review"
    }

    private func sleepRow(_ sleep: SleepRecord) -> some View {
        let nap = sleep.kind == .dayNap
        let index = (day.naps.firstIndex { $0.id == sleep.id } ?? 0) + 1
        return row(nap ? "TodaySleepNapActive" : "TodaySleepNightActive", nap ? "Nap \(index)" : "Night sleep",
                   interval(sleep), sleepAmount(sleep),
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
        Button { detail = .pause(record.id) } label: {
            HStack(spacing: 9) {
                Image(systemName: "eye")
                    .font(.system(size: 13))
                    .foregroundStyle(HomeColor.warm)
                    .frame(width: 26, height: 26)
                    .background(HomeColor.breakTile, in: Circle())
                    .frame(width: 36)
                    .background(alignment: .top) {
                        Rectangle().fill(HomeColor.line).frame(width: 1, height: 19).offset(y: -18)
                    }
                    .accessibilityHidden(true)
                layout {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Awake break").homeFont(12.5, weight: .semibold)
                        Text(interval(record)).homeFont(12)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Text(awakeDuration(record)).homeFont(13, weight: .semibold).foregroundStyle(HomeColor.warm)
                }
                Image(systemName: "chevron.right").font(.caption.weight(.medium))
            }
            .foregroundStyle(HomeColor.muted)
            .multilineTextAlignment(.leading).frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("history.break." + record.id.uuidString)
    }

    private func awakeDuration(_ pause: SleepRecord) -> String {
        guard let end = pause.completedEnd(at: accounting.now) else { return "Review" }
        return TimeFormat.minutes(Int(end.timeIntervalSince(pause.date) / 60))
    }

    private func editAfterDismissal(_ record: SleepRecord) {
        pendingEdit = (day.id, record.id)
        detail = nil
    }

    private func openPendingEdit() {
        defer { pendingEdit = nil }
        guard let edit = pendingEdit, edit.day == day.id,
              let record = (day.sleeps + day.breaks).first(where: { $0.id == edit.id }) else { return }
        action(.edit(record))
    }

    private func detailSheet(_ choice: Detail) -> some View {
        let naps = choice == .naps
        let pauses = day.breaks.filter { choice == .breaks || choice == .pause($0.id) }
        let heading: String
        switch choice {
        case .naps: heading = day.naps.count == 1 ? "Daytime nap" : "Daytime naps"
        case .night: heading = "Night sleep"
        case .breaks, .pause: heading = pauses.count == 1 ? "Awake break" : "Awake breaks"
        }
        let napIcon = naps || pauses.first.map { pause in
            day.naps.contains { $0.id == pause.parentNapID }
        } == true
        return VStack(spacing: 12) {
            VStack(spacing: 2) {
                if !type.isAccessibilitySize {
                    HistoryArt(napIcon ? "TodaySleepNapActive" : "TodaySleepNightActive", 60)
                }
                Text(heading).homeFont(20, weight: .bold, relativeTo: .title2).accessibilityAddTraits(.isHeader)
                Text(date).homeFont(14).foregroundStyle(HomeColor.muted)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 46)
            .frame(maxWidth: .infinity, minHeight: 44)
            .overlay(alignment: .topTrailing) {
                Button { detail = nil } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44).foregroundStyle(HomeColor.accent)
                }.accessibilityLabel("Close")
            }
            ScrollView {
                if naps {
                    ForEach(Array(day.naps.enumerated()), id: \.element.id) { index, sleep in
                        row("TodaySleepNapActive", "Nap \(index + 1)", interval(sleep),
                            sleepAmount(sleep), "detail." + sleep.id.uuidString) { editAfterDismissal(sleep) }
                    }
                    fact("Daytime sleep", day.daytime.map(TimeFormat.minutes) ?? "Unknown")
                } else if choice == .night {
                    if let parent = day.bedtime {
                        nightDetails(parent)
                    } else {
                        Text("Night sleep is no longer available.")
                    }
                } else if pauses.isEmpty {
                    Text("No awake breaks logged for this day.").homeFont(14).foregroundStyle(HomeColor.muted)
                } else {
                    ForEach(pauses) { pause in
                        breakDetails(pause, multiple: pauses.count > 1)
                    }
                }
            }
            Button("Done") { detail = nil }
                .buttonStyle(HomeActionStyle(primary: true, minHeight: 48))
                .accessibilityIdentifier(naps ? "history.naps.done" : choice == .night ? "history.night.done" : "history.break.done")
        }
        .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 12)
        .background(HomeColor.stage.ignoresSafeArea())
        .buttonStyle(.plain)
        .foregroundStyle(HomeColor.ink)
        .presentationDragIndicator(.visible)
        .presentationDetents(type >= .xxLarge || pauses.count > 1 ? [.large] : [.height(450), .large])
    }

    private func nightDetails(_ night: SleepRecord) -> some View {
        let end = night.completedEnd(at: accounting.now)
        let live = day.active?.id == night.id
        let pauses = day.breaks.filter { $0.parentNapID == night.id }
        let nightAccounting = SleepAccounting(records: [night] + pauses, now: accounting.now, calendar: accounting.calendar)
        let awake = nightAccounting.recordedBreaks(on: day.id, active: live ? night : nil)
        let awakeValue = day.awake == nil ? nil : awake.minutes
        return VStack(spacing: 5) {
            VStack(spacing: 0) {
                fact("Bedtime", dates.day(night.date) + " · " + dates.historyTime(night.date))
                Divider()
                fact(day.nightEndTitle, end.map { dates.day($0) + " · " + dates.historyTime($0) } ??
                     (live ? "Ongoing" : "End missing"))
                if let end {
                    fact("Time in bed", TimeFormat.minutes(Int(end.timeIntervalSince(night.date) / 60)))
                }
                fact("Time awake", pauses.isEmpty ? "None logged" :
                     (awakeValue.map(TimeFormat.minutes) ?? "Review"), brief: true)
                Divider()
                fact(live ? "Sleep so far" : "Net night sleep", sleepAmount(night))
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 18))
            Button { editAfterDismissal(night) } label: {
                HStack(spacing: 7) { Text(live ? "Finish night sleep" : "Edit night sleep"); arrow }
                    .homeFont(14, weight: .semibold)
                    .foregroundStyle(HomeColor.accent).frame(minHeight: 44)
            }.accessibilityIdentifier("history.night.edit")
        }
    }

    private func breakDetails(_ pause: SleepRecord, multiple: Bool) -> some View {
        let end = pause.completedEnd(at: accounting.now)
        let parent = day.sleeps.first { $0.id == pause.parentNapID }
        return VStack(spacing: 5) {
            VStack(spacing: 0) {
                fact("Woke up", dates.day(pause.date) + " · " + dates.historyTime(pause.date))
                Divider()
                fact("Fell back asleep", end.map { dates.day($0) + " · " + dates.historyTime($0) } ?? "End missing")
                fact("Time awake", awakeDuration(pause), brief: true)
                    .accessibilityIdentifier(multiple ? "history.break.duration." + pause.id.uuidString : "history.break.duration")
                if let parent {
                    Divider()
                    fact(parent.kind == .nightSleep ? "Net night sleep" : "Net nap", sleepAmount(parent))
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 18))
            if parent != nil {
                Button { editAfterDismissal(pause) } label: {
                    HStack(spacing: 7) { Text("Edit awake break"); arrow }
                        .homeFont(14, weight: .semibold)
                        .foregroundStyle(HomeColor.accent).frame(minHeight: 44)
                }
                .accessibilityLabel("Edit awake break, " + dates.day(pause.date) + " " + dates.historyTime(pause.date))
                .accessibilityIdentifier(multiple ? "history.break.edit." + pause.id.uuidString : "history.break.edit")
            }
        }
    }

    private func fact(_ title: String, _ value: String, brief: Bool = false) -> some View {
        layout {
            HStack(spacing: 6) {
                if brief { Circle().fill(HistoryPalette.awake).frame(width: 6, height: 6) }
                Text(title).homeFont(brief ? 12.75 : 14).foregroundStyle(HomeColor.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(value).homeFont(brief ? 13 : 14, weight: .semibold)
                .foregroundStyle(brief ? HomeColor.warm : HomeColor.heading)
                .layoutPriority(1)
        }
        .frame(minHeight: brief ? 34 : 45)
        .padding(.vertical, type >= .xxLarge ? 6 : 0)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title + ", " + value)
    }
}

struct PlanHistoryCard: View {
    let day: Date
    let calendar: Calendar
    @State private var entries: [PlanHistory.Entry] = []
    @State private var outcomes: [SleepLearning.Outcome] = []
    @State private var attempts: [SleepLearning.AttemptReview] = []
    @Environment(\.locale) private var locale
    @State private var addingAttempt = false
    @State private var removal: AwakeAttempt?
    @State private var attemptError: String?
    @State private var generation = SecureDataStore.shared.generation
    @State private var unavailable = false

    var body: some View {
        HistoryCard {
            HistoryHeading(art: "HistoryPlan", title: "Plan changes")
            if unavailable {
                Text("I couldn’t load this day’s plan history.").foregroundStyle(HomeColor.muted)
            } else if entries.isEmpty {
                Text("No plans were saved for this day.").foregroundStyle(HomeColor.muted)
            } else {
                ForEach(entries.reversed()) { entry in
                    PlanExplanationDisclosure(plan: entry.plan, archived: entry)
                }
            }
            if !outcomes.isEmpty {
                Divider()
                HistoryHeading(art: "HistorySummary", title: "What happened")
                ForEach(outcomes) { outcome in
                    SleepOutcomeRow(outcome: outcome, calendar: calendar)
                }
            }
            Divider()
            HistoryHeading(art: "HistorySummary", title: "Settling attempts")
            ForEach(attempts) { review in
                let item = review.attempt
                let format = HomeDateFormat(calendar: calendar, locale: locale)
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(item.kind.title + " · Ended without sleep").bold()
                        Spacer()
                        Button { removal = item } label: {
                            Image(systemName: "trash").frame(width: 44, height: 44)
                        }
                        .foregroundStyle(HomeColor.muted)
                        .accessibilityLabel("Delete attempt")
                    }
                    Text(format.time(item.start) + "–" + format.time(item.end) + " · " + item.durationLabel)
                        .monospacedDigit()
                    if review.conflict {
                        Text("This overlaps a sleep or settling time. I left it out of comparisons.")
                    } else if let note = review.retryNote, let retry = review.retryStart {
                        Text("Next attempt · " + format.time(retry)).bold()
                        Text(note)
                    }
                    AttemptReasonMenu(selected: item.reason) { reason in
                        do { try item.updateReason(reason, store: .shared, generation: generation) }
                        catch { attemptError = "I couldn’t update the reason. Refresh History and try again." }
                    }
                }
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 14))
            }
            Button("Log an attempt without sleep") { addingAttempt = true }
                .frame(minHeight: 44)
                .accessibilityIdentifier("history.addAwakeAttempt")
        }
        .sheet(isPresented: $addingAttempt) {
            AwakeAttemptEditor(day: day, calendar: calendar)
        }
        .confirmationDialog("Delete this settling attempt?", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }), presenting: removal) { item in
            Button("Delete attempt", role: .destructive) {
                do { try item.delete(store: .shared, generation: generation) }
                catch { attemptError = "I couldn’t delete the attempt. Refresh History and try again." }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Couldn’t update attempt", isPresented: Binding(
            get: { attemptError != nil }, set: { if !$0 { attemptError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(attemptError ?? "") }
        .accessibilityIdentifier("history.planChanges")
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: .secureDataStoreDidChange)
            .receive(on: RunLoop.main)) { _ in refresh() }
    }

    private func refresh() {
        let store = SecureDataStore.shared
        outcomes = []
        attempts = []
        if generation != store.generation {
            removal = nil
            generation = store.generation
        }
        guard let birth = PlanHistory.birthDate(in: store),
              let history = try? PlanHistory.load(day: day, calendar: calendar, birthDate: birth, store: store) else {
            entries = []
            unavailable = true
            return
        }
        entries = history.entries
        unavailable = false
        let evidence = TrustedObservationAdapter(defaults: store).snapshot(includeDaytime: false, calendar: calendar)
        if evidence.storageIsReadable {
            let report = SleepLearning.recent(records: evidence.sleeps.map(\.record), wakes: evidence.wakes.map(\.record),
                now: Date(), calendar: calendar, birth: birth, store: store, selectedDay: day)
            outcomes = report.outcomes
            attempts = report.attempts
            unavailable = report.unavailable
        }
    }
}

private struct SleepOutcomeRow: View {
    let outcome: SleepLearning.Outcome
    let calendar: Calendar
    @Environment(\.locale) private var locale

    var body: some View {
        let format = HomeDateFormat(calendar: calendar, locale: locale)
        VStack(alignment: .leading, spacing: 5) {
            Text(outcome.kind.title + " · " + format.time(outcome.onset))
                .font(.subheadline.bold())
            if let match = outcome.match {
                Text("My estimate at " + format.time(match.issued) + " · " + format.time(match.target))
                if let window = match.window {
                    Text((match.inWindow == true ? "Inside my window · " : "Outside my window · ") +
                         format.time(window.lowerBound) + "–" + format.time(window.upperBound))
                }
                if let attempt = match.attempt {
                    Text("Started settling · " + format.time(attempt))
                }
            } else {
                Text("I couldn’t match this sleep to an earlier estimate.")
            }
            if let minutes = outcome.settlingMinutes {
                Text("Time to fall asleep · \(minutes) min")
            }
            Text("Sleep · " + TimeFormat.minutes(outcome.netMinutes) + " · Recorded breaks: \(outcome.recordedBreaks)")
            if outcome.routineChanged { Text("You reported a change in routine that day.") }
        }
        .font(.footnote)
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct AwakeAttemptEditor: View {
    let day: Date
    let calendar: Calendar
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var start: Date
    @State private var end: Date
    @State private var precise: RecordingEndpoint?
    @State private var kind = SleepKind.dayNap
    @State private var failed = false
    @State private var generation = SecureDataStore.shared.generation

    init(day: Date, calendar: Calendar) {
        self.day = day
        self.calendar = calendar
        let initial = calendar.isDateInToday(day) ? Date() : calendar.startOfDay(for: day).addingTimeInterval(12 * 3600)
        let minute = RecordingEndpointSelection.minute(initial, calendar: calendar)
        _end = State(initialValue: minute)
        _start = State(initialValue: max(calendar.startOfDay(for: day), minute.addingTimeInterval(-900)))
    }

    @State private var reason: AwakeAttempt.Reason?

    private var format: HomeDateFormat { HomeDateFormat(calendar: calendar, locale: locale) }

    var body: some View {
        NavigationStack {
            RecordingScreen(title: "Settling attempt", saveTitle: "Save attempt",
                            saveEnabled: end > start && end <= Date() && calendar.isDate(start, inSameDayAs: day),
                            onCancel: { dismiss() }, onSave: save, spacing: 16) {
                SleepTypeSelector(selection: $kind)
                RecordingEntryCard(kind: kind, start: $start, end: $end, now: Date(), ongoingBinding: nil,
                                   showsDates: !calendar.isDate(start, inSameDayAs: end), settlingAttempt: true,
                                   editStart: { precise = .start }, editEnd: { precise = .end }) {
                    HStack(spacing: 8) {
                        RecordingArt.plan.image(size: 36)
                        Text(format.fullDay(day)).homeFont(15, weight: .semibold)
                            .foregroundStyle(HomeColor.heading)
                        Spacer(minLength: 0)
                    }
                }
                if end <= start || end > Date() {
                    RecordingValidation(message: "Choose an end after the start and no later than now.")
                }
                AttemptReasonMenu(selected: reason) { reason = $0 }
                    .foregroundStyle(HomeColor.ink)
                    .padding(16)
                    .modifier(HomeCardSurface())
                Text("Save each try separately, leaving out any pause. This won’t add sleep minutes.")
                    .homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
                if failed {
                    RecordingValidation(message: "Check for a running timer, an overlapping entry, or dates before birth.")
                }
            }
            .sheet(item: $precise, content: timeEditor)
            .environment(\.calendar, calendar)
            .environment(\.timeZone, calendar.timeZone)
        }
    }

    private func timeEditor(_ endpoint: RecordingEndpoint) -> some View {
        let title: LocalizedStringKey = endpoint == .start ? "Started" : "Stopped"
        return NavigationStack {
            ScrollView {
                if endpoint == .end {
                    DatePicker("Date", selection: $end, displayedComponents: .date)
                        .padding(.horizontal, 16)
                }
                DatePicker(title, selection: endpoint == .start ? $start : $end, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel).labelsHidden().accessibilityLabel(Text(title))
            }
            .background(HomeColor.stage)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { precise = nil } }
            }
        }
        .tint(HomeColor.accent)
        .presentationDetents([.medium, .large])
    }

    private func save() {
        do {
            try AwakeAttempt(kind: kind, start: start, end: end, reason: reason)
                .save(now: Date(), store: .shared, generation: generation)
            dismiss()
        } catch { failed = true }
    }
}
