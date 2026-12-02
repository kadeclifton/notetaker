// Murmur's design system, shared by the app and its desktop widget.
//
// Direction: calm, native macOS. System materials and Liquid Glass for surfaces, one brand accent
// for what you act on, the icon's violet-to-sky gradient only for decoration (never under text).
// Every text color here meets WCAG AA (4.5:1) on the window, card and menu backgrounds it is
// used on, in light and dark; with Increase Contrast (System Settings → Accessibility → Display)
// each one, and every hairline and fill, gets stronger still.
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
    public static let accent = dynamic(light: rgb(64, 104, 235), dark: rgb(64, 104, 235),
                                       lightHC: rgb(38, 72, 200), darkHC: rgb(38, 72, 200))
    /// The accent as text or an icon on the background: darker in light mode, lighter in dark.
    public static let accentText = dynamic(light: rgb(50, 84, 215), dark: rgb(124, 157, 255),
                                           lightHC: rgb(30, 58, 170), darkHC: rgb(170, 195, 255))

    /// Secondary text: details, captions, timestamps. 4.6:1 or better on window, card and tinted
    /// backgrounds, unlike the system's 50% gray (3.3:1 on the light window).
    public static let secondaryText = dynamic(light: rgb(96, 96, 102), dark: rgb(166, 166, 172),
                                              lightHC: rgb(58, 58, 64), darkHC: rgb(208, 208, 214))

    /// States, the same everywhere: the menu, the pill, the meeting window. Fills and dots.
    public static let recording = Color(nsColor: .systemRed)
    public static let ready = Color(nsColor: .systemGreen)
    public static let attention = Color(nsColor: .systemOrange)
    /// Off, or busy with nothing to press: dictation switched off, a meeting wrapping up.
    public static let inactive = Color(nsColor: .systemGray)
    /// The same states as text, at AA contrast.
    public static let recordingText = dynamic(light: rgb(186, 37, 28), dark: rgb(255, 108, 100),
                                              lightHC: rgb(145, 22, 16), darkHC: rgb(255, 150, 142))
    public static let readyText = dynamic(light: rgb(22, 111, 49), dark: rgb(74, 217, 118),
                                          lightHC: rgb(12, 82, 34), darkHC: rgb(128, 240, 160))
    public static let attentionText = dynamic(light: rgb(158, 71, 0), dark: rgb(255, 170, 60),
                                              lightHC: rgb(120, 52, 0), darkHC: rgb(255, 200, 120))
    public static let errorText = recordingText
    /// Violet and indigo as text, for colored tags such as Compose's styles, at AA contrast on
    /// their own tinted fill.
    public static let violetText = dynamic(light: rgb(98, 62, 214), dark: rgb(178, 160, 255),
                                           lightHC: rgb(72, 40, 180), darkHC: rgb(205, 192, 255))
    public static let indigoText = dynamic(light: rgb(76, 74, 200), dark: rgb(160, 158, 255),
                                           lightHC: rgb(52, 50, 170), darkHC: rgb(195, 194, 255))
    /// Destructive and stop buttons: a red deep enough for white text (5.6:1).
    public static let destructive = dynamic(light: rgb(200, 40, 32), dark: rgb(200, 40, 32),
                                            lightHC: rgb(160, 24, 18), darkHC: rgb(160, 24, 18))

    /// Quiet fills: a card on the window, a control at rest, under the pointer, pressed.
    public static let fillCard = overlay(light: 0.055, dark: 0.07, contrast: 0.1)
    public static let fillHover = overlay(light: 0.08, dark: 0.1, contrast: 0.16)
    public static let fillPressed = overlay(light: 0.14, dark: 0.16, contrast: 0.24)
    /// Hairlines around cards and fields; nearly solid with Increase Contrast.
    public static let stroke = overlay(light: 0.1, dark: 0.13, contrast: 0.55)
    /// The keyboard focus ring: the accent, at 3:1 or better against what it surrounds.
    public static let focusRing = dynamic(light: rgb(52, 88, 224), dark: rgb(124, 157, 255),
                                          lightHC: rgb(24, 52, 170), darkHC: rgb(175, 200, 255))

    /// Corner to corner, like the icon. Decoration only.
    public static var gradient: LinearGradient {
        LinearGradient(colors: [violet, sky], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // MARK: Spacing (a 4-point grid, with two half steps for dense places)

    public enum Space {
        public static let xxs: CGFloat = 2
        public static let xs: CGFloat = 4
        /// Between xs and s: gaps in dense rows and between chips.
        public static let xsPlus: CGFloat = 6
        public static let s: CGFloat = 8
        /// Between s and m: the insets of tiles and banners.
        public static let sPlus: CGFloat = 10
        public static let m: CGFloat = 12
        public static let l: CGFloat = 16
        public static let xl: CGFloat = 20
        public static let xxl: CGFloat = 24
        public static let xxxl: CGFloat = 32
    }

    // MARK: Shape

    public enum Radius {
        /// Key caps, fields and small buttons.
        public static let small: CGFloat = 6
        /// Buttons, rows, fields.
        public static let control: CGFloat = 8
        /// Tiles, cards.
        public static let card: CGFloat = 12
        /// Floating panels: the menu, the call banner.
        public static let panel: CGFloat = 18
    }

    // MARK: Motion (apply with `.motion(_:value:)`, which skips it with Reduce Motion)

    public enum Motion {
        /// Hover and press feedback.
        public static let quick = Animation.easeOut(duration: 0.12)
        /// Layout and state changes.
        public static let standard = Animation.spring(response: 0.3, dampingFraction: 0.86)
        /// Things arriving, such as the pill.
        public static let emphasized = Animation.spring(response: 0.32, dampingFraction: 0.78)
        /// Fades.
        public static let fade = Animation.easeInOut(duration: 0.2)
    }

    // MARK: Helpers

    static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> NSColor {
        NSColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
    }

    /// A color that follows the appearance: light, dark, and the stronger versions macOS uses with
    /// Increase Contrast on.
    static func dynamic(light: NSColor, dark: NSColor, lightHC: NSColor? = nil, darkHC: NSColor? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua?: return dark
            case .accessibilityHighContrastDarkAqua?: return darkHC ?? dark
            case .accessibilityHighContrastAqua?: return lightHC ?? light
            default: return light
            }
        })
    }

    /// The label color at an opacity: black over light backgrounds, white over dark. With
    /// Increase Contrast, `contrast` in both.
    static func overlay(light: CGFloat, dark: CGFloat, contrast: CGFloat) -> Color {
        dynamic(light: NSColor(white: 0, alpha: light), dark: NSColor(white: 1, alpha: dark),
                lightHC: NSColor(white: 0, alpha: contrast), darkHC: NSColor(white: 1, alpha: contrast))
    }
}

/// The type scale, in macOS points at the default text size; 11 is the smallest for anything you
/// read. In views use `.themeFont(.caption)`, which multiplies the size by the text size picked in
/// Settings → General → Text Size.
public enum ThemeFont: Sendable {
    /// Big numbers: today's words, the meeting clock.
    case display
    /// A document's title: a meeting, a Library piece.
    case pageTitle
    /// Window and page titles.
    case title
    /// Section titles inside a page.
    case section
    /// Card titles, important rows.
    case headline
    case body
    /// Long text you read: a composed piece, a Library entry.
    case reading
    /// Secondary rows, buttons in dense places.
    case callout
    /// Details, explanations under a setting, timestamps.
    case caption
    case captionStrong
    /// Uppercase group labels only (with tracking).
    case label
    /// Key caps.
    case key
    /// A key or shortcut shown on its own, like the hotkey in Settings.
    case keyLarge

    var size: CGFloat {
        switch self {
        case .display, .pageTitle: return 22
        case .title: return 17
        case .section: return 15
        case .headline, .body, .keyLarge: return 13
        case .reading: return 14
        case .callout: return 12
        case .caption, .captionStrong, .key: return 11
        case .label: return 10
        }
    }

    var weight: Font.Weight {
        switch self {
        case .pageTitle: return .bold
        case .display, .title, .section, .headline, .captionStrong, .label, .key, .keyLarge: return .semibold
        case .body, .reading, .callout, .caption: return .regular
        }
    }

    var design: Font.Design {
        switch self {
        case .display, .key, .keyLarge: return .rounded
        default: return .default
        }
    }

    /// At a text size: 1 by default, more for Large and Larger.
    public func font(scale: CGFloat = 1) -> Font {
        .system(size: (size * scale).rounded(), weight: weight, design: design)
    }
}

/// Settings → General → Text Size. macOS has no system-wide text size for apps like Murmur, so it
/// has its own; every window, the menu panel, the banner and the pill follow it at once.
public enum TextSize: String, CaseIterable, Sendable {
    case standard, large, larger

    public static let defaultsKey = "textSize"

    public var scale: CGFloat {
        switch self {
        case .standard: return 1
        case .large: return 1.15
        case .larger: return 1.3
        }
    }

    public var title: String {
        switch self {
        case .standard: return "Default"
        case .large: return "Large"
        case .larger: return "Larger"
        }
    }
}

private struct TextScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    /// How much bigger than the default to draw text (Settings → General → Text Size).
    public var textScale: CGFloat {
        get { self[TextScaleKey.self] }
        set { self[TextScaleKey.self] = newValue }
    }
}

extension View {
    /// A font from the type scale, at the text size picked in Settings.
    public func themeFont(_ style: ThemeFont) -> some View {
        modifier(ThemeFontModifier(style: style))
    }

    /// The root of a window or panel: follows the Text Size setting (live) for everything inside,
    /// including text that uses the default font.
    public func followsTextSize() -> some View {
        modifier(TextSizeRoot())
    }
}

private struct ThemeFontModifier: ViewModifier {
    let style: ThemeFont
    @Environment(\.textScale) private var scale

    func body(content: Content) -> some View {
        content.font(style.font(scale: scale))
    }
}

private struct TextSizeRoot: ViewModifier {
    @AppStorage(TextSize.defaultsKey) private var raw = TextSize.standard.rawValue

    func body(content: Content) -> some View {
        let size = TextSize(rawValue: raw) ?? .standard
        content
            .environment(\.textScale, size.scale)
            .font(ThemeFont.body.font(scale: size.scale))
            // Buttons and fields grow too (on macOS 26 their labels follow the control size, not the font).
            .controlSize(size == .larger ? .extraLarge : size == .large ? .large : .regular)
    }
}

extension View {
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
        /// One color, such as white on a dark pill. (An explicit color, not the foreground style,
        /// which Liquid Glass can render as nothing inside a Canvas.)
        case color(Color)
    }

    let height: CGFloat
    let fill: Fill
    let animating: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.animationsRunning) private var animationsRunning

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
        let ripple = animating && !reduceMotion && animationsRunning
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
        case let .color(color):
            canvas.fill(path, with: .color(color))
        }
    }
}
// MARK: - Animations off screen

private struct AnimationsRunningKey: EnvironmentKey {
    static let defaultValue = true
}

public extension EnvironmentValues {
    /// False while the view's window is off screen. Looping animations (the brand ripple, a
    /// breathing light, typing dots, spinners) stop, so the hidden pill, the closed menu bar panel
    /// and a closed meeting window cost nothing. SwiftUI keeps driving a looping animation in a
    /// window that is not on screen, every frame, for as long as the view exists.
    var animationsRunning: Bool {
        get { self[AnimationsRunningKey.self] }
        set { self[AnimationsRunningKey.self] = newValue }
    }
}
#endif
