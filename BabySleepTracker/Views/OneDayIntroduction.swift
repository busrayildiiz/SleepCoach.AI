import Combine
import SwiftUI
import UIKit

/// A preview of the three records that make up a sleep day. Nothing is recorded here.
struct OneDayIntroduction: View {
    let onFinish: () -> Void

    @SecureStorage("babyName") private var babyName = ""
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var voiceOver = UIAccessibility.isVoiceOverRunning
    @State private var switchControl = UIAccessibility.isSwitchControlRunning
    @AccessibilityFocusState private var focusedStep: DayStop?

    @State private var step = DayStop.morning
    @State private var hasStarted = false
    @State private var manual = false

    private var dark: Bool { scheme == .dark }
    private var autoplay: Bool {
        !manual && !reduceMotion && !voiceOver && !switchControl && type <= .large && phase == .active
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { area in
                ScrollViewReader { reader in
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 0) {
                            Spacer(minLength: 18)
                            copy.id("introductionText")
                            if type.isAccessibilitySize {
                                accessibleStops
                            } else {
                                let side = min(area.size.width, max(265, area.size.height - 205))
                                diagram(side: side)
                            }
                            Spacer(minLength: 12)
                        }
                        .frame(maxWidth: .infinity, minHeight: area.size.height)
                    }
                    .onChange(of: step) { next in
                        reader.scrollTo("introductionText", anchor: .top)
                        if voiceOver { focusedStep = next }
                    }
                }
            }
            footer
        }
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity)
        .background(sky.ignoresSafeArea())
        .privacySensitive()
        .onAppear { hasStarted = true }
        .onReceive(NotificationCenter.default.publisher(for: UIAccessibility.voiceOverStatusDidChangeNotification)) { _ in
            voiceOver = UIAccessibility.isVoiceOverRunning
        }
        .onReceive(NotificationCenter.default.publisher(for: UIAccessibility.switchControlStatusDidChangeNotification)) { _ in
            switchControl = UIAccessibility.isSwitchControlRunning
        }
        .task(id: autoplay) {
            guard autoplay else { return }
            // A tap hands pacing to the parent. The final step always waits for confirmation.
            while let next = step.next {
                do { try await Task.sleep(nanoseconds: 3_500_000_000) }
                catch { return }
                guard !Task.isCancelled, autoplay else { return }
                step = next
            }
        }
    }

    private var header: some View {
        HStack {
            Image("IntroBrand")
                .renderingMode(.original)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 161)
                .accessibilityLabel("SleepCoach.AI")
            Spacer(minLength: 10)
            Button(action: onFinish) {
                Text("Skip")
                    .homeFont(16, weight: .semibold)
                    .foregroundStyle(Color(hex: dark ? "D8BCF3" : "774DA3"))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("introduction.skip")
            .opacity(step == .bedtime ? 0 : 1)
            .disabled(step == .bedtime)
            .accessibilityHidden(step == .bedtime)
        }
        .padding(.horizontal, 25)
        .padding(.top, 9)
    }

    // Reserve space for the longest step so the route stays still as the words change.
    private var copy: some View {
        let name = babyName.trimmingCharacters(in: .whitespacesAndNewlines)
        return ZStack(alignment: .topTrailing) {
            ForEach(DayStop.allCases, id: \.self) { stop in
                VStack(alignment: .trailing, spacing: 15) {
                    Text(stop.title(name: name))
                        .homeFont(29, weight: .bold, relativeTo: .title)
                        .foregroundStyle(Color(hex: dark ? "FAF6FF" : "372B4A"))
                    Text(stop.detail)
                        .homeFont(17)
                        .lineSpacing(4)
                        .foregroundStyle(Color(hex: dark ? "E1D9EA" : "5E546C"))
                }
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(stop == step ? 1 : 0)
                .offset(y: stop == step || reduceMotion ? 0 : 9)
                .accessibilityElement(children: .combine)
                .accessibilityHidden(stop != step)
                .accessibilityFocused($focusedStep, equals: stop)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: step)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.horizontal, 32)
    }

    private var sky: some View {
        let colors = dark ? ["25202D", "211D29", "30283B", "201B29"]
                          : ["FFFCF7", "FFFCFA", "F9F4FA", "FDFAF9"]
        return LinearGradient(colors: colors.map { Color(hex: $0) }, startPoint: .top, endPoint: .bottom)
            .overlay {
                RadialGradient(colors: [Color(hex: dark ? "8E64BE" : "F0DDF8").opacity(0.19), .clear],
                               center: .topTrailing, startRadius: 0, endRadius: 230)
            }
    }

    private func choose(_ stop: DayStop) {
        manual = true
        step = stop
    }

    private func diagram(side: CGFloat) -> some View {
        let scale = side / 390
        let progress = hasStarted || reduceMotion ? CGFloat(step.rawValue + 1) : 0
        return ZStack(alignment: .topLeading) {
            DayTrail(progress: progress, dark: dark)
                .animation(reduceMotion ? nil : .easeInOut(duration: step.travelTime), value: progress)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            ForEach(DayStop.allCases, id: \.self) { stop in
                stopButton(stop, scale: scale)
            }
        }
        .frame(width: side, height: side)
    }

    private func stopButton(_ stop: DayStop, scale: CGFloat) -> some View {
        let active = step == stop
        let visited = step.rawValue >= stop.rawValue
        let middle = stop == .nap
        let center = stop.center
        let side = stop.width * scale
        let tint = stop.tint(dark: dark)
        let width = 260 * scale
        // Each button covers both the illustration and its label.
        return Button { choose(stop) } label: {
            ZStack(alignment: .topLeading) {
                ZStack {
                    Circle().fill(RadialGradient(colors: [
                        stop.glow.opacity(dark ? 0.42 : 0.56), .clear
                    ], center: .center, startRadius: 0, endRadius: side * 1.5))
                    .frame(width: side * 3, height: side * 3)
                    .opacity(active ? 1 : 0)
                    Image(stop.image)
                        .renderingMode(.original)
                        .resizable()
                        .scaledToFit()
                        .frame(width: side, height: side)
                        .shadow(color: Color(hex: dark ? "10031F" : "7839A4").opacity(active ? 0.25 : 0.1),
                                radius: 8, y: 7)
                        .scaleEffect(active ? 1 : visited ? 0.835 : 0.743)
                        .offset(y: visited ? 0 : 8)
                        .opacity(visited ? 1 : 0.36)
                    Image(systemName: "sparkle")
                        .font(.system(size: 13))
                        .foregroundStyle(tint)
                        .offset(x: side * 0.41, y: -side * 0.30)
                        .opacity(active ? 0.8 : 0)
                    Image(systemName: "sparkle")
                        .font(.system(size: 9))
                        .foregroundStyle(tint)
                        .offset(x: -side * 0.40, y: -side * 0.38)
                        .opacity(active ? 0.8 : 0)
                }
                .frame(width: side, height: side)
                .position(x: (middle ? 190 : 60) * scale, y: 50 * scale)
                Text(stop.label)
                    .homeFont(14.5, weight: .semibold, relativeTo: .subheadline)
                    .foregroundStyle(active ? tint : Color(hex: dark ? "D0BFD8" : "70627A"))
                    .frame(width: 111 * scale, alignment: middle ? .trailing : .leading)
                    .position(x: (middle ? 56 : 195) * scale, y: (50 + stop.labelOffset) * scale)
            }
            .frame(width: width, height: 100 * scale)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(stop.label)
        .accessibilityValue(stop.position)
        .accessibilityAddTraits(active ? .isSelected : [])
        .animation(reduceMotion ? nil : .easeOut(duration: 0.28).delay(step.travelTime * 0.46), value: step)
        .position(x: (center.x + (middle ? -60 : 70)) * scale, y: center.y * scale)
    }

    private var accessibleStops: some View {
        VStack(spacing: 10) {
            ForEach(DayStop.allCases, id: \.self) { stop in
                Button { choose(stop) } label: {
                    HStack {
                        Image(stop.image).resizable().scaledToFit().frame(width: 60, height: 60)
                        Text(stop.label).homeFont(17, weight: .semibold)
                        Spacer()
                        if stop == step { Image(systemName: "checkmark") }
                    }
                    .padding(8)
                    .foregroundStyle(HomeColor.ink)
                    .background(HomeColor.card, in: RoundedRectangle(cornerRadius: 18))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(stop.label)
                .accessibilityValue(stop.position)
                .accessibilityAddTraits(stop == step ? .isSelected : [])
            }
        }
        .padding(24)
    }

    private var footer: some View {
        HStack {
            if !type.isAccessibilitySize {
                HStack(spacing: 7) {
                    ForEach(DayStop.allCases, id: \.self) { stop in
                        Capsule()
                            .fill(stop == step ? HomeColor.accent : HomeColor.accent.opacity(
                                stop.rawValue < step.rawValue ? 0.52 : 0.2))
                            .frame(width: 27, height: 6)
                    }
                }
                .accessibilityHidden(true)
                Spacer(minLength: 8)
            }
            Button {
                if let next = step.next { choose(next) } else { onFinish() }
            } label: {
                HStack(spacing: 10) {
                    Text(step == .bedtime ? "Let’s start" : "Next")
                    Image(systemName: "arrow.right").accessibilityHidden(true)
                }
                .homeFont(17, weight: .bold)
                .multilineTextAlignment(.center)
                .foregroundStyle(HomeColor.primaryInk)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(minWidth: step == .bedtime ? 169 : 132, minHeight: 55)
                .background(LinearGradient(colors: dark ? [Color(hex: "E2CAFF"), Color(hex: "C3A2F3")]
                                                       : [Color(hex: "8658BE"), Color(hex: "7443AE")],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 21))
                .shadow(color: HomeColor.shadow, radius: 7, y: 5)
            }
            .buttonStyle(.plain)
            .accessibilityValue(step.position)
            .accessibilityIdentifier("introduction.next")
        }
        .padding(.horizontal, 30)
        .padding(.bottom, 30)
    }
}

private enum DayStop: Int, CaseIterable {
    case morning, nap, bedtime

    var next: Self? { Self(rawValue: rawValue + 1) }
    var position: String { "Step \(rawValue + 1) of 3" }
    var label: String { ["Morning", "First nap", "Bedtime"][rawValue] }
    var image: String { ["TodayPlanWakeTime", "TodaySleepNapActive", "TodaySleepNightActive"][rawValue] }
    var travelTime: Double { [0.53, 0.66, 0.75][rawValue] }
    var center: CGPoint { [CGPoint(x: 78, y: 62), CGPoint(x: 220, y: 172), CGPoint(x: 88, y: 305)][rawValue] }
    var width: CGFloat { [111, 121, 126][rawValue] }
    var labelOffset: CGFloat { [1, 14, 38][rawValue] }
    var glow: Color { Color(hex: ["FFBC41", "CE8DF4", "A588FF"][rawValue]) }

    func tint(dark: Bool) -> Color {
        if self == .morning { return Color(hex: dark ? "FFD186" : "8B521E") }
        return Color(hex: dark ? "E3C4FF" : "673A92")
    }

    func title(name: String) -> String {
        switch self {
        case .morning: return "When did \(name.isEmpty ? "your baby" : name) wake up?"
        case .nap: return "How long was the nap?"
        case .bedtime: return "What about bedtime?"
        }
    }

    var detail: String {
        switch self {
        case .morning: return "Log your baby’s wake time. I’ll use it and their age to suggest a window for the first nap."
        case .nap: return "Start the timer when your baby falls asleep. Stop it when they wake to update the next sleep estimate."
        case .bedtime: return "Start tracking at bedtime. In the morning, end the sleep and check the wake time."
        }
    }
}

/// The moving point follows the same curves as the dotted path, including the turn into bedtime.
private struct DayTrail: View, Animatable {
    var progress: CGFloat
    let dark: Bool

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let scale = size.width / 390
            context.scaleBy(x: scale, y: scale)
            let amber = Color(hex: dark ? "FFD577" : "FAAA32")
            let violet = Color(hex: dark ? "D9B4FF" : "975BD4")
            let resting = Color(hex: dark ? "ECD7FF" : "9675BC").opacity(0.36)
            let gradient = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [amber, violet]), startPoint: CGPoint(x: 80, y: 73),
                endPoint: CGPoint(x: 220, y: 191)
            )
            for stop in DayStop.allCases {
                let line = Self.curve(stop)
                let fraction = min(1, max(0, progress - CGFloat(stop.rawValue)))
                context.stroke(line, with: .color(resting),
                               style: StrokeStyle(lineWidth: 2.2, lineCap: .round, dash: [0.1, 7.8]))
                guard fraction > 0 else { continue }
                let lit = line.trimmedPath(from: 0, to: fraction)
                context.stroke(lit, with: gradient,
                               style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [0.1, 7.8]))
                guard fraction < 1, let tip = lit.currentPoint else { continue }
                let color = stop == .morning ? amber : violet
                let tail = line.trimmedPath(from: max(0, fraction - 0.29), to: fraction)
                context.stroke(tail, with: .color(color.opacity(0.17)),
                               style: StrokeStyle(lineWidth: 12, lineCap: .round))
                let glow = GraphicsContext.Shading.radialGradient(
                    Gradient(colors: [color.opacity(0.9), color.opacity(0)]),
                    center: tip, startRadius: 1, endRadius: 36
                )
                context.fill(Path(ellipseIn: CGRect(x: tip.x - 36, y: tip.y - 36, width: 72, height: 72)),
                             with: glow)
                context.fill(Path(ellipseIn: CGRect(x: tip.x - 4, y: tip.y - 4, width: 8, height: 8)),
                             with: .color(.white))
            }
        }
    }

    private static func curve(_ stop: DayStop) -> Path {
        Path { path in
            switch stop {
            case .morning:
                path.move(to: CGPoint(x: -18, y: 137))
                path.addCurve(to: CGPoint(x: 80, y: 73), control1: CGPoint(x: 21, y: 138),
                              control2: CGPoint(x: 33, y: 73))
            case .nap:
                path.move(to: CGPoint(x: 80, y: 73))
                path.addCurve(to: CGPoint(x: 218, y: 191), control1: CGPoint(x: 134, y: 73),
                              control2: CGPoint(x: 168, y: 191))
            case .bedtime:
                path.move(to: CGPoint(x: 218, y: 191))
                path.addCurve(to: CGPoint(x: 303, y: 240), control1: CGPoint(x: 266, y: 191),
                              control2: CGPoint(x: 308, y: 193))
                path.addCurve(to: CGPoint(x: 87, y: 315), control1: CGPoint(x: 297, y: 302),
                              control2: CGPoint(x: 153, y: 313))
            }
        }
    }
}
