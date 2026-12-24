import SwiftUI

struct InsightsView: View {
    @Environment(\.isTabActive) private var isTabActive
    @Binding var sleepConfirmation: StillSleepingConfirmation?

    private enum CoachTab: String, CaseIterable {
        case overview = "Coach"
        case predictions = "Reasoning"
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedTab: CoachTab = .overview
    @State private var manualActionOverrides: [String: Bool] = [:]
    @StateObject private var orchestrator = SleepCoachOrchestrator.shared

    @SecureStorage("babyName") private var babyName: String = "Baby"

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {
                headerSection
                tabPicker
                sleepDaySummary

                if selectedTab == .overview {
                    coachHeroCard
                    if let explanation = orchestrator.planExplanation {
                        PlanExplanationDisclosure(plan: explanation)
                            .padding(15).modifier(HomeCardSurface())
                    }
                    if orchestrator.snapshot?.hasCurrentSleep != true {
                        if actionTargetTime != nil { takeActionCard }
                        watchForSignsCard
                    }
                    aiCoachNoteCard
                    observedSleepCard
                    learningProgressOverviewCard
                } else {
                    predictionLogicStack
                }
            }

            .padding(.horizontal, 13)
            .padding(.top, 18)
            .padding(.bottom, 112)
            .accessibilityElement(children: .contain)
            .accessibilityHidden(!isTabActive)
        }
        .background(HomeColor.stage)
        .foregroundStyle(HomeColor.ink)
        .fontDesign(.rounded)
        .tint(HomeColor.accent)
        .onAppear {
            orchestrator.loadCachedLLMResponse()
            refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: .sleepRecordsDidChange)
            .receive(on: RunLoop.main)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .dailyWakeRecordsDidChange)
            .receive(on: RunLoop.main)) { _ in refresh() }
        .environment(\.locale, Locale(identifier: "en_US"))
    }

    @ViewBuilder
    private var sleepDaySummary: some View {
        if let snapshot = orchestrator.snapshot {
            adaptiveRow {
                metric("Sleep Day", snapshot.recordedSleepDay.display)
                metric("Rolling 24h", snapshot.recordedRolling24h.display)
            }
            if !snapshot.subtotalsAreReliable {
                let reason = [snapshot.recordedSleepDay, snapshot.recordedDaytime, snapshot.recordedRolling24h]
                    .compactMap(\.unavailableReason).first { $0 == .conflict || $0 == .unresolvedBreak }
                notice(reason?.rawValue ?? "Sleep records need review")
            }
        }
    }

    private func adaptiveRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout { content() }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(title).font(.caption).foregroundStyle(HomeColor.muted)
            Text(value).font(.subheadline.bold()).monospacedDigit()
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func card<Content: View>(_ title: String, _ asset: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 7) {
                Image(asset).resizable().scaledToFit().frame(width: 31, height: 31).accessibilityHidden(true)
                Text(title).tracking(1).homeFont(11.5, weight: .bold, relativeTo: .caption)
                    .foregroundStyle(HomeColor.accent).accessibilityAddTraits(.isHeader)
            }
            content()
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .modifier(HomeCardSurface())
    }

    private func notice(_ message: String) -> some View {
        Label(message, systemImage: "info.circle").font(.footnote).foregroundStyle(HomeColor.warm)
    }

    private var headerSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("AI Coach").font(.title.bold()).accessibilityAddTraits(.isHeader)
                Text(headerSubtitle).font(.subheadline).foregroundStyle(HomeColor.muted)
            }
            Spacer()
            HomeArt.coach.image(size: 56)
        }
        .padding(.horizontal, 6)
    }

    private var headerSubtitle: String {
        orchestrator.snapshot?.nextSleepKind == .bedtime
            ? "Sleep guidance for tonight"
            : "Sleep guidance for today"
    }

    private var tabPicker: some View {
        HStack(spacing: 0) {
            ForEach(CoachTab.allCases, id: \.self) { tab in
                let selected = selectedTab == tab
                Button { selectedTab = tab } label: {
                    HStack(spacing: 6) {
                        if tab == .overview { Image(systemName: "sparkles").accessibilityHidden(true) }
                        Text(tab.rawValue).font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .foregroundStyle(selected ? HomeColor.accent : HomeColor.muted)
                    .background(selected ? HomeColor.card : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(HomeColor.track.opacity(0.7), in: RoundedRectangle(cornerRadius: 15))
    }

    private var coachHeroCard: some View {
        let snapshot = orchestrator.snapshot
        let isBedtime = snapshot?.nextSleepKind == .bedtime
        let current = snapshot?.currentSleepKind
        let targetTime = actionTargetTime
        let confidence = overallConfidence
        let windowText = current != nil ? "Record the observed end when your baby wakes." : (isBedtime ? bedtimeWindowText : napWindowText)
        let source = current != nil ? .currentActivity : (isBedtime ? snapshot?.night.source : snapshot?.daytime.source)
        let limitation = isBedtime ? snapshot?.night.recommendation.limitation : snapshot?.daytime.recommendation.limitation

        return card(isBedtime ? "TONIGHT’S PLAN" : "TODAY’S PLAN",
                    isBedtime ? HomeArt.bedtime.rawValue : "TodaySleepNapActive") {
            adaptiveRow {
                VStack(alignment: .leading, spacing: 4) {
                    Text(current != nil ? "Current sleep" : (isBedtime ? "Bedtime" : "Next nap")).bold()
                    Text(current.map { $0 == .nightSleep ? "Sleeping tonight" : "Sleeping now" } ?? time(targetTime))
                        .homeFont(current == nil && targetTime != nil ? 46 : 25, weight: .bold, relativeTo: .title)
                        .monospacedDigit()
                        .accessibilityIdentifier(current == nil ? "coach.nextSleep" : "coach.currentSleep")
                    Text(windowText).font(.footnote).foregroundStyle(HomeColor.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if current == nil, let confidence {
                    ring("\(confidence)%", label: "Confidence", fraction: CGFloat(confidence) / 100)
                }
            }
            Divider()
            adaptiveRow {
                Text(source?.rawValue ?? "Planning").bold().foregroundStyle(HomeColor.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Label(lastUpdatedText, systemImage: "clock").foregroundStyle(HomeColor.muted)
            }.font(.caption)
            if current == nil, let limitation { notice(limitation.rawValue) }
        }
    }

    private func ring(_ value: String, label: String, fraction: CGFloat) -> some View {
        VStack(spacing: 1) {
            Text(value).font(.title3.bold())
            Text(label).font(.caption2)
        }
        .padding(12)
        .frame(minWidth: 94, minHeight: 94)
        .aspectRatio(1, contentMode: .fit)
        .background {
            Circle().stroke(HomeColor.track, lineWidth: 6)
            Circle().trim(from: 0, to: fraction)
                .stroke(HomeColor.accent, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .accessibilityElement(children: .combine)
        .padding(4)
    }

    private var lastUpdatedText: String {
        guard let generatedAt = orchestrator.snapshot?.generatedAt else { return "Updated just now" }
        let minutes = max(0, Int(Date().timeIntervalSince(generatedAt) / 60))
        if minutes < 1 { return "Updated just now" }
        if minutes == 1 { return "Updated 1 min ago" }
        if minutes < 60 { return "Updated \(minutes) min ago" }
        return "Updated \(minutes / 60)h ago"
    }

    private var takeActionCard: some View {
        card(actionCardTitle, HomeArt.plan.rawValue) {
            Text(minutesToGoText).font(.caption.bold()).foregroundStyle(HomeColor.warm)
                .padding(.horizontal, 10).padding(.vertical, 5).background(HomeColor.breakTile, in: Capsule())
            ForEach(actionItems) { item in
                if item.id != actionItems.first?.id { Divider() }
                actionRow(item)
            }
        }
        .accessibilityIdentifier("coach.sleepPreparation")
    }

    private func actionRow(_ item: PreSleepActionItem) -> some View {
        let done = actionStatus(item) == .completed
        return Button { toggleAction(item) } label: {
            HStack(spacing: 11) {
                Image(systemName: item.icon).foregroundStyle(item.iconColor)
                    .frame(width: 35, height: 35).background(item.iconBackground, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).fontWeight(.semibold).strikethrough(done)
                    Text(item.subtitle).font(.caption).foregroundStyle(HomeColor.muted)
                }
                Spacer(minLength: 0)
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(done ? HomeColor.accent : HomeColor.muted)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(done ? "Completed" : "Not completed")
    }

    private var watchForSignsCard: some View {
        card("WATCH FOR THESE SIGNS", "TodaySleepReadyBed") {
            Text("Take your baby to bed when you see 2 or more signs.")
            signBand("Ready for sleep", "Rubbing eyes · Yawning · Quiet play · Slower movements", ready: true)
            signBand("Getting overtired", "Arching back · Fussiness increasing · Hyperactive bursts · Harder to settle", ready: false)
        }
    }

    private func signBand(_ title: String, _ signs: String, ready: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: ready ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(ready ? Color.white : Color.black, ready ? Color.green : Color.yellow)
                    .font(.title3).accessibilityHidden(true)
                Text(title).bold().foregroundStyle(ready ? HomeColor.live : HomeColor.warm)
            }
            Text(signs).font(.footnote).lineSpacing(3)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(ready ? HomeColor.liveBackground : HomeColor.breakTile, in: RoundedRectangle(cornerRadius: 15))
    }

    private var aiCoachNoteCard: some View {
        card("AI COACH NOTE", HomeArt.coach.rawValue) {
            Text(coachTipText).lineSpacing(3)
            if let note = orchestrator.localPlan?.checkInNote {
                Divider()
                Text("From today’s check-in").font(.caption.bold()).foregroundStyle(HomeColor.accent)
                Text(note).font(.footnote).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("coach.plan.checkIn")
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { orchestrator.refreshLLM() } label: {
                Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
            }
            .disabled(orchestrator.isLLMLoading)
            .accessibilityLabel("Refresh coach note").padding(8)
        }
    }

    private var observedSleepCard: some View {
        let report = orchestrator.learning
        return card("WHAT I’VE OBSERVED · 14 DAYS", "TodayPlanHeader") {
            if report.unavailable {
                Text("I couldn’t verify all the saved plans. Some comparisons may be missing.")
            }
            if !report.attempts.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Settling attempts", systemImage: "timer")
                        .font(.headline).foregroundStyle(HomeColor.accent)
                    let naps = report.attemptNote(for: .dayNap)
                    if let naps { Text(naps) }
                    if let nights = report.attemptNote(for: .nightSleep) {
                        if naps != nil { Divider() }
                        Text(nights)
                    }
                    if report.attempts.contains(where: { $0.conflict }) {
                        Text("I left out overlapping attempts. You can review them in History.")
                    }
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 14))
                .accessibilityIdentifier("coach.settlingAttempts")
            }
            if report.outcomes.isEmpty {
                Text("I’ll compare completed naps and nights with the estimates I made beforehand. You can add the time it took to fall asleep whenever you like.")
            } else {
                ForEach(report.summaries) { summary in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(summary.kind == .dayNap ? "Naps" : "Night sleep")
                            .font(.headline).foregroundStyle(HomeColor.accent)
                        if let sleep = summary.averageSleep {
                            Text("Average sleep · " + TimeFormat.minutes(sleep) + " (\(summary.samples.count) records)")
                        }
                        if let awake = summary.averageAwake {
                            Text("Average time awake before sleep · " + TimeFormat.minutes(awake))
                        }
                        if let latency = summary.averageSettling {
                            Text("Average time to fall asleep · \(latency) min (\(summary.measured.count) timed)")
                        } else {
                            Text("Time to fall asleep hasn’t been recorded.")
                        }
                        if !summary.windows.isEmpty {
                            Text("Sleep started within my estimated window \(summary.windows.filter { $0 }.count) of \(summary.windows.count) times.")
                        } else {
                            Text("I don’t have a matching estimate window yet.")
                        }
                        if let comparison = summary.comparison { Text(comparison).font(.footnote) }
                    }
                    .monospacedDigit()
                }
                Divider()
                Text("I can compare timing, but I can’t tell from these records alone whether my suggestion helped. I haven’t changed the plan based on these results.")
                    .font(.footnote).foregroundStyle(HomeColor.muted)
            }
        }
        .accessibilityIdentifier("coach.observedSleep")
    }

    private var learningProgressOverviewCard: some View {
        let tracked = min(trackedDays, 14)
        return card("RECORDING ACTIVITY", "HomeSleepOverview") {
            adaptiveRow {
                ring("\(tracked)/14", label: "days", fraction: CGFloat(tracked) / 14)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Days with records").bold()
                    learningBars(tracked: tracked)
                    if let report = orchestrator.snapshot?.dataQualityReport { coverageNote(report) }
                }
            }
        }
    }

    private func learningBars(tracked: Int) -> some View {
        HStack(spacing: 4) {
            ForEach(0..<14, id: \.self) { index in
                RoundedRectangle(cornerRadius: 5)
                    .fill(index < tracked ? HomeColor.ribbon : HomeColor.track)
                    .frame(height: 12)
            }
        }.accessibilityHidden(true)
    }

    private func actionStatus(
        _ item: PreSleepActionItem,
        now: Date = .now
    ) -> ActionStatus {

        if manualActionOverrides[item.id] == true {
            return .completed
        }

        guard let target = actionTargetTime?.addingMinutes(-item.offsetMinutesBeforeTarget) else { return .upcoming }

        if now >= target {
            return .readyNow
        }

        return .upcoming
    }

    private var minutesToGoText: String {
        guard let target = actionTargetTime else { return "Time unavailable" }
        let minutes = Int(target.timeIntervalSince(Date()) / 60)
        guard minutes > 0 else { return "Estimated time passed" }
        return "~\(minutes) min to go"
    }


    private func toggleAction(_ item: PreSleepActionItem) {

        let currentlyDone = actionStatus(item) == .completed

        manualActionOverrides[item.id] = !currentlyDone
    }

    // MARK: - Action Item Model

    private struct PreSleepActionItem: Identifiable {
        let id : String
        let icon: String
        let iconColor: Color
        let iconBackground: Color
        let title: String
        let subtitle: String
        let offsetMinutesBeforeTarget: Int
    }

    private var actionTargetTime: Date? {
        guard let snapshot = orchestrator.snapshot, !snapshot.hasCurrentSleep else { return nil }
        return snapshot.nextSleepKind == .bedtime
            ? snapshot.night.recommendation.value : snapshot.daytime.recommendation.value
    }

    private var isBedtimeAction: Bool {
        orchestrator.snapshot?.nextSleepKind == .bedtime
    }

    private var actionCardTitle: String {
        isBedtimeAction ? "TAKE ACTION NOW" : "NAP PREP"
    }

    private var actionItems: [PreSleepActionItem] {
        isBedtimeAction ? bedtimeActionItems : napActionItems
    }

    private var bedtimeActionItems: [PreSleepActionItem] {
        [
            PreSleepActionItem(
                id: "dim_lights",
                icon: "lamp.desk.fill", iconColor: .orange, iconBackground: Color.orange.opacity(0.15),
                title: "Start dimming lights",
                subtitle: actionTargetTime.map { "Begin by \(time($0.addingMinutes(-45)))" } ?? "Dim the lights before sleep",
                offsetMinutesBeforeTarget: 45
            ),
            PreSleepActionItem(
                id: "quiet_play",
                icon: "gamecontroller.fill", iconColor: HomeColor.live, iconBackground: HomeColor.live.opacity(0.15),
                title: "Quiet play only",
                subtitle: "Avoid stimulating activities",
                offsetMinutesBeforeTarget: 30
            ),
            PreSleepActionItem(
                id: "feed",
                icon: "cup.and.saucer.fill", iconColor: HomeColor.accent, iconBackground: HomeColor.ribbon.opacity(0.15),
                title: "Feed before bedtime",
                subtitle: actionTargetTime.map { "Finish feeding by \(time($0.addingMinutes(-15)))" } ?? "Feed before the usual bedtime routine",
                offsetMinutesBeforeTarget: 15
            ),
            PreSleepActionItem(
                id: "prepare_env",
                icon: "moon.zzz.fill", iconColor: HomeColor.accent, iconBackground: HomeColor.ribbon.opacity(0.10),
                title: "Prepare sleep environment",
                subtitle: "Dark, cool, and calm",
                offsetMinutesBeforeTarget: 10
            ),
            PreSleepActionItem(
                id: "routine",
                icon: "book.fill", iconColor: .orange, iconBackground: Color.orange.opacity(0.15),
                title: "Begin bedtime routine",
                subtitle: "Bath, book, and cuddles",
                offsetMinutesBeforeTarget: 0
            )
        ]
    }

    private var napActionItems: [PreSleepActionItem] {
        [
            PreSleepActionItem(
                id: "sleepy_cues",
                icon: "eye.fill", iconColor: HomeColor.accent, iconBackground: HomeColor.ribbon.opacity(0.12),
                title: "Watch for sleepy cues",
                subtitle: "Yawning, eye rubbing, fussiness",
                offsetMinutesBeforeTarget: 20
            ),
            PreSleepActionItem(
                id: "quiet_play",
                icon: "gamecontroller.fill", iconColor: HomeColor.live, iconBackground: HomeColor.live.opacity(0.15),
                title: "Quiet play only",
                subtitle: "Avoid stimulating activities",
                offsetMinutesBeforeTarget: 15
            ),
            PreSleepActionItem(
                id: "dim_room",
                icon: "lamp.desk.fill", iconColor: .orange, iconBackground: Color.orange.opacity(0.15),
                title: "Dim the room",
                subtitle: actionTargetTime.map { "Begin by \(time($0.addingMinutes(-10)))" } ?? "Start the usual nap routine",
                offsetMinutesBeforeTarget: 10
            ),
            PreSleepActionItem(
                id: "prepare_space",
                icon: "moon.zzz.fill", iconColor: HomeColor.accent, iconBackground: HomeColor.ribbon.opacity(0.10),
                title: "Prepare sleep space",
                subtitle: "Dark, cool, and calm",
                offsetMinutesBeforeTarget: 5
            ),
            PreSleepActionItem(
                id: "nap_routine",
                icon: "book.fill", iconColor: .orange, iconBackground: Color.orange.opacity(0.15),
                title: "Begin nap routine",
                subtitle: "Sound and cuddles",
                offsetMinutesBeforeTarget: 0
            )
        ]
    }


    // MARK: - Reasoning

    @ViewBuilder private var predictionLogicStack: some View {
        if let snapshot = orchestrator.snapshot {
            let report = snapshot.dataQualityReport
            let decision = CoachDecision(snapshot)
            medicalEvidenceCard(ageMonths: snapshot.ageMonths)
            card("PLANNING SOURCE", HomeArt.plan.rawValue) {
                adaptiveRow {
                    fact("Baby’s age", "\(snapshot.ageMonths) months")
                    if let start = decision.start {
                        fact(decision.label, time(start))
                    } else {
                        fact("Source", decision.source.rawValue)
                    }
                }
                if let reason = decision.limitation { notice(reason.rawValue) }
            }
            card("RECORDING COVERAGE", "HomeSleepOverview") {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(report.trackedDays) / 14").font(.title2.bold())
                    Text("days with records").font(.footnote)
                }
                learningBars(tracked: report.trackedDays)
                coverageNote(report)
                if report.plausibilityAnomalyCount > 0 { notice("Some recorded entries need review.") }
            }
            todayComparisonCard(snapshot)
            decisionCard(decision)
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        metric(title, value).padding(10).background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 15))
    }

    private func coverageNote(_ report: DataQualityReport) -> some View {
        notice(report.completeDays == 0 ? "Complete day coverage is unconfirmed."
               : "\(report.completeDays) days have confirmed coverage.")
    }

    private func medicalEvidenceCard(ageMonths: Int) -> some View {
        let profile = DefaultAgeBasedSleepProfileProvider().profile(forAgeMonths: ageMonths)
        return card("MEDICAL EVIDENCE", HomeArt.overview.rawValue) {
            Text("For \(ageMonths)-month-old babies").bold()
            evidence("Naps", napCountText(profile.expectedNapCount))
            evidence("Wake window", hoursMinutesRangeText(profile.wakeWindowRange))
            evidence("Total sleep", hoursMinutesRangeText(profile.totalSleep24hRange))
            evidence("Recommended bedtime", bedtimeRangeText(profile.bedtimeHourRange))
            Text("These guidelines provide the clinical baseline for safe and healthy sleep.")
                .font(.footnote).foregroundStyle(HomeColor.muted)
            VStack(alignment: .leading, spacing: 5) {
                Text("American Academy of Pediatrics").bold().foregroundStyle(HomeColor.accent)
                Text("healthychildren.org")
            }
            .font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
            .padding(12).background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 15))
        }
    }

    private func evidence(_ title: String, _ value: String) -> some View {
        VStack(spacing: 10) {
            adaptiveRow {
                Text(title).frame(maxWidth: .infinity, alignment: .leading)
                Text(value).bold()
            }
            Divider()
        }.font(.footnote)
    }

    @ViewBuilder private func todayComparisonCard(_ snapshot: OrchestratedSnapshot) -> some View {
        if let today = snapshot.recordedSleepDay.comparableMinutes,
           let previousDay = snapshot.evaluationCalendar.date(byAdding: .day, value: -1, to: snapshot.generatedAt),
           let records = SleepRecordPersistence().load(),
           let previous = SleepAccounting(records: records, now: snapshot.generatedAt,
                                          calendar: snapshot.evaluationCalendar).completedSubtotal(on: previousDay).comparableMinutes {
            card("TODAY VS YESTERDAY", HomeArt.overview.rawValue) {
                Text("Today \(TimeFormat.minutes(today)) · Yesterday \(TimeFormat.minutes(previous))")
            }
        }
    }

    private func decisionCard(_ decision: CoachDecision) -> some View {
        card("DECISION FLOW", "TodaySleepLikelyNext") {
            if let target = decision.target, let start = decision.start, let minutes = decision.minutes {
                Text("Why \(time(target)) for \(decision.bedtime ? "bedtime" : "the next nap")?")
                    .font(.title3.bold())
                Text("\(decision.intro) \(time(start)). That’s when I start counting awake time.")
                wakeScale(decision, minutes: minutes)
                adaptiveRow {
                    metric(decision.label, time(start))
                    Image(systemName: "plus")
                    metric("Time awake", hoursMinutesText(minutes))
                    Image(systemName: "equal")
                    metric(decision.bedtime ? "Bedtime starts" : "Next nap", time(target))
                        .foregroundStyle(HomeColor.accent)
                }
                fact(decision.bedtime ? "Bedtime window" : "Estimated nap window",
                     decision.bedtime ? bedtimeWindowText : napWindowText)
                DisclosureGroup("Which records affected this estimate?") {
                    Text(decision.detail).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6).accessibilityIdentifier("coach.reasoning.details")
                }
                .font(.footnote)
            } else {
                Text(decision.fallback).accessibilityIdentifier("coach.reasoning.context")
                if let target = decision.target { fact(decision.source.rawValue, time(target)) }
                else if decision.source == .ageGuidance {
                    Text(decision.bedtime ? bedtimeWindowText : napWindowText).bold()
                }
            }
        }
    }

    private func wakeScale(_ decision: CoachDecision, minutes: Int) -> some View {
        let range = decision.range
        let span = range.upperBound - range.lowerBound
        return VStack(alignment: .leading, spacing: 10) {
            Text("\(decision.bedtime ? "Evening" : "Daytime") wake window · \(decision.age) months")
                .bold().foregroundStyle(HomeColor.accent)
            if range.contains(minutes), span > 0 {
                GeometryReader { proxy in
                    let position = CGFloat(minutes - range.lowerBound) / CGFloat(span)
                    Capsule().fill(HomeColor.ribbon.gradient).frame(height: 7)
                        .overlay(alignment: .leading) {
                            Circle().fill(HomeColor.accent).frame(width: 16, height: 16)
                                .overlay(Circle().stroke(HomeColor.card, lineWidth: 3))
                                .offset(x: (proxy.size.width - 16) * position)
                        }
                }.frame(height: 7).padding(.vertical, 4).accessibilityHidden(true)
                HStack {
                    Text(hoursMinutesText(range.lowerBound))
                    Spacer()
                    Text(hoursMinutesText(range.lowerBound + span / 2))
                    Spacer()
                    Text(hoursMinutesText(range.upperBound))
                }.font(.caption)
            } else {
                Text(hoursMinutesRangeText(range)).bold()
            }
            Text(decision.explanation).foregroundStyle(HomeColor.muted)
        }
        .padding(13)
        .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 16))
    }

    private func napCountText(_ range: ClosedRange<Int>) -> String {
        if range.lowerBound == range.upperBound {
            let n = range.lowerBound
            return "\(n) nap\(n == 1 ? "" : "s") per day"
        }
        return "\(range.lowerBound) – \(range.upperBound) naps per day"
    }

    private func hoursMinutesRangeText(_ range: ClosedRange<Int>) -> String {
        "\(hoursMinutesText(range.lowerBound)) – \(hoursMinutesText(range.upperBound))"
    }

    private func hoursMinutesText(_ minutes: Int) -> String {
        let h = minutes / 60
        let m = minutes % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    private func bedtimeRangeText(_ range: ClosedRange<Int>) -> String {
        "\(range.lowerBound):00 – \(range.upperBound):00"
    }

    private enum ActionStatus {
        case upcoming
        case readyNow
        case completed
    }

    private var displayedBabyName: String {
        let trimmed = babyName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? (orchestrator.snapshot?.babyName ?? "Baby") : trimmed
    }

    private var overallConfidence: Int? {
        guard let snapshot = orchestrator.snapshot else { return nil }
        let confidence = snapshot.nextSleepKind == .bedtime ? snapshot.night.confidence : snapshot.daytime.confidence
        return confidence.map { max(0, min(100, $0)) }
    }

    private var trackedDays: Int {
        orchestrator.snapshot?.dataQualityReport.trackedDays ?? 0
    }

    private var coachTipText: String {
        if orchestrator.snapshot?.hasCurrentSleep == true {
            return "Record the observed end when your baby wakes."
        }
        if let llmMessage = orchestrator.currentCoaching?.coachMessage, !llmMessage.isEmpty {
            return llmMessage
        }
        if let review = orchestrator.snapshot?.adaptivePlan { return review.explanation }
        if orchestrator.isLLMLoading {
            return "Reviewing \(displayedBabyName)'s recorded sleep…"
        }
        return orchestrator.snapshot?.insights.coachTip
            ?? "Record an actual wake or sleep end to use it as a planning reference."
    }

    private var napWindowText: String {
        guard let daytime = orchestrator.snapshot?.daytime else { return "Unavailable" }
        if let start = daytime.windowStart, let end = daytime.windowEnd {
            return "\(time(start)) – \(time(end))"
        }
        if let range = daytime.generalWakeWindow {
            return "\(range.lowerBound)–\(range.upperBound) min awake"
        }
        return "Unavailable"
    }

    private var bedtimeWindowText: String {
        guard let night = orchestrator.snapshot?.night else { return "Unavailable" }
        if let start = night.optimalBedtimeStart, let end = night.optimalBedtimeEnd {
            return "\(time(start)) – \(time(end))"
        }
        if let start = night.optimalBedtimeStart { return time(start) }
        if let range = night.generalBedtimeHours {
            return "\(range.lowerBound):00–\(range.upperBound):00 local"
        }
        return "Unavailable"
    }

    private func time(_ date: Date?) -> String {
        guard let date else { return "Unavailable" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = orchestrator.snapshot?.evaluationCalendar.timeZone ?? .current
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private func refresh() {
        orchestrator.generate(confirmation: sleepConfirmation)
    }
}

/// Presentation only. Never creates a new recommendation or promotes a routine to an observation.
struct CoachDecision {
    let source: SleepPlanningSource
    let limitation: SleepPlanningUnavailable?
    let bedtime: Bool
    let age: Int
    let range: ClosedRange<Int>
    let target: Date?
    let start: Date?
    let label: String
    let intro: String
    let minutes: Int?
    let detail: String
    let explanation: String

    init(_ snapshot: OrchestratedSnapshot) {
        let night = snapshot.nextSleepKind == .bedtime
        let prediction = night ? snapshot.night.recommendation : snapshot.daytime.recommendation
        let origin = snapshot.hasCurrentSleep ? SleepPlanningSource.currentActivity
            : (night ? snapshot.night.source : snapshot.daytime.source)
        let profile = DefaultAgeBasedSleepProfileProvider().profile(forAgeMonths: snapshot.ageMonths)
        let bounds = night ? profile.eveningWakeWindow : profile.wakeWindowRange
        let destination = snapshot.hasCurrentSleep ? nil : prediction.value
        source = origin
        limitation = snapshot.hasCurrentSleep ? nil : prediction.limitation
        bedtime = night
        age = snapshot.ageMonths
        range = bounds
        target = destination

        let anchor = origin == .recordedEstimate || origin == .recorded ? snapshot.sleepAssessment?.anchor : nil
        start = anchor?.date
        if case .napEnd = anchor {
            label = "Last nap ended"
            intro = "You recorded the last nap ending at"
        } else {
            label = "Morning wake"
            intro = "You recorded a morning wake at"
        }
        let elapsed = anchor.flatMap { observation in
            destination.map { Int(($0.timeIntervalSince(observation.date) / 60).rounded()) }
        }
        minutes = elapsed.flatMap { $0 >= 0 ? $0 : nil }
        if night {
            let complete = snapshot.recordedDaytime.comparableMinutes != nil
            detail = complete
                ? "I used the last nap end and checked the recorded daytime total. Less daytime sleep can move the start of bedtime earlier."
                : "I used the last nap end. The daytime total is incomplete, so it didn’t move bedtime earlier."
            if elapsed == bounds.lowerBound {
                explanation = "I use the start of the evening range to show when bedtime can begin."
            } else if complete, let elapsed, elapsed < bounds.lowerBound {
                explanation = "The bedtime window starts earlier than usual to account for less daytime sleep."
            } else {
                explanation = "The plan uses the evening window with a check that bedtime falls within a plausible time of day."
            }
        } else {
            detail = "The recorded time sets the starting point. The awake time comes from the age range, without averaging previous days."
            explanation = "I use the middle of this age range as a starting point for the next nap."
        }
    }

    var fallback: String {
        switch source {
        case .currentActivity, .activityEstimate:
            return "Your baby is still sleeping. Record when this sleep ends so I can plan the next sleep."
        case .routine:
            return bedtime ? "I used your saved usual bedtime because there’s no confirmed last nap end."
                : "I used your saved wake time and the middle of the age range because there’s no confirmed wake or nap end."
        case .ageGuidance:
            return "I only have general age guidance. Record a wake or sleep end to get a time based on your baby’s day."
        case .recorded, .recordedEstimate:
            return "The recorded sleep timing needs review before I can show the calculation."
        }
    }
}
