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

    /// A card on the window: the quiet fill and a hairline, at the card radius.
    func cardBackground(_ fill: Color = Theme.fillCard, radius: CGFloat = Theme.Radius.card) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 0.5))
    }

    /// Secondary text at the caption size: details and explanations.
    func captionStyle() -> some View {
        themeFont(.caption).foregroundStyle(Theme.secondaryText)
    }
}

extension View {
    /// Keys shown as a key cap: neutral, so it never looks like the buttons beside it; in the
    /// accent color only while it waits for you to press new keys.
    func keyChip(listening: Bool) -> some View {
        padding(.horizontal, 10).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                .fill(listening ? Theme.accent.opacity(0.22) : Theme.fillCard))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                .strokeBorder(listening ? Theme.accent : Theme.stroke, lineWidth: listening ? 1 : 0.5))
    }

    /// A text box's frame, shared by the snippet phrase and text so the two match.
    func fieldChrome() -> some View {
        padding(.horizontal, 6).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous).fill(Theme.fillCard))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 0.5))
    }
}

extension NSWindow {
    /// Opening a window (or switching its page) must not put the caret in an empty search field:
    /// AppKit hands it the first keyboard focus, and the focus ring reads as a state you chose.
    /// Typed text and a search in progress keep their focus.
    @MainActor
    func releaseEmptySearchFocus() {
        Task { @MainActor [weak self] in
            guard let self, let editor = self.firstResponder as? NSTextView, editor.isFieldEditor,
                  let field = editor.delegate as? NSSearchField, field.stringValue.isEmpty else { return }
            self.makeFirstResponder(nil)
        }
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

private extension View {
    /// A gentle breathing, for "recording". Still with Reduce Motion.
    @ViewBuilder
    func breathing(_ on: Bool) -> some View {
        if on { modifier(Breathing()) } else { self }
    }
}

private struct Breathing: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    func body(content: Content) -> some View {
        content
            .opacity(dim ? 0.35 : 1)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: dim)
            .onAppear { if !reduceMotion { dim = true } }
    }
}

/// A white symbol on a colored rounded square, like System Settings' icons.
struct IconTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 20

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(color.gradient)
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

/// A Control Center module: lifts a little under the pointer and presses in at once.
struct TileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        TileBodyStyle(configuration: configuration)
    }

    private struct TileBodyStyle: View {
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
                .font(.system(size: 13))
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
            Text(text).fixedSize(horizontal: false, vertical: true)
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
