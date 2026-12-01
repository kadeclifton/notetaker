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
    /// The widest key on the page, measured; every card's key column is this wide, so all the
    /// descriptions start on one line down the page.
    @State private var keyColumn: CGFloat?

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

            HowToCard(title: "Hold, talk, let go", rows: holdRows, keyColumn: keyColumn)
            HowToCard(title: "While you talk", rows: talkRows, keyColumn: keyColumn)
            HowToCard(title: "Anywhere", rows: anywhereRows, keyColumn: keyColumn)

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
        .onPreferenceChange(KeyWidth.self) { width in
            // Whole points, so a sub-point change can't start another layout pass.
            let rounded = width.rounded(.up)
            if rounded > 0, rounded != keyColumn { keyColumn = rounded }
        }
    }

    private var holdRows: [HowToItem] {
        content.modes.map { HowToItem(keys: $0.keys, text: Self.describe($0.mode)) }
    }

    private var talkRows: [HowToItem] {
        var rows = [
            HowToItem(keys: "Double-tap \(content.hotkey)", text: "Hands-free: keep talking with nothing held. Tap \(content.hotkey) again to finish."),
            HowToItem(keys: "esc", text: "Cancel a recording, or stop one that's still being transcribed."),
            HowToItem(keys: "\u{201C}New line\u{201D}", text: "Or \u{201C}new paragraph\u{201D}, to break lines as you go."),
            HowToItem(keys: "\u{201C}Scratch that\u{201D}", text: "On its own, undoes the last dictation; at the end of a sentence, drops that one."),
        ]
        if content.hasModes {
            rows.append(HowToItem(keys: "\u{201C}…as bullets\u{201D}", text: "Tell Compose the form you want: an email, a message, bullets, a prompt."))
        }
        return rows
    }

    private var anywhereRows: [HowToItem] {
        var rows: [HowToItem] = []
        if let pasteLast = content.pasteLast { rows.append(HowToItem(keys: pasteLast, text: "Type your last dictation again.")) }
        if let meeting = content.meeting {
            rows.append(HowToItem(keys: meeting, text: "Start Meeting Notes; press it again to stop and write the summary."))
        }
        rows.append(HowToItem(keys: "Snippets", text: "Say a phrase like \u{201C}my email\u{201D} and saved text goes in instead."))
        rows.append(HowToItem(keys: "Menu bar", text: "Click Murmur's bars: today's words, meeting notes, recent dictations, the Library."))
        return rows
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

private struct HowToItem {
    let keys: String
    let text: String
}

/// The widest key cap on the page.
private struct KeyWidth: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// A group of keys and what they do: the keys in a column as wide as the widest key on the whole
/// page, and the descriptions across the rest of the card.
private struct HowToCard: View {
    let title: String
    let rows: [HowToItem]
    let keyColumn: CGFloat?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            GroupLabel(title)
            ForEach(rows, id: \.keys) { row in
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                    Text(row.keys)
                        .themeFont(.keyLarge)
                        .padding(.horizontal, Theme.Space.s)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous).fill(Theme.fillHover))
                        .fixedSize()
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: KeyWidth.self, value: proxy.size.width)
                        })
                        .frame(width: keyColumn, alignment: .leading)
                    // Takes all the width left, and as many lines as it needs.
                    Text(row.text)
                        .themeFont(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .layoutPriority(1)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(Theme.Space.l - 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }
}
#endif
