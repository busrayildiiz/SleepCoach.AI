import SwiftUI

/// A successful local signup hands this request to the first Home presentation.
/// Never infer "new profile" from an empty day, a relaunch or a restored backup.
@MainActor
enum HomeTourLaunch {
    #if DEBUG && targetEnvironment(simulator)
    private static var pending = TodayPlanUITestFixture.enabled &&
        ProcessInfo.processInfo.environment["HOME_TOUR_NEW_PROFILE"] == "1"
    #else
    private static var pending = false
    #endif

    static func requestForNewProfile() { pending = true }

    static func takeRequest() -> Bool {
        defer { pending = false }
        return pending && isEmptyProfile
    }

    static var isEmptyProfile: Bool {
        let evidence = TrustedObservationAdapter(defaults: SecureDataStore.shared).snapshot()
        return evidence.storageIsReadable && evidence.sleeps.isEmpty && evidence.wakes.isEmpty && evidence.daytime.isEmpty
    }
}

enum HomeTourStep: Int, Hashable, CaseIterable {
    case wake = 1, nap, coach, tab

    var title: String {
        switch self {
        case .wake: return "Morning wake"
        case .nap: return "Add a nap"
        case .coach: return "Coach guidance"
        case .tab: return "AI Coach"
        }
    }

    var guidance: String {
        switch self {
        case .wake: return "Start with the time your baby woke up today. It helps plan the first nap."
        case .nap: return "Start a nap when your baby falls asleep. End it when they wake up."
        case .coach: return "After you log a sleep, look here for guidance about that sleep."
        case .tab: return "See your sleep plan here and learn why the suggested times may change."
        }
    }
}

private struct TourStepKey: EnvironmentKey {
    static let defaultValue: HomeTourStep? = nil
}

private struct TourCoachKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var homeTourStep: HomeTourStep? {
        get { self[TourStepKey.self] }
        set { self[TourStepKey.self] = newValue }
    }

    var homeTourCoachAwake: Bool {
        get { self[TourCoachKey.self] }
        set { self[TourCoachKey.self] = newValue }
    }
}

private struct TourTargets: PreferenceKey {
    static let defaultValue: [HomeTourStep: Anchor<CGRect>] = [:]

    static func reduce(value: inout [HomeTourStep: Anchor<CGRect>], nextValue: () -> [HomeTourStep: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    func homeTourTarget(_ step: HomeTourStep) -> some View {
        anchorPreference(key: TourTargets.self, value: .bounds) { [step: $0] }.id(step)
    }
}

/// Present above both the scrolling dashboard and fixed navigation bar. No tour
/// tap goes through to a recording form, a coach request or the selected tab.
struct HomeTourPresenter: ViewModifier {
    @State private var step: HomeTourStep?
    @State private var explaining = false
    @State private var coachAwake = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .environment(\.homeTourStep, step)
            .environment(\.homeTourCoachAwake, coachAwake)
            .allowsHitTesting(step == nil)
            .accessibilityHidden(step != nil)
            .overlayPreferenceValue(TourTargets.self) { targets in
                if let step {
                    GeometryReader { proxy in
                        HomeTourGuide(step: step, explaining: explaining,
                                      target: targets[step].map { proxy[$0] },
                                      size: proxy.size, advance: advance, skip: { self.step = nil })
                    }
                }
            }
            .onAppear {
                if HomeTourLaunch.takeRequest() { step = .wake }
            }
            .onReceive(NotificationCenter.default.publisher(for: .secureDataStoreDidChange)
                .receive(on: RunLoop.main)) { _ in
                // A synced record arriving during the guide invalidates its empty-day controls.
                if step != nil && !HomeTourLaunch.isEmptyProfile { step = nil }
            }
    }

    private func advance() {
        guard let step else { return }
        if explaining {
            explaining = false
            self.step = HomeTourStep(rawValue: step.rawValue + 1)
        } else {
            explaining = true
            if step == .coach {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.4)) { coachAwake = true }
            }
        }
    }
}

private struct HomeTourGuide: View {
    let step: HomeTourStep
    let explaining: Bool
    let target: CGRect?
    let size: CGSize
    let advance: () -> Void
    let skip: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    @AccessibilityFocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            // The transparent hit area includes the clear opening around the target.
            Color.clear.contentShape(Rectangle()).onTapGesture(perform: advance).accessibilityHidden(true)
            if let target {
                let ring = target.insetBy(dx: -4, dy: -4)
                let gap: CGFloat = step == .wake || step == .nap ? 29 : 13
                let above = ring.minY - (step == .tab ? 10 : 58) - gap
                let below = size.height - ring.maxY - gap - 8
                let minimum: CGFloat = explaining ? (type >= .xxLarge ? 240 : 167) : 55
                let under = step != .tab && (below >= minimum || below >= above)
                spotlight(ring, under: under)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.32), value: step)
                callout(ring, under: under, gap: gap, space: max(under ? below : above, 52))
            }
            if step != .tab {
                Button("Skip tour", action: skip)
                    .homeFont(14.5, weight: .bold, relativeTo: .subheadline)
                    .foregroundStyle(HomeColor.accent)
                    .padding(.horizontal, 10)
                    .frame(minWidth: 82, minHeight: 44)
                    .background(HomeColor.stage.opacity(0.96), in: RoundedRectangle(cornerRadius: 14))
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home.tour.skip")
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.top, 8).padding(.trailing, 9)
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityAction(.escape, skip)
    }

    private func spotlight(_ frame: CGRect, under: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: step == .wake || step == .nap ? 28 : 19)
        return ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                HomeColor.scrim.opacity(0.36).ignoresSafeArea()
                shape.fill(.black)
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
                    .blendMode(.destinationOut)
            }.compositingGroup()
            shape.stroke(HomeColor.card, lineWidth: 3.5)
                .overlay(shape.stroke(HomeColor.accent, lineWidth: 1.2))
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
            Circle().fill(Color(red: 0.98, green: 0.72, blue: 0.3))
                .overlay(Circle().stroke(HomeColor.card, lineWidth: 1.2))
                .frame(width: 7, height: 7)
                .position(x: frame.midX, y: under ? frame.maxY : frame.minY)
        }
    }

    private func callout(_ ring: CGRect, under: Bool, gap: CGFloat, space: CGFloat) -> some View {
        let wide = type >= .xxLarge
        let preferred: CGFloat = explaining ? (wide ? 360 : 267) : (wide ? 195 : 117)
        let width = min(preferred, max(1, size.width - 26))
        let x = max(13, min(ring.midX - width / 2, size.width - width - 13))
        let y = under ? ring.maxY + gap : ring.minY - gap - space
        let surface = scheme == .dark ? HomeColor.inset : HomeColor.card
        let shape = RoundedRectangle(cornerRadius: explaining ? 17 : 14)
        let action = explaining ? "Got it" : "Tap here"
        let position = "\(step.rawValue) of \(HomeTourStep.allCases.count)"
        return Button(action: advance) {
            ViewThatFits(in: .vertical) {
                tip(action).fixedSize(horizontal: false, vertical: true)
                ScrollView { tip(action) }
            }
            .frame(width: width)
            .background(surface, in: shape)
            .overlay(shape.strokeBorder(HomeColor.line, lineWidth: 1))
            .overlay(alignment: under ? .topLeading : .bottomLeading) {
                Rectangle().fill(surface)
                    .frame(width: 10, height: 10)
                    .rotationEffect(.degrees(45))
                    .offset(x: ring.midX - x - 5, y: under ? -4 : 4)
            }
            .shadow(color: HomeColor.shadow, radius: 9, y: 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action)
        .accessibilityValue(position + ", " + step.title + (explaining ? ". " + step.guidance : ""))
        .accessibilityHint(explaining ? (step == .tab ? "Finish tour." : "Continue to the next step.") : "Show explanation.")
        .accessibilityIdentifier(explaining ? "home.tour.next" : "home.tour.open")
        .accessibilityFocused($focused)
        .onAppear { focused = true }
        .id(step.rawValue * 2 + (explaining ? 1 : 0))
        .frame(height: space, alignment: under ? .top : .bottom)
        .offset(x: x, y: y)
    }

    private func tip(_ action: String) -> some View {
        let count = Text("\(step.rawValue) / \(HomeTourStep.allCases.count)")
            .homeFont(12.5, weight: .bold, relativeTo: .caption)
            .foregroundStyle(HomeColor.accent)
            .fixedSize()
        return VStack(alignment: .leading, spacing: 5) {
            if explaining {
                HStack(alignment: .firstTextBaseline) {
                    Text(step.title).homeFont(17.5, weight: .bold, relativeTo: .headline)
                        .foregroundStyle(HomeColor.heading)
                    Spacer(minLength: 5)
                    count
                }
                Text(step.guidance)
                    .homeFont(15.3).lineSpacing(2)
                    .foregroundStyle(HomeColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 5) {
                if !explaining { count }
                Spacer(minLength: 0)
                Text(action).homeFont(14.5, weight: .bold, relativeTo: .subheadline)
                    .foregroundStyle(HomeColor.accent)
            }.frame(minHeight: 44)
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, explaining ? 17 : 11)
        .padding(.top, explaining ? 15 : 0)
        .padding(.bottom, explaining ? 3 : 0)
    }
}
