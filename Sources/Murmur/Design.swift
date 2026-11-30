#if os(macOS)
import AppKit
import SwiftUI
import MurmurWidgetViews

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
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    }
}

extension View {
    func panelSurface(cornerRadius: CGFloat = Theme.Radius.panel,
                      material: NSVisualEffectView.Material = .menu) -> some View {
        modifier(PanelSurface(cornerRadius: cornerRadius, material: material))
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

/// A colored dot and a word: "Ready", "Recording", "Needs Attention".
struct StatusBadge: View {
    let text: String
    let color: Color
    var pulsing = false

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .shadow(color: color.opacity(0.6), radius: pulsing ? 3 : 0)
                .breathing(pulsing)
            Text(text).font(.system(size: 11, weight: .semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.14)))
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// A gentle breathing, for "recording"; still with Reduce Motion.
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

/// A row that lights up under the pointer, like a menu item, and responds the moment it is pressed.
struct RowButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View {
        RowBody(configuration: configuration, cornerRadius: cornerRadius)
    }

    private struct RowBody: View {
        let configuration: ButtonStyleConfiguration
        let cornerRadius: CGFloat
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(fill))
                .onHover { hovering = $0 }
                .opacity(isEnabled ? 1 : 0.45)
        }

        private var fill: Color {
            guard isEnabled else { return .clear }
            if configuration.isPressed { return Color.primary.opacity(0.14) }
            return hovering ? Color.primary.opacity(0.08) : .clear
        }
    }
}

/// A small uppercase heading over a group, as in Control Center.
struct GroupLabel: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}
#endif
