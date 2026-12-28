import SwiftUI

// Semantic aliases keep chart and status markers in the same palette as the cards.
enum CoachColor {
    static let background = HomeColor.stage
    static let ink = HomeColor.ink
    static let muted = HomeColor.muted
    static let purple = HomeColor.accent
    static let purpleDeep = HomeColor.accent
    static let sun = HomeColor.amber
    static let green = HomeColor.live
    static let red = HomeColor.error
    static let stroke = HomeColor.line
}

struct CoachCardBackground: View {
    var cornerRadius: CGFloat = 24

    var body: some View {
        Color.clear.modifier(HomeCardSurface(radius: cornerRadius))
    }
}

struct CoachCardBorder: View {
    var cornerRadius: CGFloat = 24

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .stroke(HomeColor.line, lineWidth: 1)
    }
}
