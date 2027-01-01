import SwiftUI

/// Background for the full plan card. The sleep phase sets the sky, while
/// the system appearance sets its contrast independently.
struct HomeHorizonArt: View {
    let night: Bool
    var prediction = false
    var twilight = false
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { scheme == .dark }
    private var evening: Bool { twilight && !night }

    private var light: (left: Color, right: Color) {
        if night {
            return dark
                ? (Color(hex: 0x9272CA, opacity: 0.35), Color(hex: 0x7857AE, opacity: 0.29))
                : (Color(hex: 0xFBE4C8, opacity: 0.54), Color(hex: 0xD9C6FF, opacity: 0.60))
        }
        if evening {
            return dark
                ? (Color(hex: 0xDDA557, opacity: 0.16), Color(hex: 0xAC7EE5, opacity: 0.28))
                : (Color(hex: 0xFFE3B8, opacity: 0.53), Color(hex: 0xD3BCFA, opacity: 0.60))
        }
        if prediction {
            return dark
                ? (Color(hex: 0xF5BC5C, opacity: 0.16), Color(hex: 0xBB93FA, opacity: 0.21))
                : (Color(hex: 0xFFE4AB, opacity: 0.54), Color(hex: 0xE9CEFF, opacity: 0.49))
        }
        return dark
            ? (Color(hex: 0xE6A756, opacity: 0.21), Color(hex: 0x975EE9, opacity: 0.27))
            : (Color(hex: 0xFFDF9C, opacity: 0.61), Color(hex: 0xE2C0FC, opacity: 0.48))
    }

    var body: some View {
        ZStack {
            HomeColor.card
            if evening {
                LinearGradient(stops: [
                    .init(color: Color(hex: dark ? 0x30273B : 0xFFF6F2), location: 0),
                    .init(color: Color(hex: dark ? 0x2C2439 : 0xFAF5FC), location: 0.38),
                    .init(color: HomeColor.card, location: 0.64)
                ], startPoint: .top, endPoint: .bottom)
            }
            Canvas { context, size in
                // Position each elliptical highlight as a fraction of the card.
                func glow(_ color: Color, _ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) {
                    var source = context
                    source.translateBy(x: x * size.width, y: y * size.height)
                    source.scaleBy(x: rx * size.width, y: ry * size.height)
                    let fade = Gradient(colors: [color, color.opacity(0)])
                    source.fill(Path(CGRect(x: -1, y: -1, width: 2, height: 2)),
                                with: .radialGradient(fade, center: .zero, startRadius: 0, endRadius: 1))
                }
                if evening {
                    glow(light.right, 1, 0.15, 0.755, 0.51)
                    glow(light.left, 0.08, 0.40, 0.518, 0.46)
                } else {
                    glow(light.right, 0.96, 0.12, 0.586, 0.446)
                    glow(light.left, 0.28, 0.21, 0.675, 0.378)
                }
                clouds(in: context, size: size)
            }
            .mask(LinearGradient(stops: [
                .init(color: .black, location: 0.56),
                .init(color: .clear, location: 0.65)
            ], startPoint: .top, endPoint: .bottom))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func clouds(in source: GraphicsContext, size: CGSize) {
        // The approved artwork uses a 390 × 154 canvas behind the arc.
        var context = source
        context.translateBy(x: -size.width * 0.041, y: size.height * 0.235)
        context.scaleBy(x: size.width * 1.082 / 390, y: size.height * 0.397 / 154)
        let mist = Gradient(colors: [
            (dark ? Color(hex: 0xBA9BC8) : .white).opacity(0.8),
            Color(hex: dark ? 0x66498C : 0xECDAF8, opacity: 0.2)
        ])
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func bank(_ opacity: Double, _ trace: (inout Path) -> Void) {
            var path = Path()
            trace(&path)
            path.closeSubpath()
            let box = path.boundingRect
            var layer = context
            layer.opacity = opacity * (dark ? 0.31 : 0.88)
            layer.fill(path, with: .linearGradient(mist, startPoint: box.origin,
                                                    endPoint: point(box.minX + box.width * 0.1, box.maxY)))
        }
        bank(1) { path in
            path.move(to: point(-10, 111))
            path.addLine(to: point(-10, 83))
            path.addQuadCurve(to: point(22, 74), control: point(2, 67))
            path.addCurve(to: point(79, 79), control1: point(34, 44), control2: point(73, 51))
            path.addQuadCurve(to: point(103, 87), control: point(94, 73))
            path.addCurve(to: point(130, 102), control1: point(122, 83), control2: point(135, 95))
            path.addCurve(to: point(-10, 111), control1: point(87, 109), control2: point(40, 112))
        }
        bank(1) { path in
            path.move(to: point(400, 106))
            path.addLine(to: point(400, 82))
            path.addQuadCurve(to: point(375, 74), control: point(389, 68))
            path.addCurve(to: point(324, 80), control1: point(362, 52), control2: point(334, 52))
            path.addQuadCurve(to: point(306, 88), control: point(313, 75))
            path.addCurve(to: point(275, 103), control1: point(284, 85), control2: point(267, 99))
            path.addQuadCurve(to: point(400, 106), control: point(332, 107))
        }
        bank(0.7) { path in
            path.move(to: point(64, 53))
            path.addQuadCurve(to: point(76, 46), control: point(67, 45))
            path.addQuadCurve(to: point(101, 46), control: point(87, 28))
            path.addQuadCurve(to: point(117, 54), control: point(115, 46))
        }
        bank(0.66) { path in
            path.move(to: point(-20, 144))
            path.addQuadCurve(to: point(28, 119), control: point(-3, 105))
            path.addQuadCurve(to: point(69, 101), control: point(41, 93))
            path.addCurve(to: point(91, 119), control1: point(88, 106), control2: point(89, 120))
            path.addCurve(to: point(133, 134), control1: point(111, 110), control2: point(137, 125))
            path.addQuadCurve(to: point(-20, 144), control: point(73, 145))
        }
        bank(0.67) { path in
            path.move(to: point(275, 127))
            path.addQuadCurve(to: point(305, 116), control: point(285, 113))
            path.addQuadCurve(to: point(357, 105), control: point(326, 80))
            path.addQuadCurve(to: point(405, 122), control: point(384, 92))
            path.addLine(to: point(405, 133))
        }

        let pearl = dark ? Color(hex: 0xE1CEFF) : .white
        let honey = Color(hex: dark ? 0xFFE3A3 : 0xD8A454)
        func star(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: Color) {
            var path = Path()
            let inset = radius * 0.13
            path.move(to: point(x, y - radius))
            path.addQuadCurve(to: point(x + radius, y), control: point(x + inset, y - inset))
            path.addQuadCurve(to: point(x, y + radius), control: point(x + inset, y + inset))
            path.addQuadCurve(to: point(x - radius, y), control: point(x - inset, y + inset))
            path.addQuadCurve(to: point(x, y - radius), control: point(x - inset, y - inset))
            context.fill(path, with: .color(color.opacity(min(1, (Double(y) - 6) / 40))))
        }
        star(50, 36, 2, honey)
        star(248, 20, 1.7, pearl)
        star(314, 26, 2, pearl)
        if prediction || evening {
            star(45, 95, 3.4, pearl)
            star(72, 41, 4.5, honey)
            star(302, 39, 4.6, pearl)
            star(275, 78, 2.7, honey)
            star(364, 94, 2.7, pearl)
        } else {
            star(58, 85, 3.4, pearl)
            star(127, 34, 4.5, honey)
            star(279, 50, 4.6, pearl)
            star(250, 78, 2.7, honey)
            star(360, 94, 2.7, pearl)
        }
    }
}
