#if os(macOS)
import AppKit
import SwiftUI
import MurmurCore
import MurmurWidgetViews

// Small views and helpers shared by several windows: key caps, cards, Compose's style tags, the
// sidebar search field, and the AppKit glue for Murmur's floating panels.

/// A key name drawn like the key: "fn", "esc", "fn⌃". Small next to text (the pill, the menu's
/// key reminders); large where a key or shortcut is shown on its own (Settings, the cheat sheet).
struct KeyCap: View {
    enum Size { case small, large }

    let name: String
    let size: Size
    /// Waiting for a key to be pressed (large only): tinted with the accent.
    let highlighted: Bool

    init(_ name: String, size: Size = .small, highlighted: Bool = false) {
        self.name = name
        self.size = size
        self.highlighted = highlighted
    }

    var body: some View {
        switch size {
        case .small:
            Text(name)
                .themeFont(.key)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: Self.smallRadius, style: .continuous).fill(.quaternary))
                .overlay(RoundedRectangle(cornerRadius: Self.smallRadius, style: .continuous).strokeBorder(.tertiary, lineWidth: 0.5))
        case .large:
            Text(name)
                .themeFont(.keyLarge)
                .padding(.horizontal, Theme.Space.sPlus)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                    .fill(highlighted ? Theme.accent.opacity(0.28) : Theme.fillHover))
        }
    }

    /// A small key's corners: tighter than `Theme.Radius.small`, to suit its height.
    private static let smallRadius: CGFloat = 4
}

/// A rounded card on the window's background, for the meeting summary and similar groups.
struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(Theme.Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardBackground()
    }
}

/// A Compose style as a small colored tag.
struct StyleChip: View {
    let style: ComposeStyle

    /// The tag's hue, for its fill.
    static func color(_ style: ComposeStyle) -> Color {
        switch style {
        case .auto: return Theme.inactive
        case .message: return Theme.ready
        case .email: return Theme.accent
        case .bullets: return Theme.attention
        case .document: return .indigo
        case .prompt: return Theme.violet
        }
    }

    /// The tag's text: the same hue, dark or light enough to read at AA contrast on the fill.
    static func textColor(_ style: ComposeStyle) -> Color {
        switch style {
        case .auto: return Theme.secondaryText
        case .message: return Theme.readyText
        case .email: return Theme.accentText
        case .bullets: return Theme.attentionText
        case .document: return Theme.indigoText
        case .prompt: return Theme.violetText
        }
    }

    var body: some View {
        Text(style.title)
            .themeFont(.captionStrong)
            .foregroundStyle(Self.textColor(style))
            .padding(.horizontal, Theme.Space.xsPlus)
            .padding(.vertical, Theme.Space.xxs)
            .background(Capsule().fill(Self.color(style).opacity(0.15)))
    }
}

/// The system search field (magnifying glass, clear button), for a sidebar.
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    var prompt = "Search"

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = prompt
        field.delegate = context.coordinator
        // The clear button reports through the action, not as a text change.
        field.target = context.coordinator
        field.action = #selector(Coordinator.changed(_:))
        field.sendsSearchStringImmediately = true
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            text.wrappedValue = field.stringValue
        }

        @objc func changed(_ sender: NSSearchField) {
            text.wrappedValue = sender.stringValue
        }
    }
}

/// A non-activating panel that can still take the keyboard, so the app you were in stays in front.
final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Spoken announcements for windows that never take VoiceOver's focus, such as the pill and the
/// call banner.
@MainActor
enum VoiceOverAnnouncer {
    static func announce(_ text: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

extension NSApplication {
    /// Brings Murmur in front of the app you are in, for a window it opens: Murmur has no Dock
    /// icon, so nothing else would. Uses the older call, which activates Murmur even while another
    /// app is in front.
    func bringToFront() {
        activate(ignoringOtherApps: true)
    }
}
#endif
