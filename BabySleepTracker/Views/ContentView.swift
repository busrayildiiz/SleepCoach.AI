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

    @State private var selectedTab: Tab = .home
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
                                         refreshRequest: refreshRequest), for: .home)
                tabContent(HistoryView(confirmation: sleepConfirmation), for: .history)
                tabContent(InsightsView(sleepConfirmation: $sleepConfirmation), for: .insights)
                tabContent(SettingsView(), for: .settings)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            customTabBar
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .homePlanUpdate(selectedTab == .home && homePlanUpdate?.surface == .home ? homePlanUpdate : nil,
                        onDismiss: { homePlanUpdate = nil }, onRetry: { refreshRequest = UUID() })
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
            tabItem(icon: "house", label: "Home", tab: .home)
            tabItem(icon: "clock", label: "History", tab: .history)

            Button {
                showAddSheet = true
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "plus")
                        .homeFont(17, weight: .semibold, relativeTo: .body)
                        .frame(width: 36, height: 36)
                        .foregroundStyle(HomeColor.primaryInk)
                        .background(HomeColor.primary, in: RoundedRectangle(cornerRadius: 13))
                        .accessibilityHidden(true)
                    Text("Add")
                        .homeFont(11, relativeTo: .caption)
                        .foregroundStyle(HomeColor.muted)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add Sleep")
            .accessibilityIdentifier("recording.addSleep")

            tabItem(icon: "sparkles", label: "AI Coach", tab: .insights)
            tabItem(icon: "slider.horizontal.3", label: "Settings", tab: .settings)
        }
        .padding(5)
        .background(HomeColor.nav, in: RoundedRectangle(cornerRadius: 24))
        .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(HomeColor.line).allowsHitTesting(false) }
        .padding(.horizontal, 13)
        .padding(.vertical, 4)
        .background(HomeColor.stage.ignoresSafeArea(edges: .bottom))
    }

    private func tabItem(icon: String, label: LocalizedStringKey, tab: Tab) -> some View {
        let isSelected = selectedTab == tab
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) { selectedTab = tab }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .homeFont(16, weight: isSelected ? .semibold : .regular, relativeTo: .body)
                    .accessibilityHidden(true)
                Text(label)
                    .homeFont(11, weight: isSelected ? .semibold : .regular, relativeTo: .caption)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(isSelected ? HomeColor.accent : HomeColor.muted)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(isSelected ? HomeColor.inset : .clear, in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
