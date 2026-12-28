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
            HistoryHeading(art: "TodayPlanHeader", title: "Plan changes")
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
                HistoryHeading(art: "HomeSleepOverview", title: "What happened")
                ForEach(outcomes) { outcome in
                    SleepOutcomeRow(outcome: outcome, calendar: calendar)
                }
            }
            Divider()
            HistoryHeading(art: "HomeSleepOverview", title: "Settling attempts")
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
    @State private var start: Date
    @State private var end: Date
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

    var body: some View {
        NavigationStack {
            RecordingScreen(title: "Settling attempt", saveTitle: "Save attempt",
                            saveEnabled: end > start && end <= Date() && calendar.isDate(start, inSameDayAs: day),
                            onCancel: { dismiss() }, onSave: save, spacing: 16, usesEntryCard: true) {
                SleepTypeSelector(selection: $kind)
                VStack(alignment: .leading, spacing: 12) {
                    Label("Ended without sleep", systemImage: "timer")
                        .font(.headline).foregroundStyle(HomeColor.heading)
                    Text(HomeDateFormat(calendar: calendar, locale: .current).fullDay(day))
                        .font(.footnote).foregroundStyle(HomeColor.muted)
                    DatePicker("Started", selection: $start, displayedComponents: .hourAndMinute)
                    DatePicker("Stopped", selection: $end, displayedComponents: [.date, .hourAndMinute])
                    if end <= start || end > Date() {
                        RecordingValidation(message: "Choose an end after the start and no later than now.")
                    }
                    Divider()
                    AttemptReasonMenu(selected: reason) { reason = $0 }
                }
                .foregroundStyle(HomeColor.ink)
                .padding(16)
                .modifier(HomeCardSurface())
                Text("Save each try separately, leaving out any pause. This won’t add sleep minutes.")
                    .font(.footnote).foregroundStyle(HomeColor.muted)
                if failed {
                    RecordingValidation(message: "Check for a running timer, an overlapping entry, or dates before birth.")
                }
            }
            .environment(\.calendar, calendar)
            .environment(\.timeZone, calendar.timeZone)
        }
    }

    private func save() {
        do {
            try AwakeAttempt(kind: kind, start: start, end: end, reason: reason)
                .save(now: Date(), store: .shared, generation: generation)
            dismiss()
        } catch { failed = true }
    }
}
