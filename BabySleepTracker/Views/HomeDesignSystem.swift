import SwiftUI

enum HomeColor {
    static let stage = adaptive(0xF8F5F1, 0x1C1920)
    static let card = adaptive(0xFFFDFB, 0x29232F)
    static let ink = adaptive(0x514A59, 0xE7DFEB)
    static let heading = adaptive(0x4F4757, 0xECE5F0)
    static let value = adaptive(0x5B5262, 0xD4C8DD)
    static let muted = adaptive(0x716779, 0xB9ADBF)
    static let empty = adaptive(0x716779, 0xAFA1B9)
    static let accent = adaptive(0x7951B0, 0xC9ACEF)
    static let primary = adaptive(0x8154BE, 0xC6ACED)
    static let primaryInk = adaptive(0xFFFFFF, 0x332A3F)
    static let line = adaptive(0xE9E0E5, 0x463C4E)
    static let track = adaptive(0xE8E0EB, 0x4A4052)
    static let ribbon = adaptive(0xAA89DE, 0xB69AE7)
    static let inset = adaptive(0xF5EFFB, 0x382D44)
    static let error = adaptive(0xA13449, 0xFFAFBA)
    static let errorBackground = adaptive(0xFFF0EF, 0x442D38)
    static let live = adaptive(0x23765D, 0xA0D7BA)
    static let liveBackground = adaptive(0xE8F4EE, 0x2D4339)
    static let amber = adaptive(0xD99432, 0xEDBD73)
    static let warm = adaptive(0x906024, 0xE6BD79)
    static let coach = adaptive(0xFFF4E2, 0x352C30)
    static let coachLine = adaptive(0xF0DFC3, 0x504238)
    static let breakTile = adaptive(0xFFF1D7, 0x3D3229)
    static let metric = adaptive(0xF2EBF8, 0x352C41)
    static let nav = adaptive(0xFFFDFB, 0x25202B)
    static let shadow = adaptive(0x403148, 0x000000, lightAlpha: 0.16, darkAlpha: 0.30)
    static let scrim = adaptive(0x302637, 0x0C0911, lightAlpha: 0.24, darkAlpha: 0.46)
    static let wash = adaptive(0xFFCC69, 0xDCAA60, lightAlpha: 0.17, darkAlpha: 0.055)
    static let overviewStart = adaptive(0xFFFCF8, 0x29232F)
    static let overviewEnd = adaptive(0xFAF5FB, 0x2D2533)

    private static func adaptive(_ light: UInt32, _ dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let hex = isDark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: isDark ? darkAlpha : lightAlpha)
        })
    }
}

enum AppArt: String {
    case plan = "SettingsPlan"
    case wake = "SettingsWake"
    case nap = "SettingsNap"
    case night = "SettingsNight"
    case coach = "SettingsCoach"
    case overview = "SettingsOverview"

    func image(size: CGFloat) -> some View {
        Image(rawValue).renderingMode(.original).resizable().scaledToFit()
            .frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct HomeSectionLabel: View {
    let title: LocalizedStringKey
    let art: AppArt

    var body: some View {
        HStack(spacing: 7) {
            art.image(size: 42)
            Text(title)
                .tracking(1)
                .homeFont(11.5, weight: .bold, relativeTo: .caption)
                .foregroundStyle(HomeColor.accent)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

struct HomeCardSurface: ViewModifier {
    var overview = false
    var radius: CGFloat = 24

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                shape.fill(HomeColor.card)
                    .overlay {
                        if overview {
                            shape.fill(LinearGradient(colors: [HomeColor.overviewStart, HomeColor.overviewEnd],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                        } else {
                            GeometryReader { geometry in
                                EllipticalGradient(
                                    stops: [.init(color: HomeColor.wash, location: 0), .init(color: .clear, location: 0.78)],
                                    center: .topTrailing, startRadiusFraction: 0, endRadiusFraction: 1
                                )
                                .frame(width: geometry.size.width * 0.78, height: geometry.size.height * 0.43)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                            }
                            .clipShape(shape)
                        }
                    }
                    .shadow(color: HomeColor.shadow, radius: 10, y: 5)
            }
            .overlay { shape.strokeBorder(HomeColor.line, lineWidth: 1).allowsHitTesting(false) }
    }
}

struct HomeCoachInvitation: View {
    let title: String
    let subtitle: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Color.clear.frame(width: 32, height: 32)
                    .overlay { AppArt.coach.image(size: 42) }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .homeFont(13, weight: .semibold, relativeTo: .subheadline)
                        .foregroundStyle(HomeColor.ink)
                    Text(subtitle)
                        .homeFont(12, relativeTo: .footnote)
                        .foregroundStyle(HomeColor.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if enabled {
                    Image(systemName: "chevron.right")
                        .homeFont(10, weight: .semibold, relativeTo: .caption)
                        .foregroundStyle(HomeColor.accent)
                        .frame(width: 14)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minHeight: 68)
            .background(HomeColor.coach, in: RoundedRectangle(cornerRadius: 17))
            .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(HomeColor.coachLine).allowsHitTesting(false) }
            .contentShape(RoundedRectangle(cornerRadius: 17))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

struct HomeActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var primary = false
    var minHeight: CGFloat = 44
    var borderColor = HomeColor.line
    var fillsHeight = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .homeFont(14, weight: .medium, relativeTo: .subheadline)
            .multilineTextAlignment(.center)
            .foregroundStyle(!isEnabled ? HomeColor.muted : (primary ? HomeColor.primaryInk : HomeColor.ink))
            .padding(.horizontal, 8)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: fillsHeight ? .infinity : nil)
            .background(!isEnabled ? HomeColor.metric : (primary ? HomeColor.primary : HomeColor.card), in: RoundedRectangle(cornerRadius: 22))
            .overlay {
                if !primary { RoundedRectangle(cornerRadius: 22).strokeBorder(borderColor).allowsHitTesting(false) }
            }
            .contentShape(RoundedRectangle(cornerRadius: 22))
            .opacity(configuration.isPressed ? 0.78 : 1)
    }
}

struct HomeDuration: View {
    let value: String
    @ScaledMetric private var numberSize: CGFloat
    @ScaledMetric private var unitSize: CGFloat

    init(_ value: String, number: CGFloat, unit: CGFloat) {
        self.value = value
        _numberSize = ScaledMetric(wrappedValue: number, relativeTo: .title)
        _unitSize = ScaledMetric(wrappedValue: unit, relativeTo: .body)
    }

    var body: some View {
        Text(styledDuration)
            .foregroundStyle(HomeColor.value)
            .accessibilityLabel(Text(value))
    }

    private var styledDuration: AttributedString {
        let digits = Font.system(size: numberSize, weight: .medium, design: .rounded).monospacedDigit()
        let units = Font.system(size: unitSize, weight: .regular, design: .rounded)
        var result = AttributedString()
        var start = value.startIndex
        while start < value.endIndex {
            let isDigit = value[start].isNumber
            let end = value[start...].firstIndex { $0.isNumber != isDigit } ?? value.endIndex
            var run = AttributedString(String(value[start..<end]))
            run.font = isDigit ? digits : units
            result.append(run)
            start = end
        }
        return result
    }
}

struct HomeDateFormat {
    let calendar: Calendar
    let locale: Locale

    var base: Date.FormatStyle {
        .init(date: .omitted, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }

    func day(_ date: Date) -> String { date.formatted(base.day().month(.abbreviated)) }
    func fullDay(_ date: Date) -> String { date.formatted(base.day().month(.wide).year()) }
    func night(_ day: Date) -> String {
        guard let following = calendar.date(byAdding: .day, value: 1, to: day) else { return self.day(day) }
        let range = DateIntervalFormatter()
        range.locale = locale
        range.calendar = calendar
        range.timeZone = calendar.timeZone
        range.dateTemplate = "dMMM"
        return range.string(from: day, to: following)
    }
    func time(_ date: Date) -> String {
        date.formatted(Date.VerbatimFormatStyle(
            format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
            locale: locale, timeZone: calendar.timeZone, calendar: calendar))
    }
    func end(_ date: Date, after start: Date) -> String {
        calendar.isDate(date, inSameDayAs: start) ? time(date) : "\(time(date)) · \(day(date))"
    }
}

private struct HomeFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight

    init(size: CGFloat, weight: Font.Weight, relativeTo: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: relativeTo)
        self.weight = weight
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: .rounded))
    }
}

extension View {
    func homeFont(_ size: CGFloat, weight: Font.Weight = .regular, relativeTo: Font.TextStyle = .body) -> some View {
        modifier(HomeFont(size: size, weight: weight, relativeTo: relativeTo))
    }
}


struct AppPageTitle: View {
    let title: LocalizedStringKey
    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        Text(title)
            .homeFont(28, weight: .bold, relativeTo: .title)
            .foregroundStyle(HomeColor.heading)
            .accessibilityAddTraits(.isHeader)
    }
}

enum MessageTone {
    case guidance, success, error

    var ink: Color {
        switch self {
        case .guidance: return HomeColor.warm
        case .success: return HomeColor.live
        case .error: return HomeColor.error
        }
    }

    var fill: Color {
        switch self {
        case .guidance: return HomeColor.coach
        case .success: return HomeColor.liveBackground
        case .error: return HomeColor.errorBackground
        }
    }
}

extension View {
    /// Preserve the message's own label, focus and accessibility identifier.
    func messageSurface(_ tone: MessageTone = .guidance, padding: CGFloat = 12) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return self
            .foregroundStyle(tone.ink)
            .padding(padding)
            .background(tone.fill, in: shape)
            .overlay {
                shape.strokeBorder(tone == .guidance ? HomeColor.coachLine : tone.ink.opacity(0.22))
                    .allowsHitTesting(false)
            }
    }
}

// MARK: - Shared artwork, guidance and sections

struct AppTip: View {
    let title: LocalizedStringKey
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AppArt.coach.image(size: 34)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .homeFont(15, weight: .semibold, relativeTo: .headline)
                    .foregroundStyle(HomeColor.heading)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .homeFont(13, relativeTo: .subheadline)
                    .foregroundStyle(HomeColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .messageSurface(padding: 15)
    }
}

struct AppAvatar: View {
    let image: UIImage?

    var body: some View {
        ZStack {
            Circle().fill(HomeColor.inset)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                AppArt.nap.image(size: 46)
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

struct AppSection<Content: View>: View {
    let title: LocalizedStringKey
    let art: AppArt?
    let content: Content

    init(_ title: LocalizedStringKey, art: AppArt? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.art = art
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let art { art.image(size: 28) }
                Text(title)
                    .tracking(1)
                    .homeFont(11.5, weight: .bold, relativeTo: .caption)
                    .foregroundStyle(HomeColor.accent)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.bottom, 4)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 15)
        .padding(.top, 15)
        .padding(.bottom, 6)
        .modifier(HomeCardSurface())
    }
}

struct AppSymbol: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(HomeColor.accent)
            .frame(width: 32, height: 32)
            .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 11))
            .accessibilityHidden(true)
    }
}

struct AppDivider: View {
    var body: some View {
        Divider().padding(.leading, 41)
    }
}

struct AppPreference: View {
    @Environment(\.dynamicTypeSize) private var type
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let icon: String
    @Binding var isOn: Bool

    init(_ title: LocalizedStringKey, _ subtitle: LocalizedStringKey, icon: String, isOn: Binding<Bool>) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 9) {
                if !type.isAccessibilitySize { AppSymbol(name: icon) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .homeFont(15, weight: .semibold, relativeTo: .subheadline)
                        .foregroundStyle(HomeColor.heading)
                    Text(subtitle)
                        .homeFont(12, relativeTo: .footnote)
                        .foregroundStyle(HomeColor.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minHeight: 44)
        .padding(.vertical, 8)
        .accessibilityLabel(Text(title))
        .accessibilityHint(Text(subtitle))
    }
}
