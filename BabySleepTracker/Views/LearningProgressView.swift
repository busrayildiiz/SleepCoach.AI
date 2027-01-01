import SwiftUI
import Combine

/// Each visible tab reads the same local, versioned evidence as Daytime Review.
/// Keep the evaluator's entire-history integrity checks off the main actor.
@MainActor
private final class LearningSource: ObservableObject {
    @Published private(set) var report: LearningReport?
    @Published private(set) var issue: String?
    private(set) var profile: ScopedSleepGuidance.Profile?

    // Older profiles stored the birth date as a timestamp. Use the same
    // reader as the coaching plan and recheck it after asynchronous work.
    private var birthDate: Date?

    func stillCurrent(in store: SecureDataStore) -> Bool {
        profile == ScopedSleepGuidance.Profile(store) && birthDate == PlanHistory.birthDate(in: store)
    }

    func invalidate() {
        report = nil
        issue = nil
        profile = nil
        birthDate = nil
    }

    func reload() async {
        await Task.yield()
        guard !Task.isCancelled else { return }
        let store = SecureDataStore.shared
        let scope = ScopedSleepGuidance.Profile(store)
        if !stillCurrent(in: store) { report = nil }
        birthDate = PlanHistory.birthDate(in: store)
        profile = scope
        let calendar = DaytimeReviewWindow.capture(.current)
        guard store.isAvailable, let birth = birthDate, birth.timeIntervalSince1970.isFinite else {
            issue = store.isAvailable ? "Add a date of birth in Settings to see learning progress." : "Records are unavailable."
            report = nil
            return
        }
        let next = await Self.project(birth: birth, calendar: calendar)
        guard !Task.isCancelled, store.isAvailable, scope == ScopedSleepGuidance.Profile(store),
              birth == PlanHistory.birthDate(in: store) else { return }
        issue = next == nil ? "Couldn’t read the sleep records. Please try again." : nil
        report = next
    }

    nonisolated private static func project(birth: Date, calendar: Calendar) async -> LearningReport? {
        guard !Task.isCancelled else { return nil }
        let evidence = TrustedObservationAdapter(defaults: SecureDataStore.shared).snapshot(calendar: calendar)
        guard !Task.isCancelled else { return nil }
        return LearningReport(evidence: evidence, birth: birth, now: Date(), calendar: calendar)
    }
}

private enum LearningPage: Hashable, Identifiable {
    case progress, rules, logs, letter, firstNaps, numbers, scope, counted, day(Date), review(Date)
    var id: Self { self }
    var title: String {
        switch self {
        case .progress: return "AI Coach"
        case .rules: return "Which days count?"
        case .logs, .counted: return "Sleep logs"
        case .letter: return "First summary"
        case .firstNaps: return "First nap times"
        case .numbers: return "Daily averages"
        case .scope: return "About this summary"
        case .day: return "Day detail"
        case .review: return "Review daytime"
        }
    }
}

struct LearningProgressEntry: View {
    var compact = false
    @Environment(\.isTabActive) private var active
    @Environment(\.coachIsListening) private var coachIsListening
    @StateObject private var source = LearningSource()
    @State private var revision = 0
    @State private var page: LearningPage?

    private var changes: some Publisher<Notification, Never> {
        let names: [Notification.Name] = [.sleepRecordsDidChange, .dailyWakeRecordsDidChange,
            .observationProvenanceDidChange, .secureDataStoreDidChange, .babyProfileDidChange,
            .NSSystemTimeZoneDidChange, .NSCalendarDayChanged, UIApplication.didBecomeActiveNotification]
        return Publishers.MergeMany(names.map { NotificationCenter.default.publisher(for: $0) })
            .receive(on: RunLoop.main)
    }

    var body: some View {
        VStack(spacing: 12) {
            if let report = source.report {
                if compact {
                    Button {
                        coachIsListening.wrappedValue = true
                        page = report.letter == nil ? .progress : .letter
                    } label: {
                        HStack(spacing: 10) {
                            HomeArt.coach.image(size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(report.letter == nil ? report.heading : "Your free summary is ready")
                                    .homeFont(14, weight: .semibold, relativeTo: .subheadline)
                                Text(report.letter == nil ? "See learning progress" : "Read your coach’s note")
                                    .homeFont(12, relativeTo: .footnote)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }
                        .padding(11).foregroundStyle(HomeColor.warm).multilineTextAlignment(.leading)
                        .background(HomeColor.coach, in: RoundedRectangle(cornerRadius: 17))
                        .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(HomeColor.coachLine) }
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("home.learning")
                } else {
                    LearningProgressCard(report: report) { page = $0 }
                }
            } else if let issue = source.issue {
                Text(issue).foregroundStyle(HomeColor.muted)
                Button("Try again") { revision += 1 }
            } else {
                ProgressView("Checking sleep logs")
            }
        }
        .task(id: active ? revision : nil) {
            if active { await source.reload() } else { source.invalidate() }
        }
        .onReceive(changes) { _ in
            if !source.stillCurrent(in: SecureDataStore.shared) {
                page = nil
                source.invalidate()
            }
            revision += 1
        }
        .sheet(item: $page) { start in
            LearningPages(source: source, start: start) { revision += 1 }
        }
    }
}

private struct LearningSunrise: View {
    let progress: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false

    var body: some View {
        GeometryReader { geo in
            let fraction = visible || reduceMotion ? progress : 0
            ZStack {
                Image("LearningSky").resizable()
                Image("LearningSun").resizable()
                    .offset(y: geo.size.height * CGFloat((56 - 92 * pow(fraction, 0.59)) / 180))
                Image("LearningHills").resizable()
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.8), value: fraction)
        }
        .aspectRatio(362.0 / 180, contentMode: .fit)
        .clipped().accessibilityHidden(true)
        .onAppear { visible = true }
    }
}

private struct LearningProgressCard: View {
    let report: LearningReport
    let open: (LearningPage) -> Void

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 0) {
                LearningSunrise(progress: report.progress)
                VStack(spacing: 12) {
                    Text(report.heading).homeFont(25, weight: .bold, relativeTo: .title2)
                        .accessibilityAddTraits(.isHeader)
                    if !report.unsupportedAge {
                        HStack(spacing: 4) {
                            ForEach(0..<report.target, id: \.self) { i in
                                Capsule().fill(color(i)).frame(height: 6)
                            }
                        }.frame(maxWidth: 210).accessibilityHidden(true)
                    }
                    Text(report.message).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    if report.letter != nil {
                        Button("View free summary") { open(.letter) }
                            .buttonStyle(HomeActionStyle(primary: true))
                            .accessibilityIdentifier("learning.summary")
                    } else {
                        Button("Which days count?") { open(.rules) }
                            .buttonStyle(HomeActionStyle())
                    }
                }.padding(.horizontal, 22).padding(.bottom, 16).multilineTextAlignment(.center)
            }
            .clipShape(RoundedRectangle(cornerRadius: 24)).modifier(HomeCardSurface())
            if !report.unsupportedAge {
                VStack(spacing: 0) {
                    HStack {
                        HomeSectionLabel(title: "RECENT LOGS", art: .plan)
                        Spacer()
                        if !report.logs.isEmpty { Button("See all") { open(.logs) }.frame(minHeight: 44) }
                    }
                    if report.logs.isEmpty {
                        Text("Your recent days will appear here after you log a wake or sleep.")
                            .font(.subheadline).foregroundStyle(HomeColor.muted).padding(.vertical, 10)
                    }
                    LearningLogRows(days: Array(report.logs.prefix(3)), calendar: report.calendar, open: open)
                }.padding(14).modifier(HomeCardSurface())
            }
        }
        .foregroundStyle(HomeColor.ink)
        .accessibilityElement(children: .contain).accessibilityIdentifier("learning.progress")
    }

    private func color(_ index: Int) -> Color {
        let filled = min(report.count, report.target)
        if index >= filled { return HomeColor.track }
        return index == filled - 1 ? Color(red: 1, green: 0.69, blue: 0.31) : HomeColor.ribbon
    }
}

private struct LearningLogRows: View {
    let days: [LearningReport.Day]
    let calendar: Calendar
    let open: (LearningPage) -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        ForEach(days) { day in
            Divider()
            Button { open(.day(day.id)) } label: {
                HStack(spacing: 10) {
                    Image(systemName: day.result.qualifies ? "checkmark" : "sunrise")
                        .frame(width: 32, height: 32)
                        .background(day.result.qualifies ? HomeColor.inset : HomeColor.coach, in: Circle())
                        .accessibilityHidden(true)
                    Text(HomeDateFormat(calendar: calendar, locale: locale).day(day.id)).foregroundStyle(HomeColor.heading)
                    Spacer(minLength: 4)
                    Text(day.note).font(.subheadline).multilineTextAlignment(.trailing)
                    Image(systemName: "chevron.right").font(.caption)
                }
                .frame(minHeight: 48).contentShape(Rectangle())
                .foregroundStyle(day.result.qualifies ? HomeColor.accent : HomeColor.warm)
            }.buttonStyle(.plain)
        }
    }
}

private struct LearningPages: View {
    @ObservedObject var source: LearningSource
    let start: LearningPage
    let retry: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var path: [LearningPage] = []
    @State private var wake: LearningDay?
    @Environment(\.coachIsListening) private var coachIsListening
    @SecureStorage("parentName") private var parentName: String = ""

    private var baby: String {
        let name = source.profile?.babyName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "your baby" : name
    }

    var body: some View {
        NavigationStack(path: $path) {
            page(start)
                .navigationDestination(for: LearningPage.self) { page($0) }
        }
        .tint(HomeColor.accent)
        .fontDesign(.rounded)
        .sheet(item: $wake, onDismiss: retry) { day in
            if let calendar = source.report?.calendar {
                HistoricalWakeEditor(day: day.id, calendar: calendar, fixedDay: true) { _, _ in retry() }
            }
        }
    }

    private func open(_ page: LearningPage) { path.append(page) }

    @ViewBuilder
    private func page(_ page: LearningPage) -> some View {
        if case .review(let id) = page, let report = source.report {
            DaytimeCoverageReviewView(initialDay: id, initialCalendar: report.calendar) {
                SleepRecordPersistence().saveRecording($0)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    if let report = source.report {
                        content(page, report, HomeDateFormat(calendar: report.calendar, locale: locale))
                    } else {
                        Text(source.issue ?? "Checking sleep logs")
                        Button("Try again", action: retry)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }
            .foregroundStyle(HomeColor.ink)
            .background(HomeColor.stage.ignoresSafeArea())
            .navigationTitle(page.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if page == .letter {
                        Button { open(.scope) } label: { Image(systemName: "info.circle") }
                            .accessibilityLabel("About this summary")
                    } else {
                        Button("Done") { dismiss() }
                    }
                }
                if page == .letter && path.isEmpty {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func content(_ page: LearningPage, _ report: LearningReport, _ format: HomeDateFormat) -> some View {
        switch page {
        case .progress:
            LearningProgressCard(report: report, open: open)
        case .rules:
            let policy = LearningReport.policy
            VStack(alignment: .leading, spacing: 14) {
                Text("A day runs from one morning wake to the next.").font(.headline)
                Text("Record both wakes, link the following wake to the completed night and confirm daytime recording, even on a day without naps.")
                Text("Unverified, conflicting or incomplete records can keep a day from counting. Today is still in progress.")
                Divider()
                Text("Recent days").font(.headline)
                Text("We look for \(report.target) complete days in the last \(policy.historicalDayCount), including \(policy.minimumRecentQualifyingDays) in the last \(policy.recentDayCount) and one in the last \(policy.maximumLatestDayAge). They can be nonconsecutive.")
                Text("This count describes your records. It doesn’t measure prediction accuracy.").foregroundStyle(HomeColor.muted)
            }.padding(20).modifier(HomeCardSurface())
        case .logs:
            rows(report.logs, calendar: report.calendar)
        case .day(let id):
            if let day = report.logs.first(where: { $0.id == id }) {
                detail(day, format)
            } else {
                Text("This date is no longer in your recent logs.")
            }
        default:
            if let letter = report.letter, let first = letter.days.first, let last = letter.days.last {
                let range = "\(format.day(first.id)) – \(format.day(last.id))"
                switch page {
                case .letter: note(letter, range: range)
                case .numbers:
                    VStack(spacing: 15) {
                        Text("Averages across \(letter.days.count) recorded days").font(.headline)
                        LabeledContent("Naps", value: TimeFormat.minutes(letter.napAverage))
                        Divider()
                        LabeledContent("Night sleep", value: TimeFormat.minutes(letter.nightAverage))
                        Divider()
                        LabeledContent("Total sleep", value: TimeFormat.minutes(letter.totalAverage)).bold()
                    }.padding(18).modifier(HomeCardSurface())
                    logsButton
                case .firstNaps:
                    Text(letter.observation).font(.headline)
                    LearningNapChart(letter: letter, format: format) { open(.day($0)) }
                case .scope:
                    VStack(alignment: .leading, spacing: 15) {
                        Text("Your first summary is free. No subscription has started.").font(.headline)
                        Text("It covers the most recent \(letter.days.count) complete days from \(range). Missing days don’t count as zero sleep.")
                        Text("Recorded awake breaks are excluded. Each average is rounded to the nearest minute.")
                        Text("This note describes your local records. It can change when you update them.")
                    }.padding(18).modifier(HomeCardSurface())
                    logsButton
                case .counted: rows(letter.days, calendar: report.calendar)
                default: EmptyView()
                }
            } else {
                LearningProgressCard(report: report, open: open)
            }
        }
    }

    private var logsButton: some View {
        Button("View sleep logs") { open(.counted) }.buttonStyle(HomeActionStyle(primary: true))
    }

    private func rows(_ days: [LearningReport.Day], calendar: Calendar) -> some View {
        VStack(spacing: 0) {
            LearningLogRows(days: days, calendar: calendar, open: open)
        }.padding(14).modifier(HomeCardSurface())
    }

    private func detail(_ day: LearningReport.Day, _ format: HomeDateFormat) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(format.fullDay(day.id)).font(.title3.bold())
            Text(day.note).foregroundStyle(HomeColor.warm)
            if let morning = day.morning {
                LabeledContent("Morning wake", value: format.time(morning))
            }
            ForEach(Array(day.sleeps.enumerated()), id: \.offset) { _, record in
                let label = record.kind == .break ? "Awake break" : record.kind == .dayNap ? "Nap" : "Night sleep"
                let end = record.observedEnd.map { format.end($0, after: record.date) } ?? "Unconfirmed"
                LabeledContent(label, value: "\(format.time(record.date)) – \(end)")
            }
            if let following = day.following {
                LabeledContent("Next wake", value: format.time(following))
            }
            if day.needsWake {
                Button("Add wake time") { wake = day.result.day }.buttonStyle(HomeActionStyle(primary: true))
            }
            Button("Review daytime recording") { open(.review(day.id)) }.buttonStyle(HomeActionStyle())
            if !day.result.qualifies {
                Text("You can also open this date in History to check the night and its linked wake.")
                    .font(.footnote).foregroundStyle(HomeColor.muted)
            }
        }.padding(18).modifier(HomeCardSurface())
    }

    @ViewBuilder
    private func note(_ letter: LearningReport.Letter, range: String) -> some View {
        let name = parentName.split(whereSeparator: \.isWhitespace).first.map(String.init)
        let subject = baby == "your baby" ? "Your baby" : baby
        let secondCount = letter.days.filter { $0.naps.count >= 2 }.count
        VStack(alignment: .leading, spacing: 17) {
            VStack(spacing: 6) {
                Image(coachIsListening.wrappedValue ? "HomeCoachOpen" : "HomeCoachClosed")
                    .resizable().scaledToFit().frame(width: 78, height: 78)
                    .accessibilityHidden(true)
                Text("A note about \(baby)").homeFont(23, weight: .bold, relativeTo: .title2)
                Text("\(range) · \(letter.days.count) recorded days").font(.footnote).foregroundStyle(HomeColor.muted)
            }.frame(maxWidth: .infinity).multilineTextAlignment(.center)
            Text(name.map { "Hi \($0)," } ?? "Hi there,").font(.headline)
            Text("I looked back at \(baby)’s mornings. Here’s what I noticed about the first nap.")
            Button { open(.firstNaps) } label: {
                HStack {
                    Text(letter.observation).font(.body.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.caption)
                }
                .foregroundStyle(HomeColor.warm).multilineTextAlignment(.leading)
                .padding(14).background(HomeColor.coach, in: RoundedRectangle(cornerRadius: 16))
            }.buttonStyle(.plain)
            if secondCount > 0 {
                Text("A second nap followed on \(secondCount) of those \(letter.days.count) days.")
            }
            Text("You can use these times as a starting point. Tomorrow, let \(baby)’s own sleepy cues guide you.")
            Label("Your sleep coach", systemImage: "heart").font(.subheadline.bold()).foregroundStyle(HomeColor.accent)
        }
        .lineSpacing(3).padding(20).modifier(HomeCardSurface()).accessibilityIdentifier("learning.letter")
        Button { open(.numbers) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(subject)’s sleep in numbers").font(.headline)
                    Text("Daily averages and all \(letter.days.count) logs").font(.footnote).foregroundStyle(HomeColor.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(HomeColor.accent)
            }.multilineTextAlignment(.leading).padding(18).modifier(HomeCardSurface())
        }.buttonStyle(.plain)
    }
}

private struct LearningNapChart: View {
    let letter: LearningReport.Letter
    let format: HomeDateFormat
    let open: (Date) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicType

    var body: some View {
        VStack(spacing: 0) {
            ForEach(letter.days) { day in
                Button { open(day.id) } label: {
                    HStack {
                        Text(format.day(day.id))
                        if let time = letter.firstNaps[day.id] {
                            if dynamicType.isAccessibilitySize { Spacer(minLength: 1) }
                            else { plot(time).accessibilityHidden(true) }
                            Text(LearningReport.Letter.clock(time)).monospacedDigit()
                        } else {
                            Spacer()
                            Text("No nap")
                        }
                        Image(systemName: "chevron.right").font(.caption)
                    }.frame(minHeight: 46).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if !dynamicType.isAccessibilitySize, let band = letter.band, letter.firstNaps.values.filter(band.contains).count > 1 {
                Text("The shaded band shows the largest group of first naps within half an hour.")
                    .font(.footnote).foregroundStyle(HomeColor.muted).padding(.top, 12)
            }
        }.padding(16).modifier(HomeCardSurface())
    }

    private func plot(_ time: Int) -> some View {
        let values = letter.firstNaps.values
        let lower = (values.min() ?? time) - 15
        let span = CGFloat((values.max() ?? time) + 15 - lower)
        return GeometryReader { geo in
            let unit = max(0, geo.size.width - 10) / span
            ZStack(alignment: .leading) {
                Capsule().fill(HomeColor.track).frame(height: 2)
                if let band = letter.band, values.filter(band.contains).count > 1 {
                    RoundedRectangle(cornerRadius: 5).fill(HomeColor.ribbon.opacity(0.24))
                        .frame(width: CGFloat(band.upperBound - band.lowerBound) * unit + 10)
                        .offset(x: CGFloat(band.lowerBound - lower) * unit)
                }
                Circle().fill(HomeColor.accent).frame(width: 10, height: 10)
                    .offset(x: CGFloat(time - lower) * unit)
            }.frame(height: 28)
        }.frame(height: 28).padding(.horizontal, 5)
    }
}
