import SwiftUI

enum HomeColor {
    static let stage = adaptive(0xF8F5F1, 0x18151D)
    static let card = adaptive(0xFFFDFB, 0x25212D)
    static let ink = adaptive(0x2B2434, 0xF9F6FC)
    static let muted = adaptive(0x6B6275, 0xC4BBCE)
    static let accent = adaptive(0x7650BE, 0xC8AAF3)
    static let primary = adaptive(0x7B50C8, 0xC8AAF3)
    static let primaryInk = adaptive(0xFFFFFF, 0x2B2039)
    static let line = adaptive(0xE9E0DF, 0x453B48)
    static let track = adaptive(0xE9E1E9, 0x4B4051)
    static let ribbon = adaptive(0x9D7DE8, 0xB394EF)
    static let inset = adaptive(0xF5EFFF, 0x32263F)
    static let live = adaptive(0x226B4B, 0x8CDBAE)
    static let liveBackground = adaptive(0xEAF6EF, 0x283D32)
    static let warm = adaptive(0x93621E, 0xF2C874)
    static let coach = adaptive(0xFFF4E2, 0x342B2D)
    static let coachLine = adaptive(0xF0E1C8, 0x4B3D38)
    static let breakTile = adaptive(0xFFF0D5, 0x3D332D)
    static let metric = adaptive(0xF2EBF8, 0x342C43)
    static let nav = adaptive(0xFFFEFD, 0x211B2C)
    static let shadow = adaptive(0x795847, 0x000000, lightAlpha: 13.0 / 255, darkAlpha: 32.0 / 255)
    static let panelShadow = adaptive(0x402256, 0x000000, lightAlpha: 31.0 / 255, darkAlpha: 56.0 / 255)
    static let wash = adaptive(0xFFCC69, 0xFFC35C, lightAlpha: 0.20, darkAlpha: 0.085)
    static let overviewStart = adaptive(0xFFFDF8, 0x25212D)
    static let overviewEnd = adaptive(0xFAF5FB, 0x2C2633)

    private static func adaptive(_ light: UInt32, _ dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let hex = isDark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: isDark ? darkAlpha : lightAlpha)
        })
    }
}

enum HomeArt: String {
    case plan = "TodayPlanHeader"
    case morningWake = "TodayPlanWakeTime"
    case bedtime = "TodayPlanBedtime"
    case bedtimePlanned = "TodayPlanBedtimePlanned"
    case coach = "HomeAICoach"
    case overview = "HomeSleepOverview"

    func image(size: CGFloat) -> some View {
        Image(rawValue)
            .renderingMode(.original)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct HomeSectionLabel: View {
    let title: LocalizedStringKey
    let art: HomeArt
    var tracking: CGFloat = 1.15

    var body: some View {
        HStack(spacing: 7) {
            Color.clear.frame(width: 30, height: 32)
                .overlay { art.image(size: 42).offset(x: -3) }
                .accessibilityHidden(true)
            Text(title)
                .tracking(tracking)
                .homeFont(11, weight: .bold, relativeTo: .caption)
                .foregroundStyle(HomeColor.accent)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

struct HomeCardSurface: ViewModifier {
    var overview = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24)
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
                    .overlay { HomeArt.coach.image(size: 42) }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .homeFont(13, weight: .semibold, relativeTo: .subheadline)
                        .foregroundStyle(HomeColor.ink)
                    Text(subtitle)
                        .homeFont(11, relativeTo: .caption)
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
    var primary = false
    var minHeight: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .homeFont(13, weight: .semibold, relativeTo: .subheadline)
            .multilineTextAlignment(.center)
            .foregroundStyle(primary ? HomeColor.primaryInk : HomeColor.ink)
            .padding(.horizontal, 8)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .background(primary ? HomeColor.primary : HomeColor.card, in: RoundedRectangle(cornerRadius: 24))
            .overlay {
                if !primary { RoundedRectangle(cornerRadius: 24).strokeBorder(HomeColor.line).allowsHitTesting(false) }
            }
            .contentShape(RoundedRectangle(cornerRadius: 24))
            .opacity(configuration.isPressed ? 0.78 : 1)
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
