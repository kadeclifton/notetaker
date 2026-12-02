#if os(macOS)
import AppKit
import SwiftUI
import MurmurWidgetViews

// The app's shared pieces, built on Theme (Sources/MurmurWidgetViews/Theme.swift). Every control
// here has all its states: rest, hover, pressed, keyboard focus and disabled.

/// A floating surface: Liquid Glass on macOS 26, the system's menu material before that, cut to a
/// rounded rectangle with a hairline edge. For the menu bar panel and the call banner.
struct PanelSurface: ViewModifier {
    var cornerRadius: CGFloat = Theme.Radius.panel
    var material: NSVisualEffectView.Material = .menu

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            frosted(content)
        }
        #else
        frosted(content)
        #endif
    }

    private func frosted(_ content: Content) -> some View {
        content
            .background(VisualEffectBackground(material: material, cornerRadius: cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: 0.5))
    }
}

extension View {
    func panelSurface(cornerRadius: CGFloat = Theme.Radius.panel,
                      material: NSVisualEffectView.Material = .menu) -> some View {
        modifier(PanelSurface(cornerRadius: cornerRadius, material: material))
    }

    /// A card on the window: a quiet fill (`Theme.fillCard` unless given) and a hairline, at the
    /// card radius.
    func cardBackground(_ fill: Color = Theme.fillCard) -> some View {
        background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: 0.5))
    }

    /// A text field or editor Murmur draws itself: the text background and a hairline, at the
    /// small radius. The control inside draws no background of its own (`.textFieldStyle(.plain)`,
    /// `.scrollContentBackground(.hidden)`), so fields side by side look the same.
    func fieldBackground() -> some View {
        background(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
            .fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: 1))
    }

    /// Secondary text at the caption size: details and explanations.
    func captionStyle() -> some View {
        themeFont(.caption).foregroundStyle(Theme.secondaryText)
    }
}

/// The blurred material behind a window, cut to a rounded rectangle. AppKit masks it itself, so
/// the blur stays inside the corners even while the window resizes.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        view.maskImage = cornerRadius > 0 ? Self.mask(cornerRadius) : nil
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        // The radius can change while shown: the pill's height follows the text size.
        if cornerRadius <= 0 {
            view.maskImage = nil
        } else if view.maskImage?.size.width != cornerRadius * 2 + 1 {
            view.maskImage = Self.mask(cornerRadius)
        }
    }

    /// Stretches to any size; the corners keep their shape.
    static func mask(_ radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// A colored dot and a word: "Ready", "Recording", "Needs Attention". The word is in the label
/// color, so it reads at full contrast whatever the state's color.
struct StatusBadge: View {
    let text: String
    let color: Color
    var pulsing = false

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .breathing(pulsing)
            Text(text).themeFont(.captionStrong)
        }
        .padding(.horizontal, Theme.Space.s)
        .padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.16)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Status: \(text)")
    }
}

extension View {
    /// A gentle breathing, for a recording light: the opacity eases down to `dimmed` over
    /// `duration` seconds and back, over and over. Still with Reduce Motion.
    @ViewBuilder
    func breathing(_ on: Bool, dimmed: Double = 0.35, duration: Double = 0.9) -> some View {
        if on { modifier(Breathing(dimmed: dimmed, duration: duration)) } else { self }
    }
}

private struct Breathing: ViewModifier {
    let dimmed: Double
    let duration: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.animationsRunning) private var running
    @State private var dim = false

    private var breathes: Bool { running && !reduceMotion }

    func body(content: Content) -> some View {
        content
            // Full strength whenever Reduce Motion is on, even if it was turned on mid-breath.
            .opacity(dim && !reduceMotion ? dimmed : 1)
            .animation(breathes ? .easeInOut(duration: duration).repeatForever(autoreverses: true) : nil, value: dim)
            // Setting `dim` without an animation is what ends the endless one.
            .onAppear { dim = breathes }
            .onChange(of: breathes) { dim = breathes }
    }
}

/// A small spinner that stops while its window is off screen (see `animationsRunning`).
struct Spinner: View {
    @Environment(\.animationsRunning) private var running

    var body: some View {
        if running {
            ProgressView().controlSize(.small)
        } else {
            Color.clear.frame(width: 16, height: 16)
        }
    }
}

/// A white symbol on a colored rounded square, like System Settings' icons.
struct IconTile: View {
    let symbol: String
    let fill: AnyShapeStyle
    let size: CGFloat

    /// On the color's own gentle gradient.
    init(symbol: String, color: Color, size: CGFloat = 20) {
        self.init(symbol: symbol, fill: AnyShapeStyle(color.gradient), size: size)
    }

    init(symbol: String, fill: AnyShapeStyle, size: CGFloat = 20) {
        self.symbol = symbol
        self.fill = fill
        self.size = size
    }

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(fill)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.52, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

/// The keyboard focus ring for custom controls, drawn inside their shape. The system ring is
/// turned off for them so there is exactly one.
struct FocusRing: ViewModifier {
    let radius: CGFloat
    let focused: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Theme.focusRing, lineWidth: contrast == .increased ? 3 : 2)
                .opacity(focused ? 1 : 0))
            .focusEffectDisabled()
    }
}

private struct KeyboardHighlightKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The control the arrow keys are on, in a panel that moves a highlight like a menu does.
    var keyboardHighlighted: Bool {
        get { self[KeyboardHighlightKey.self] }
        set { self[KeyboardHighlightKey.self] = newValue }
    }
}

extension View {
    /// Marks this control as the one the arrow keys are on: lit and ringed like keyboard focus.
    func keyboardHighlighted(_ on: Bool) -> some View {
        environment(\.keyboardHighlighted, on)
    }

    /// The focus ring on a control with its own look (a bordered or link button).
    func focusRing(_ on: Bool, radius: CGFloat = Theme.Radius.control) -> some View {
        modifier(FocusRing(radius: radius, focused: on))
    }
}

/// A row that lights up under the pointer, like a menu item, and responds the moment it is pressed.
struct RowButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = Theme.Radius.control

    func makeBody(configuration: Configuration) -> some View {
        RowBody(configuration: configuration, cornerRadius: cornerRadius)
    }

    private struct RowBody: View {
        let configuration: ButtonStyleConfiguration
        let cornerRadius: CGFloat
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isFocused) private var isFocused
        @Environment(\.keyboardHighlighted) private var highlighted

        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(fill))
                .modifier(FocusRing(radius: cornerRadius, focused: isFocused || highlighted))
                .onHover { hovering = $0 }
                .opacity(isEnabled ? 1 : 0.4)
                .motion(Theme.Motion.quick, value: hovering)
        }

        private var fill: Color {
            guard isEnabled else { return .clear }
            if configuration.isPressed { return Theme.fillPressed }
            return hovering || highlighted ? Theme.fillHover : .clear
        }
    }
}

/// A Control Center module: a quiet fill under the pointer, and it presses in at once.
struct TileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        TileBody(configuration: configuration)
    }

    private struct TileBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isFocused) private var isFocused
        @Environment(\.keyboardHighlighted) private var highlighted

        var body: some View {
            configuration.label
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .fill((hovering || highlighted) && isEnabled ? Theme.fillCard : Color.clear))
                .modifier(FocusRing(radius: Theme.Radius.card, focused: isFocused || highlighted))
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { hovering = $0 }
                .motion(Theme.Motion.quick, value: configuration.isPressed)
                .motion(Theme.Motion.quick, value: hovering)
        }
    }
}

/// A capsule choice, like a segmented control's segment that stands alone: filled with the accent
/// when chosen, a quiet fill otherwise, a little stronger under the pointer.
struct ChipButtonStyle: ButtonStyle {
    let chosen: Bool

    func makeBody(configuration: Configuration) -> some View {
        ChipBody(configuration: configuration, chosen: chosen)
    }

    private struct ChipBody: View {
        let configuration: ButtonStyleConfiguration
        let chosen: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isFocused) private var isFocused
        @Environment(\.colorSchemeContrast) private var contrast

        var body: some View {
            configuration.label
                .themeFont(.callout)
                .fontWeight(chosen ? .semibold : .regular)
                .foregroundStyle(chosen ? Color.white : Color.primary)
                .padding(.horizontal, Theme.Space.m)
                .padding(.vertical, 5)
                .background(Capsule().fill(fill))
                .overlay(Capsule().strokeBorder(Theme.focusRing, lineWidth: contrast == .increased ? 3 : 2).opacity(isFocused ? 1 : 0))
                .contentShape(Capsule())
                .focusEffectDisabled()
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { hovering = $0 }
                .motion(Theme.Motion.quick, value: hovering)
                .motion(Theme.Motion.quick, value: chosen)
        }

        private var fill: Color {
            if chosen { return configuration.isPressed ? Theme.accent.opacity(0.85) : Theme.accent }
            if configuration.isPressed { return Theme.fillPressed }
            return hovering && isEnabled ? Theme.fillHover : Theme.fillCard
        }
    }
}

/// A small uppercase heading over a group, as in Control Center.
struct GroupLabel: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title.uppercased())
            .themeFont(.label)
            .tracking(0.6)
            .foregroundStyle(Theme.secondaryText)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isHeader)
    }
}

/// What an empty list says: an icon, a line, and what to do. Small enough to sit inside a card.
struct InlineEmptyState: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Image(systemName: symbol)
                .themeFont(.body)
                .foregroundStyle(Theme.secondaryText)
                .accessibilityHidden(true)
            Text(text).captionStyle().fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Theme.Space.xs)
    }
}

/// A one-line problem: the icon and the message in the state's text color.
struct InlineMessage: View {
    enum Kind { case error, warning, success }
    let kind: Kind
    let text: String

    var body: some View {
        Label {
            // Messages may carry `code` (a command to run): shown in the monospaced font.
            Text(MarkdownView.inline(text))
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol)
        }
        .themeFont(.caption)
        .foregroundStyle(color)
        .textSelection(.enabled)
    }

    private var symbol: String {
        switch kind {
        case .error: return "xmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .success: return "checkmark.circle.fill"
        }
    }

    private var color: Color {
        switch kind {
        case .error: return Theme.errorText
        case .warning: return Theme.attentionText
        case .success: return Theme.readyText
        }
    }
}
#endif
