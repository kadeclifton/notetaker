#if os(macOS)
import AppKit
import SwiftUI
import MurmurCore
import MurmurWidgetViews

/// What the cheat sheet shows: read from the settings, so every key on it is the one that works.
struct HowToContent {
    var hotkey = "fn"
    /// The key combinations and what each does now: ("fn⌃", .clean). Just the hotkey when it is a shortcut.
    var modes: [(keys: String, mode: DictationMode)] = []
    var hasModes = true
    var pasteLast: String?
    var meeting: String?
}

/// A one-page cheat sheet: the modes, hands-free, Esc, the shortcuts and what to say. Shown once
/// when Murmur is first ready, and from Settings any time.
@MainActor
final class HowToWindowController {
    private var window: NSWindow?

    func show(_ content: HowToContent) {
        let view = HowToView(content: content) { [weak self] in self?.window?.close() }
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 600),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "How to Use Murmur"
            window.isReleasedWhenClosed = false
            self.window = window
        }
        window?.contentView = NSHostingView(rootView: view.followsTextSize())
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct HowToView: View {
    let content: HowToContent
    let close: () -> Void
    @Environment(\.textScale) private var textScale

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            HStack(spacing: Theme.Space.l) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 52, height: 52).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Talk anywhere you can type.").themeFont(.title)
                    Text("Hold a key, talk, let go. Your words appear where the cursor is.")
                        .themeFont(.callout).foregroundStyle(Theme.secondaryText)
                }
            }

            HowToCard(title: "Hold, talk, let go") {
                ForEach(Array(content.modes.enumerated()), id: \.offset) { _, entry in
                    HowToRow(keys: entry.keys, text: Self.describe(entry.mode))
                }
            }

            HowToCard(title: "While you talk") {
                HowToRow(keys: "Double-tap \(content.hotkey)", text: "Hands-free: keep talking with nothing held. Tap \(content.hotkey) again to finish.")
                HowToRow(keys: "esc", text: "Cancel a recording, or stop one that's still being transcribed.")
                HowToRow(keys: "\u{201C}New line\u{201D}", text: "Or \u{201C}new paragraph\u{201D}, to break lines as you go.")
                HowToRow(keys: "\u{201C}Scratch that\u{201D}", text: "On its own, undoes the last dictation; at the end of a sentence, drops that one.")
                if content.hasModes {
                    HowToRow(keys: "\u{201C}…as bullets\u{201D}", text: "Tell Compose the form you want: an email, a message, bullets, a prompt.")
                }
            }

            HowToCard(title: "Anywhere") {
                if let pasteLast = content.pasteLast {
                    HowToRow(keys: pasteLast, text: "Type your last dictation again.")
                }
                if let meeting = content.meeting {
                    HowToRow(keys: meeting, text: "Start Meeting Notes; press it again to stop and write the summary.")
                }
                HowToRow(keys: "Snippets", text: "Say a phrase like \u{201C}my email\u{201D} and saved text goes in instead.")
                HowToRow(keys: "Menu bar", text: "Click Murmur's bars: today's words, meeting notes, recent dictations, the Library.")
            }

            HStack {
                Text("Open this again from Settings → About.").captionStyle()
                Spacer()
                Button("Got It", action: close)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(Theme.Space.xxl)
        .frame(width: 560 * textScale)
        .fixedSize(horizontal: false, vertical: true)
        .tint(Theme.accent)
    }

    static func describe(_ mode: DictationMode) -> String {
        switch mode {
        case .dictate: return "Exactly what you said, as fast as possible."
        case .clean: return "Cleaned up: no \u{201C}um\u{201D}s, proper punctuation, still your words."
        case .compose: return "Compose: talk it through, and it's written up in a preview. ⏎ puts it in."
        case .edit: return "Edit: select text, then say what to change (\u{201C}make it shorter\u{201D}). It's replaced."
        }
    }
}

private struct HowToCard<Rows: View>: View {
    let title: String
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            GroupLabel(title)
            rows
        }
        .padding(Theme.Space.l - 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }
}

private struct HowToRow: View {
    let keys: String
    let text: String
    @Environment(\.textScale) private var textScale

    var body: some View {
        // A fixed key column, the same in every card, and the description across the rest.
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(keys)
                .themeFont(.keyLarge)
                .keyChip(listening: false)
                .fixedSize()
                .frame(width: 136 * textScale, alignment: .leading)
            Text(text)
                .themeFont(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}
#endif
