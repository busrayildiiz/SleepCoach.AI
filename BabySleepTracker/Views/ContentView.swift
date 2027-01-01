import SwiftUI

private struct TabActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var isTabActive: Bool {
        get { self[TabActiveKey.self] }
        set { self[TabActiveKey.self] = newValue }
    }
}

struct ContentView: View {
    @Binding var wakeTimer: HomeWakeTimer?
    @Binding var homeTourStep: HomeTourStep?

    @State private var selectedTab: Tab = .home
    @State private var coachIsListening = false
    @State private var showAddSheet = false
    @State private var sleepConfirmation: StillSleepingConfirmation?
    @State private var homePlanUpdate: HomePlanUpdate?
    @State private var refreshRequest: UUID?
    @Environment(\.scenePhase) private var scenePhase

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Tab {
        case home, history, insights, settings
    }

    var body: some View {
        VStack(spacing: 0) {
            // Keep all four tabs mounted. Presented screens own their navigation stacks.
            ZStack {
                tabContent(SleepListView(sleepConfirmation: $sleepConfirmation, update: $homePlanUpdate,
                                         refreshRequest: refreshRequest, wakeTimer: $wakeTimer), for: .home)
                tabContent(HistoryView(confirmation: sleepConfirmation), for: .history)
                tabContent(InsightsView(sleepConfirmation: $sleepConfirmation), for: .insights)
                tabContent(SettingsView(), for: .settings)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            customTabBar
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .modifier(HomeTourPresenter(step: $homeTourStep))
        .homePlanUpdate(selectedTab == .home && homePlanUpdate?.surface == .home ? homePlanUpdate : nil,
                        onDismiss: { homePlanUpdate = nil }, onRetry: { refreshRequest = UUID() })
        .environment(\.coachIsListening, $coachIsListening)
        .onReceive(NotificationCenter.default.publisher(for: .sleepStillSleepingConfirmed)) { event in
            if let confirmation = event.userInfo?["confirmation"] as? StillSleepingConfirmation {
                sleepConfirmation = confirmation
                SleepCoachOrchestrator.shared.generate(confirmation: confirmation, requestCoaching: false)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .settlingAttemptsChanged)) { _ in
            SleepCoachOrchestrator.shared.generate(confirmation: sleepConfirmation, requestCoaching: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .dailyCheckInDidChange)) { _ in
            SleepCoachOrchestrator.shared.generate(confirmation: sleepConfirmation, requestCoaching: false)
        }
        .onChange(of: selectedTab) { tab in
            if tab == .insights {
                coachIsListening = true
                SleepCoachOrchestrator.shared.generate(confirmation: sleepConfirmation, requestCoaching: false)
            }
        }
        .task(id: scenePhase) { @MainActor in
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                SleepCoachOrchestrator.shared.generate(confirmation: sleepConfirmation, requestCoaching: false)
            }
        }
        .fullScreenCover(isPresented: $showAddSheet) {
            AddRecordView(
                defaultDate: Date(),
                vm: AddRecordViewModel(),
                onSave: { newRecord in
                    saveRecordFromTabBar(newRecord)
                }
            )
        }
    }

    private func tabContent<Content: View>(_ content: Content, for tab: Tab) -> some View {
        let isSelected = selectedTab == tab
        return content
            .environment(\.isTabActive, isSelected)
            .opacity(isSelected ? 1 : 0)
            .allowsHitTesting(isSelected)
            .accessibilityHidden(!isSelected)
            .zIndex(isSelected ? 1 : 0)
    }

    private func saveRecordFromTabBar(_ newRecord: SleepRecord) -> Bool {
        SleepRecordPersistence().saveRecording(newRecord)
    }

    // MARK: - Custom Tab Bar

    private var customTabBar: some View {
        HStack(alignment: .top, spacing: 4) {
            tabItem("Home", tab: .home)
            tabItem("History", tab: .history)
            Button { showAddSheet = true } label: {
                tabLabel("Add", tab: nil)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add Sleep")
            .accessibilityIdentifier("recording.addSleep")
            tabItem("AI Coach", tab: .insights).homeTourTarget(.tab)
            tabItem("Settings", tab: .settings)
        }
        .padding(5)
        .background(HomeColor.nav, in: RoundedRectangle(cornerRadius: 24))
        .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(HomeColor.line).allowsHitTesting(false) }
        .padding(.horizontal, 13)
        .padding(.vertical, 4)
        .background(HomeColor.stage.ignoresSafeArea(edges: .bottom))
    }

    private func tabItem(_ label: LocalizedStringKey, tab: Tab) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) { selectedTab = tab }
        } label: {
            tabLabel(label, tab: tab)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(tab == selectedTab ? .isSelected : [])
    }

    // The middle button starts an action, so it never becomes a selected tab.
    private func tabLabel(_ label: LocalizedStringKey, tab: Tab?) -> some View {
        let selected = tab == selectedTab
        return VStack(spacing: 1) {
            NavigationGlyph(tab: tab, selected: selected)
                .frame(width: tab == nil ? 34 : 26, height: tab == nil ? 34 : 26)
                .frame(height: 34)
                .accessibilityHidden(true)
            Text(label)
                .homeFont(11, weight: selected ? .bold : .medium, relativeTo: .caption)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(selected ? HomeColor.accent : HomeColor.muted)
        .frame(maxWidth: .infinity, minHeight: 54)
        .background(selected ? HomeColor.inset : .clear, in: RoundedRectangle(cornerRadius: 16))
        .contentShape(Rectangle())
    }

}

// The approved outline set uses a 100 × 100 grid. Keep these vectors tintable in either theme.
private struct NavigationGlyph: View {
    let tab: ContentView.Tab?
    let selected: Bool

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 100, y: size.height / 100)
            let ink = GraphicsContext.Shading.color(selected ? HomeColor.accent : HomeColor.muted)
            var stroke = StrokeStyle(lineWidth: selected ? 8.7 : 7.5, lineCap: .round, lineJoin: .round)
            var path = Path()
            switch tab {
            case .home:
                path.move(to: CGPoint(x: 11, y: 43))
                path.addLine(to: CGPoint(x: 41, y: 16))
                path.addQuadCurve(to: CGPoint(x: 59, y: 16), control: CGPoint(x: 50, y: 8))
                path.addLine(to: CGPoint(x: 89, y: 43))
                path.move(to: CGPoint(x: 19, y: 37))
                path.addLine(to: CGPoint(x: 19, y: 74))
                path.addQuadCurve(to: CGPoint(x: 32, y: 87), control: CGPoint(x: 19, y: 87))
                path.addLine(to: CGPoint(x: 39, y: 87))
                path.addLine(to: CGPoint(x: 39, y: 66))
                path.addCurve(to: CGPoint(x: 61, y: 66), control1: CGPoint(x: 39, y: 52), control2: CGPoint(x: 61, y: 52))
                path.addLine(to: CGPoint(x: 61, y: 87))
                path.addLine(to: CGPoint(x: 68, y: 87))
                path.addQuadCurve(to: CGPoint(x: 81, y: 74), control: CGPoint(x: 81, y: 87))
                path.addLine(to: CGPoint(x: 81, y: 37))
                context.stroke(path, with: ink, style: stroke)
            case .history:
                path.addEllipse(in: CGRect(x: 11.5, y: 11.5, width: 77, height: 77))
                path.move(to: CGPoint(x: 50, y: 27))
                path.addLine(to: CGPoint(x: 50, y: 51))
                path.addLine(to: CGPoint(x: 66, y: 61))
                context.stroke(path, with: ink, style: stroke)
            case .insights:
                let stars: [(CGFloat, CGFloat, CGFloat)] = [(41, 57, 0.72), (78, 21, 0.32), (83, 78, 0.20)]
                for (x, y, scale) in stars {
                    let transform = CGAffineTransform(translationX: x, y: y).scaledBy(x: scale, y: scale)
                    context.fill(Self.star.applying(transform), with: ink)
                }
            case .settings:
                stroke.lineWidth = 7.3
                context.stroke(Self.gear, with: ink, style: stroke)
            case nil:
                let shape = Path(roundedRect: CGRect(x: 4, y: 4, width: 92, height: 92), cornerRadius: 29)
                context.fill(shape, with: .color(HomeColor.primary))
                path.move(to: CGPoint(x: 28, y: 50))
                path.addLine(to: CGPoint(x: 72, y: 50))
                path.move(to: CGPoint(x: 50, y: 28))
                path.addLine(to: CGPoint(x: 50, y: 72))
                stroke.lineWidth = 7.8
                context.stroke(path, with: .color(HomeColor.primaryInk), style: stroke)
            }
        }
    }

    private static let star = Path { path in
        path.move(to: CGPoint(x: -6, y: -44))
        for turn in 0..<4 {
            let spin = CGAffineTransform(rotationAngle: CGFloat(turn) * .pi / 2)
            path.addCurve(to: CGPoint(x: 6, y: -44).applying(spin),
                          control1: CGPoint(x: -4, y: -51).applying(spin),
                          control2: CGPoint(x: 4, y: -51).applying(spin))
            path.addCurve(to: CGPoint(x: 44, y: -6).applying(spin),
                          control1: CGPoint(x: 12, y: -18).applying(spin),
                          control2: CGPoint(x: 18, y: -12).applying(spin))
        }
        path.closeSubpath()
    }

    private static let gear = Path { path in
        // Six equal teeth around the center of the mark.
        let tooth: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (42.07, 8.76, 45.04, 7.79), (50, 6.8, 54.96, 7.79), (57.93, 8.76, 58.14, 14.93),
            (57.93, 17.18, 60.32, 18.44), (66.01, 22.29, 72.09, 25.22), (74.2, 26.4, 76.3, 25.41)
        ]
        path.move(to: CGPoint(x: 41.86, y: 14.93))
        for index in 0..<6 {
            let spin = CGAffineTransform(translationX: 50, y: 50)
                .rotated(by: CGFloat(index) * .pi / 3).translatedBy(x: -50, y: -50)
            for (cx, cy, x, y) in tooth {
                path.addQuadCurve(to: CGPoint(x: x, y: y).applying(spin),
                                  control: CGPoint(x: cx, y: cy).applying(spin))
            }
        }
        path.closeSubpath()
        path.addEllipse(in: CGRect(x: 35.6, y: 35.6, width: 28.8, height: 28.8))
    }
}

// MARK: - Placeholders

struct HistoryPlaceholderView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 48))
                    .foregroundStyle(.orange.opacity(0.5))
                Text("History").font(.title2.weight(.bold))
                Text("Coming soon").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct InsightsPlaceholderView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.system(size: 48))
                    .foregroundStyle(.orange.opacity(0.5))
                Text("Insights").font(.title2.weight(.bold))
                Text("Coming soon").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Insights")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct SettingsPlaceholderView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(.orange.opacity(0.5))
                Text("Settings").font(.title2.weight(.bold))
                Text("Coming soon").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
