// Murmur's design system, shared by the app and its desktop widget.
//
// Direction: calm, native macOS. System materials and Liquid Glass for surfaces, one brand accent
// for what you act on, the icon's violet-to-sky gradient only for decoration (never under text).
// Every text color here meets WCAG AA (4.5:1) on the window, card and menu backgrounds it is
// used on, in light and dark.
#if os(macOS)
import AppKit
import SwiftUI
import MurmurCore

public enum Theme {
    // MARK: Color

    /// The app icon's top-left violet. Decoration only.
    public static let violet = Color(red: 124 / 255, green: 92 / 255, blue: 255 / 255)
    /// The app icon's bottom-right sky blue. Decoration only.
    public static let sky = Color(red: 45 / 255, green: 170 / 255, blue: 255 / 255)

    /// Buttons, switches, selection, focus: Murmur's blue, deep enough that white text on it reads
    /// at 4.8:1 and it reads at 4.8:1 as text on white.
    public static let accent = Color(red: 64 / 255, green: 104 / 255, blue: 235 / 255)
    /// The accent as text or an icon on the background: darker in light mode, lighter in dark.
    public static let accentText = dynamic(light: rgb(50, 84, 215), dark: rgb(124, 157, 255))

    /// Secondary text: details, captions, timestamps. 4.6:1 or better on window, card and tinted
    /// backgrounds, unlike the system's 50% gray (3.3:1 on the light window).
    public static let secondaryText = dynamic(light: rgb(96, 96, 102), dark: rgb(166, 166, 172))

    /// States, the same everywhere: the menu, the pill, the meeting window. Fills and dots.
    public static let recording = Color(nsColor: .systemRed)
    public static let ready = Color(nsColor: .systemGreen)
    public static let attention = Color(nsColor: .systemOrange)
    /// The same states as text, at AA contrast.
    public static let recordingText = dynamic(light: rgb(186, 37, 28), dark: rgb(255, 108, 100))
    public static let readyText = dynamic(light: rgb(22, 111, 49), dark: rgb(74, 217, 118))
    public static let attentionText = dynamic(light: rgb(158, 71, 0), dark: rgb(255, 170, 60))
    public static let errorText = recordingText
    /// Destructive and stop buttons: a red deep enough for white text (5.6:1).
    public static let destructive = Color(red: 200 / 255, green: 40 / 255, blue: 32 / 255)

    /// Quiet fills: a card on the window, a control at rest, under the pointer, pressed.
    public static let fillCard = Color.primary.opacity(0.055)
    public static let fillHover = Color.primary.opacity(0.08)
    public static let fillPressed = Color.primary.opacity(0.14)
    /// Hairlines around cards and fields.
    public static let stroke = Color.primary.opacity(0.1)
    /// The keyboard focus ring: the accent, at 3:1 or better against what it surrounds.
    public static let focusRing = dynamic(light: rgb(52, 88, 224), dark: rgb(124, 157, 255))

    /// Corner to corner, like the icon. Decoration only.
    public static var gradient: LinearGradient {
        LinearGradient(colors: [violet, sky], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Left to right, for wide marks such as the bars. Decoration only.
    public static var sweep: LinearGradient {
        LinearGradient(colors: [violet, sky], startPoint: .leading, endPoint: .trailing)
    }

    // MARK: Spacing (a 4-point grid)

    public enum Space {
        public static let xxs: CGFloat = 2
        public static let xs: CGFloat = 4
        public static let s: CGFloat = 8
        public static let m: CGFloat = 12
        public static let l: CGFloat = 16
        public static let xl: CGFloat = 20
        public static let xxl: CGFloat = 24
        public static let xxxl: CGFloat = 32
    }

    // MARK: Type (macOS points; 11 is the smallest for anything you need to read)

    public enum TypeScale {
        /// Big numbers: today's words, the meeting clock.
        public static let display = Font.system(size: 22, weight: .semibold, design: .rounded)
        /// Window and page titles.
        public static let title = Font.system(size: 17, weight: .semibold)
        /// Card titles, important rows.
        public static let headline = Font.system(size: 13, weight: .semibold)
        public static let body = Font.system(size: 13)
        /// Long text you read: a composed piece, a Library entry.
        public static let reading = Font.system(size: 14)
        /// Secondary rows, buttons in dense places.
        public static let callout = Font.system(size: 12)
        /// Details, explanations under a setting, timestamps.
        public static let caption = Font.system(size: 11)
        public static let captionStrong = Font.system(size: 11, weight: .semibold)
        /// Uppercase group labels only (with tracking).
        public static let label = Font.system(size: 10, weight: .semibold)
        /// Key caps.
        public static let key = Font.system(size: 11, weight: .semibold, design: .rounded)
    }

    // MARK: Shape

    public enum Radius {
        /// Key caps, chips' inner marks.
        public static let small: CGFloat = 6
        /// Buttons, rows, fields.
        public static let control: CGFloat = 8
        /// Tiles, cards.
        public static let card: CGFloat = 12
        /// Floating panels: the menu, the call banner.
        public static let panel: CGFloat = 18
    }

    // MARK: Elevation

    public struct Shadow: Sendable {
        public var opacity: Double
        public var radius: CGFloat
        public var y: CGFloat

        /// A card resting on the window.
        public static let card = Shadow(opacity: 0.06, radius: 2, y: 1)
        /// Something lifted: a pressed-in tile's neighbors, the pill.
        public static let raised = Shadow(opacity: 0.14, radius: 8, y: 3)
        /// Floating over other apps: the banner, the panel (the window server draws theirs).
        public static let floating = Shadow(opacity: 0.22, radius: 24, y: 10)
    }

    // MARK: Motion (all of it off with Reduce Motion)

    public enum Motion {
        /// Hover and press feedback.
        public static let quick = Animation.easeOut(duration: 0.12)
        /// Layout and state changes.
        public static let standard = Animation.spring(response: 0.3, dampingFraction: 0.86)
        /// Things arriving: the pill, the banner.
        public static let emphasized = Animation.spring(response: 0.36, dampingFraction: 0.78)
        /// Fades.
        public static let fade = Animation.easeInOut(duration: 0.2)
    }

    // MARK: Helpers

    static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> NSColor {
        NSColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
    }

    /// A color that follows the appearance (light, dark, and their high-contrast versions).
    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }
}

extension View {
    /// One of the theme's elevations.
    public func shadow(_ token: Theme.Shadow) -> some View {
        shadow(color: Color.black.opacity(token.opacity), radius: token.radius, x: 0, y: token.y)
    }

    /// An animation that is skipped entirely with Reduce Motion.
    public func motion<V: Equatable>(_ animation: Animation, value: V) -> some View {
        modifier(ReducibleAnimation(animation: animation, value: value))
    }
}

private struct ReducibleAnimation<V: Equatable>: ViewModifier {
    let animation: Animation
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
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
