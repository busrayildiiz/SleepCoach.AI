import SwiftUI

struct InsightsView: View {
    @Environment(\.isTabActive) private var isTabActive
    @Binding var sleepConfirmation: StillSleepingConfirmation?

    private enum CoachTab: String, CaseIterable {
        case overview = "Coach"
        case predictions = "Reasoning"
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var openQuestion: Int? = 0
    @State private var selectedTab: CoachTab = .overview
    @State private var manualActionOverrides: [String: Bool] = [:]
    @StateObject private var orchestrator = SleepCoachOrchestrator.shared

    @SecureStorage("babyName") private var babyName: String = "Baby"

    var body: some View {
        let currentDecision = orchestrator.snapshot.map {
            CoachDecision($0, rule: orchestrator.planExplanation?.timing.rule)
        }
        return ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {
                headerSection
                tabPicker
                if let snapshot = orchestrator.snapshot, let decision = currentDecision {
                    if selectedTab == .overview {
                        coachHeroCard(decision, snapshot)
                        timingCard(decision, snapshot)
                        if actionTargetTime != nil, !hasPassed(decision, snapshot), decision.focus != .review,
                           decision.source != .routine {
                            takeActionCard
                        }
                        aiCoachNoteCard
                        if let explanation = orchestrator.planExplanation {
                            PlanExplanationDisclosure(plan: explanation)
                                .padding(15).modifier(HomeCardSurface())
                        }
                        if !snapshot.hasCurrentSleep { watchForSignsCard }
                        sleepDaySummary
                        observedSleepCard
                        LearningProgressEntry()
                    } else {
                        reasoningCard(decision)
                        questionsCard(decision)
                    }
                } else {
                    notice("Your plan isn’t available yet.")
                }
            }
            .onChange(of: actionTargetTime) { _ in manualActionOverrides.removeAll() }
            .onChange(of: currentDecision?.focus) { _ in openQuestion = 0 }
            .padding(.horizontal, 13)
            .padding(.top, 18)
            .padding(.bottom, 112)
            .accessibilityElement(children: .contain)
            .accessibilityHidden(!isTabActive)
        }
        .accessibilityIdentifier("coach.scroll")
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
        adaptiveRow {
            Text("AI Coach").font(.title.bold()).accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            if orchestrator.snapshot != nil {
                Label(lastUpdatedText, systemImage: "clock")
                    .font(.caption).foregroundStyle(HomeColor.muted)
            }
        }
        .padding(.horizontal, 6)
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
                    .frame(maxWidth: .infinity, minHeight: 44)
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

    private func sky(leading: Bool) -> some View {
        let dark = scheme == .dark
        return ZStack {
            LinearGradient(colors: [HomeColor.ribbon.opacity(dark ? 0.26 : 0.18), .clear],
                           startPoint: .topTrailing, endPoint: .bottom)
            EllipticalGradient(colors: [Color.orange.opacity(dark ? 0.33 : 0.38), .clear],
                               center: UnitPoint(x: leading ? 0.12 : 0.5, y: 0.25),
                               startRadiusFraction: 0, endRadiusFraction: 0.54)
            GeometryReader { geometry in
                ForEach([0.03, 0.12, 0.88, 0.98], id: \.self) { x in
                    Circle().fill(LinearGradient(colors: [.white.opacity(dark ? 0.08 : 0.48), .clear],
                                                 startPoint: .top, endPoint: .bottom))
                        .frame(width: 76, height: 76)
                        .position(x: geometry.size.width * CGFloat(x), y: x > 0.05 && x < 0.95 ? 106 : 88)
                }
                ForEach([0.32, 0.68, 0.76], id: \.self) { x in
                    Image(systemName: "sparkle").font(.system(size: x == 0.68 ? 9 : 6))
                        .foregroundStyle(dark ? Color.white : HomeColor.warm).opacity(0.7)
                        .position(x: geometry.size.width * CGFloat(x), y: x == 0.68 ? 56 : 29)
                }
            }
        }
        .frame(height: 150).clipped().accessibilityHidden(true).allowsHitTesting(false)
    }

    private func hasPassed(_ decision: CoachDecision, _ snapshot: OrchestratedSnapshot) -> Bool {
        (decision.windowEnd ?? decision.target).map { $0 < snapshot.generatedAt } ?? false
    }

    private func coachHeroCard(_ decision: CoachDecision, _ snapshot: OrchestratedSnapshot) -> some View {
        let live = snapshot.hasCurrentSleep
        let passed = decision.source == .recordedEstimate && hasPassed(decision, snapshot)
        return VStack(spacing: 8) {
            ZStack(alignment: .top) {
                HomeArt.coach.image(size: 104).padding(.top, typeSize.isAccessibilitySize ? 50 : 0)
                HStack {
                    Text(decision.badge).font(.caption.bold())
                        .foregroundStyle(live ? HomeColor.live : HomeColor.warm)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(live ? HomeColor.liveBackground : HomeColor.coach, in: Capsule())
                    Spacer()
                    Button { orchestrator.refreshLLM() } label: {
                        Group {
                            if orchestrator.isLLMLoading { ProgressView() }
                            else { Image(systemName: "arrow.clockwise") }
                        }
                        .frame(width: 34, height: 34).background(HomeColor.card.opacity(0.68), in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .disabled(orchestrator.isLLMLoading)
                    .accessibilityLabel("Refresh coach note")
                }
                .padding(.horizontal, 12)
            }
            .padding(.top, 12)
            Text(passed ? "Review the last estimate" : decision.headline)
                .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("coach.decision")
                .padding(.horizontal, 16)
            Text(passed ? "That window has passed. If your baby slept, log the sleep to update the plan." : decision.action)
                .font(.subheadline).lineSpacing(3).padding(.horizontal, 24)
            Button { selectedTab = .predictions } label: {
                HStack {
                    Text(decision.why)
                    Image(systemName: "chevron.right").font(.caption).accessibilityHidden(true)
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18).frame(minHeight: 44)
                .background(HomeColor.inset, in: Capsule())
            }
            .accessibilityIdentifier("coach.why")
        }
        .multilineTextAlignment(.center)
        .padding(.bottom, 12)
        .background(alignment: .top) { sky(leading: false) }
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .modifier(HomeCardSurface())
    }

    private func timingCard(_ decision: CoachDecision, _ snapshot: OrchestratedSnapshot) -> some View {
        let active = snapshot.sleepAssessment?.active
        let night = snapshot.currentSleepKind == .nightSleep
        let routine = decision.source == .routine
        return VStack(spacing: 9) {
            adaptiveRow {
                HStack(spacing: 7) {
                    (decision.bedtime ? HomeArt.bedtime : HomeArt.nap).image(size: 34)
                    if active != nil {
                        Text(night ? "Sleeping tonight" : "Sleeping now")
                            .accessibilityIdentifier("coach.currentSleep")
                    } else {
                        Text(routine ? "Routine estimate" : (decision.bedtime ? "Bedtime" : "Next nap"))
                    }
                }
                .font(.subheadline.bold()).foregroundStyle(HomeColor.accent)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let active {
                    Text(active.elapsed.map(TimeFormat.minutes) ?? "In progress")
                        .font(.title3.bold()).monospacedDigit()
                        .accessibilityIdentifier("coach.elapsed")
                } else {
                    Text(decision.target.map { time($0) } ?? "Pending")
                        .font(.title3.bold()).monospacedDigit()
                        .accessibilityIdentifier("coach.nextSleep")
                }
            }
            if let active {
                if active.elapsed != nil {
                    timeBand("Started · " + time(active.record.date), "As of · " + time(snapshot.generatedAt), fraction: 1)
                } else {
                    notice("Record the end when your baby wakes.")
                }
            } else if let start = decision.windowStart, let end = decision.windowEnd,
                      let target = decision.target, end > start, (start...end).contains(target) {
                timeBand(time(start), time(end), fraction: CGFloat(target.timeIntervalSince(start) / end.timeIntervalSince(start)))
            }
            if let limitation = decision.limitation, limitation != .incomplete {
                notice(limitation.rawValue)
            }
            if let confidence = overallConfidence, active == nil, decision.target != nil {
                Text("Confidence · \(confidence)%").font(.caption)
            }
        }
        .padding(16).modifier(HomeCardSurface())
    }

    private func timeBand(_ start: String, _ end: String, fraction: CGFloat) -> some View {
        VStack(spacing: 9) {
            adaptiveRow {
                Text(start).frame(maxWidth: .infinity, alignment: .leading)
                Text(end).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.footnote).foregroundStyle(HomeColor.muted).monospacedDigit()
            GeometryReader { proxy in
                Capsule().fill(LinearGradient(colors: [HomeColor.track, HomeColor.ribbon, HomeColor.track],
                                              startPoint: .leading, endPoint: .trailing))
                    .frame(height: 8)
                    .overlay(alignment: .leading) {
                        Circle().fill(HomeColor.accent).frame(width: 14, height: 14)
                            .overlay(Circle().stroke(HomeColor.card, lineWidth: 2))
                            .offset(x: max(0, proxy.size.width - 14) * fraction)
                    }
            }
            .frame(height: 8).padding(.vertical, 3).accessibilityHidden(true)
        }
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
            Text("\(actionItems.filter { actionStatus($0) == .completed }.count) of \(actionItems.count) completed").font(.caption.bold()).foregroundStyle(HomeColor.warm)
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
            adaptiveRow {
                Image(systemName: item.icon).foregroundStyle(item.iconColor)
                    .frame(width: 35, height: 35).background(item.iconBackground, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).fontWeight(.semibold).strikethrough(done)
                    Text(item.subtitle).font(.caption).foregroundStyle(HomeColor.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let target = actionTargetTime {
                    Text(time(target.addingMinutes(-item.offsetMinutesBeforeTarget)))
                        .font(.caption).monospacedDigit().foregroundStyle(HomeColor.muted)
                }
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
            Text("Look for your baby’s usual sleepy cues as you wind down.")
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
        card("AI COACH NOTE", "CoachSunListening") {
            Text(coachTipText).lineSpacing(3)
            if let note = orchestrator.localPlan?.checkInNote {
                Divider()
                Text("From today’s check-in").font(.caption.bold()).foregroundStyle(HomeColor.accent)
                Text(note).font(.footnote).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("coach.plan.checkIn")
            }
        }
    }

    private var observedSleepCard: some View {
        let report = orchestrator.learning
        return card("WHAT I’VE OBSERVED · 14 DAYS", HomeArt.plan.rawValue) {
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
        isBedtimeAction ? "GET READY FOR BED" : "GET READY FOR A NAP"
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
                subtitle: "Dim the lights before sleep",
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
                subtitle: "Follow your usual feeding routine",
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
                subtitle: "Start the usual nap routine",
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

    private func reasoningCard(_ decision: CoachDecision) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                HomeArt.coach.image(size: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text(decision.badge.uppercased()).font(.caption.bold()).tracking(1)
                        .foregroundStyle(HomeColor.accent)
                    Text(decision.why).font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("coach.reasoning.title")
                }
            }
            ForEach(decision.reasons.indices, id: \.self) { index in
                let reason = decision.reasons[index]
                if index > 0 { Divider() }
                HStack(alignment: .top, spacing: 11) {
                    symbol(reason.symbol, warm: !index.isMultiple(of: 2))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(reason.title).font(.subheadline.bold())
                        Text(reason.text).font(.subheadline).lineSpacing(3)
                            .accessibilityIdentifier(index == 0 ? "coach.reasoning.context" : "coach.reasoning.factor.\(index)")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(18)
        .background(alignment: .top) { sky(leading: true) }
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .modifier(HomeCardSurface())
    }

    private func symbol(_ name: String, warm: Bool) -> some View {
        Image(systemName: name)
            .font(.subheadline)
            .foregroundStyle(warm ? HomeColor.warm : HomeColor.accent)
            .frame(width: 34, height: 34)
            .background(warm ? HomeColor.coach : HomeColor.inset, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityHidden(true)
    }

    private func questionsCard(_ decision: CoachDecision) -> some View {
        let questions = decision.questions
        return VStack(alignment: .leading, spacing: 9) {
            Text("You might be wondering").font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(questions.indices, id: \.self) { index in
                let item = questions[index]
                let expanded = openQuestion == index
                if index > 0 { Divider() }
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                        openQuestion = expanded ? nil : index
                    }
                } label: {
                    HStack(spacing: 11) {
                        symbol(item.symbol, warm: !index.isMultiple(of: 2))
                        Text(item.title).font(.subheadline.weight(.medium))
                            .foregroundStyle(HomeColor.ink).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption.bold()).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("coach.question.\(index)")
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                if expanded {
                    Text(item.text).font(.subheadline).foregroundStyle(HomeColor.muted)
                        .lineSpacing(3).padding(.leading, typeSize.isAccessibilitySize ? 0 : 45)
                        .accessibilityIdentifier("coach.answer.\(index)")
                }
            }
        }
        .padding(18).modifier(HomeCardSurface())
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

    private var coachTipText: String {
        if orchestrator.snapshot?.hasCurrentSleep == true {
            return orchestrator.snapshot?.currentSleepKind == .nightSleep
                ? "When the day begins, log the morning wake to help plan the first nap."
                : "Once you log the wake-up, I can check whether there’s room for another nap before bedtime."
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

/// Reads the decision already made by the orchestrator. No inferred end becomes an observation.
struct CoachDecision {
    struct Explanation {
        let title: String
        let text: String
        let symbol: String

        init(_ title: String, _ text: String, _ symbol: String) {
            self.title = title
            self.text = text
            self.symbol = symbol
        }
    }

    enum Focus: Equatable {
        case napInProgress, nightInProgress, review, missingWake, missingNap
        case routineWake, routineBedtime, firstNap, nextNap, bedtime, earlierBedtime
    }

    let source: SleepPlanningSource
    let limitation: SleepPlanningUnavailable?
    let bedtime: Bool
    let range: ClosedRange<Int>
    let target: Date?
    let start: Date?
    let minutes: Int?
    let windowStart: Date?
    let windowEnd: Date?
    let focus: Focus
    let reasons: [Explanation]
    var detail: String { reasons.map(\.text).joined(separator: " ") }

    init(_ snapshot: OrchestratedSnapshot, rule: PlanExplanation.Rule? = nil) {
        let night = snapshot.nextSleepKind == .bedtime
        let prediction = night ? snapshot.night.recommendation : snapshot.daytime.recommendation
        let origin = snapshot.hasCurrentSleep ? SleepPlanningSource.currentActivity
            : (night ? snapshot.night.source : snapshot.daytime.source)
        let profile = DefaultAgeBasedSleepProfileProvider().profile(forAgeMonths: snapshot.ageMonths)
        let bounds = night ? profile.eveningWakeWindow : profile.wakeWindowRange
        let destination = snapshot.hasCurrentSleep ? nil : prediction.value
        let anchor = origin == .recordedEstimate || origin == .recorded ? snapshot.sleepAssessment?.anchor : nil
        source = origin
        limitation = snapshot.hasCurrentSleep ? nil : prediction.limitation
        bedtime = night
        range = bounds
        target = destination
        start = anchor?.date
        minutes = anchor.flatMap { observation in
            destination.map { Int(($0.timeIntervalSince(observation.date) / 60).rounded()) }
        }.flatMap { $0 >= 0 ? $0 : nil }
        windowStart = destination == nil ? nil : (night ? snapshot.night.optimalBedtimeStart : snapshot.daytime.windowStart)
        windowEnd = destination == nil ? nil : (night ? snapshot.night.optimalBedtimeEnd : snapshot.daytime.windowEnd)

        if let current = snapshot.currentSleepKind {
            if current == .nightSleep {
                focus = .nightInProgress
                reasons = [
                    .init("One night", "If your baby settles again, the awake stretch belongs to the same night.", "moon"),
                    .init("The start of the day", "A break doesn’t start the day. A morning wake can anchor the first nap.", "sunrise")
                ]
            } else {
                focus = .napInProgress
                reasons = [
                    .init("This nap is still open", "Your baby is still sleeping according to the record. I don’t have a wake-up yet.", "bed.double"),
                    .init("What comes next", "The next stretch of awake time starts when this nap ends.", "sun.max")
                ]
            }
            return
        }

        var evidence: [Explanation] = []
        if night {
            switch rule {
            case .cutoffReached:
                evidence.append(.init("Why bedtime", "The usual nap window has passed.", "moon"))
            case .lateEstimate:
                evidence.append(.init("Why bedtime", "Another nap would start at or after the usual nap cutoff.", "moon"))
            case .napLimit:
                evidence.append(.init("Why bedtime", "The recorded naps have reached the usual count for this age.", "moon"))
            default: break
            }
        }
        if origin == .routine {
            evidence.append(night
                ? .init("Your evening routine", "Without a confirmed nap end, I used your saved bedtime.", "clock")
                : .init("Your morning routine", "I used your saved wake time and the typical stretch of awake time for this age.", "clock"))
        }
        if case .conflicting = snapshot.sleepAssessment?.state {
            focus = .review
            evidence.append(.init("Conflicting records", "The latest observations disagree. I can’t use them as a starting point.", "exclamationmark.circle"))
        } else if case .unconfirmed = snapshot.sleepAssessment?.state {
            focus = .review
            evidence.append(.init("An open record", "I need the observed end of the last sleep to know when awake time began.", "bed.double"))
        } else if origin == .routine {
            focus = night ? .routineBedtime : .routineWake
            evidence.append(.init("What’s missing", "A saved routine is a guide. It doesn’t confirm what happened today.", "pencil"))
        } else if destination == nil || anchor == nil {
            focus = night ? .missingNap : .missingWake
            evidence.append(night
                ? .init("No bedtime estimate", "I need a confirmed last nap end or a saved bedtime to suggest a time.", "bed.double")
                : .init("No starting point yet", "Age gives me a typical stretch of awake time. I need a wake-up or a nap end to know when it started.", "sunrise"))
        } else if night {
            evidence.append(.init("The last nap", "I used the last nap end and the typical evening wake window for this age.", "bed.double"))
            // Compare with the same calculator's unadjusted, clamped lower bound.
            // A missing subtotal or a clamp alone never explains an earlier bedtime.
            if let total = snapshot.recordedDaytime.comparableMinutes,
               total < profile.daytimeSleepRange.lowerBound, let start, let target,
               snapshot.night.daytimeSubtotalIsReliable,
               target < OvertiredCalculator(calendar: snapshot.evaluationCalendar)
                .bedtimeWindow(lastNapEndTime: start, totalDaytimeSleepMinutes: nil, ageMonths: snapshot.ageMonths,
                               now: snapshot.generatedAt, using: snapshot.evaluationCalendar).earliest {
                focus = .earlierBedtime
                evidence.append(.init("Less daytime sleep", "The confirmed total fell below the usual range for this age, bringing bedtime forward.", "sun.max"))
            } else {
                focus = .bedtime
                if snapshot.recordedDaytime.isIncomplete {
                    evidence.append(.init("Daytime sleep", "The total is incomplete, so I didn’t use it to bring bedtime forward.", "pencil"))
                }
            }
        } else {
            if case .napEnd = anchor {
                focus = .nextNap
                evidence.append(.init("When your baby woke", "I started counting from the end of the last recorded nap.", "sun.max"))
            } else {
                focus = .firstNap
                evidence.append(.init("The start of the day", "I counted awake time from the recorded morning wake.", "sunrise"))
            }
            if snapshot.daytime.mode == .ageBaseline {
                evidence.append(.init("Your baby’s age", "I used the middle of the typical awake range for this age, without averaging past days.", "book"))
            }
        }
        reasons = evidence
    }

    var badge: String {
        switch focus {
        case .napInProgress: return "Live"
        case .nightInProgress: return "Night sleep"
        case .review: return "Check records"
        case .missingWake: return "Wake needed"
        case .missingNap: return "Bedtime pending"
        case .routineWake, .routineBedtime: return "Routine"
        case .firstNap: return "First nap"
        case .nextNap: return "Next nap"
        case .bedtime, .earlierBedtime: return "Bedtime"
        }
    }

    var headline: String {
        switch focus {
        case .napInProgress: return "Wait for your baby to wake"
        case .nightInProgress: return "Use Add Break for night wakes"
        case .review: return "Check the latest sleep in History"
        case .missingWake: return "Log the morning wake"
        case .missingNap: return "Check today’s nap records"
        case .routineWake: return "Confirm the morning wake"
        case .routineBedtime: return "Follow your usual bedtime routine"
        case .firstNap: return "Plan for the first nap"
        case .nextNap: return "Get ready for the next nap"
        case .bedtime: return "Plan for bedtime"
        case .earlierBedtime: return "Start the bedtime routine earlier"
        }
    }

    var action: String {
        switch focus {
        case .napInProgress: return "When your baby wakes, record the end of this nap on Home."
        case .nightInProgress: return "If your baby goes back to sleep, log the awake stretch without ending the night."
        case .review: return "Confirm when sleep ended or correct any conflicting entries before relying on an estimate."
        case .missingWake, .routineWake: return "On Home, enter when your baby woke for the day. If a nap has already ended, you can log it instead."
        case .missingNap, .routineBedtime: return "If your baby napped today, record when the last nap ended to update the plan."
        case .firstNap, .nextNap: return "Watch for sleepy cues as the window approaches. Try a quiet story to wind down."
        case .bedtime, .earlierBedtime: return "Dim the lights and keep play quiet as bedtime approaches."
        }
    }

    var why: String {
        switch focus {
        case .napInProgress: return "Why wait?"
        case .nightInProgress: return "Why a break?"
        case .review: return "What needs checking?"
        case .missingWake, .missingNap: return "Why no estimate yet?"
        case .routineWake, .routineBedtime: return "Why use the routine?"
        case .firstNap, .nextNap: return "Why this nap?"
        case .bedtime: return "Why bedtime next?"
        case .earlierBedtime: return "Why an earlier bedtime?"
        }
    }

    // Small, local follow-ups about recording and plan inputs. The draft Q&A library stays out of the app.
    var questions: [Explanation] {
        let morning = Explanation("Which wake-up should I log?", "Use the wake-up that started the day. If your baby went back to sleep during the night, log that stretch as a break.", "sunrise")
        let corrected = Explanation("Can I fix an entry?", "Open the day in History and edit the record to reflect what you observed.", "pencil")
        let missed = Explanation("What if I missed a nap?", "Add the nap in History using the times you observed. A missing record alone doesn’t mean your baby slept less.", "bed.double")
        switch focus {
        case .nightInProgress: return [morning, corrected]
        case .napInProgress:
            return [.init("What if I forgot to end the nap?", "Record when your baby actually woke, even if you’re entering it later.", "clock"), corrected]
        case .review: return [corrected, missed]
        case .missingWake, .routineWake: return [morning, missed]
        case .firstNap, .nextNap:
            return [.init("Does the nap have to start on time?", "The window is an estimate. Your baby’s cues can guide when to start winding down.", "eye"), missed]
        case .missingNap, .routineBedtime, .bedtime, .earlierBedtime: return [missed, corrected]
        }
    }
}
