// Murmur's look, shared by the app and its desktop widget: the app icon's violet-to-sky gradient,
// one accent color between the two, and the 13-bar mark.
#if os(macOS)
import SwiftUI
import MurmurCore

public enum Theme {
    /// The app icon's top-left violet.
    public static let violet = Color(red: 124 / 255, green: 92 / 255, blue: 255 / 255)
    /// The app icon's bottom-right sky blue.
    public static let sky = Color(red: 45 / 255, green: 170 / 255, blue: 255 / 255)
    /// Between the two, as the icon's seed color: buttons, switches, selection and Murmur's highlights.
    public static let accent = Color(red: 86 / 255, green: 131 / 255, blue: 255 / 255)

    /// Corner to corner, like the icon.
    public static var gradient: LinearGradient {
        LinearGradient(colors: [violet, sky], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Left to right, for wide marks such as the bars.
    public static var sweep: LinearGradient {
        LinearGradient(colors: [violet, sky], startPoint: .leading, endPoint: .trailing)
    }

    /// States, the same everywhere: the menu, the pill, the meeting window.
    public static let recording = Color.red
    public static let ready = Color.green
    public static let attention = Color.orange

    public enum Radius {
        /// Key caps, chips.
        public static let small: CGFloat = 6
        /// Tiles, rows, cards.
        public static let card: CGFloat = 12
        /// Floating panels: the menu, the call banner.
        public static let panel: CGFloat = 18
    }
}

/// Murmur's 13 bars, the loudness of the word "murmur" spoken aloud. Drawn in one pass, so it costs
/// next to nothing even when a ripple runs through it while Murmur works.
public struct BrandBars: View {
    public enum Fill {
        /// The icon's violet-to-sky sweep.
        case brand
        /// Whatever the foreground style is (white on a colored tile, the label color in a menu).
        case foreground
    }

    let height: CGFloat
    let fill: Fill
    let animating: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(height: CGFloat = 12, fill: Fill = .brand, animating: Bool = false) {
        self.height = height
        self.fill = fill
        self.animating = animating
    }

    /// An eighth of the height, at least a point; the gaps are three quarters of that.
    static func barWidth(height: CGFloat) -> CGFloat { max(1, height / 8) }

    public static func width(height: CGFloat) -> CGFloat {
        let bar = barWidth(height: height)
        let count = CGFloat(Brand.barHeights.count)
        return count * bar + (count - 1) * bar * 0.75
    }

    public var body: some View {
        let ripple = animating && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !ripple)) { context in
            let time: Double = ripple ? context.date.timeIntervalSinceReferenceDate : 0
            Canvas { canvas, size in
                Self.draw(in: &canvas, size: size, time: time, ripple: ripple, fill: fill)
            }
        }
        .frame(width: Self.width(height: height), height: height)
        .accessibilityHidden(true)
    }

    static func draw(in canvas: inout GraphicsContext, size: CGSize, time: Double, ripple: Bool, fill: Fill) {
        let heights = Brand.barHeights
        let bar = barWidth(height: size.height)
        let gap = bar * 0.75
        var path = Path()
        for (index, level) in heights.enumerated() {
            var scale = 1.0
            if ripple {
                // A crest that travels left to right about once a second.
                let x = Double(index) / Double(heights.count - 1)
                scale = 0.55 + 0.45 * (0.5 + 0.5 * sin(2 * Double.pi * (x - time * 1.1)))
            }
            let barHeight = max(bar, size.height * CGFloat(level * scale))
            let rect = CGRect(x: CGFloat(index) * (bar + gap), y: (size.height - barHeight) / 2, width: bar, height: barHeight)
            path.addRoundedRect(in: rect, cornerSize: CGSize(width: bar / 2, height: bar / 2))
        }
        switch fill {
        case .brand:
            canvas.fill(path, with: .linearGradient(Gradient(colors: [Theme.violet, Theme.sky]),
                                                    startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
        case .foreground:
            canvas.fill(path, with: .foreground)
        }
    }
}
#endif
