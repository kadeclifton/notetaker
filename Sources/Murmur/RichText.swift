#if os(macOS)
import AppKit
import SwiftUI
import MurmurCore
import MurmurWidgetViews

// Markdown drawn as SwiftUI views (the Library's meeting notes), and the meeting transcript's
// pieces shared with the live window: chat bubbles and the typing indicator.

/// Markdown shown as a document: headings, bullets, check boxes, quotes, and meeting transcript lines
/// as chat bubbles. Bold, italics and links inside the text are rendered too.
struct MarkdownView: View {
    let blocks: [MarkdownBlock]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                Self.row(block)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder
    static func row(_ block: MarkdownBlock) -> some View {
        switch block {
        case let .heading(level, text):
            Text(inline(text))
                .themeFont(level == 1 ? .pageTitle : level == 2 ? .title : .headline)
                .padding(.top, level <= 2 ? 10 : 6)
        case let .bullet(text, indent):
            ListItemRow(indent: indent, marker: Text("•").foregroundStyle(Theme.secondaryText)) { Text(inline(text)) }
        case let .task(text, done, indent):
            ListItemRow(indent: indent, marker: Text(Image(systemName: done ? "checkmark.circle.fill" : "circle"))
                .foregroundStyle(done ? Theme.readyText : Theme.secondaryText)) {
                Text(done ? struckThrough(text) : inline(text)).foregroundStyle(done ? Theme.secondaryText : Color.primary)
            }
        case let .numbered(marker, text, indent):
            ListItemRow(indent: indent, marker: Text(marker).monospacedDigit().foregroundStyle(Theme.secondaryText)) { Text(inline(text)) }
        case let .quote(text):
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(.tertiary).frame(width: 3)
                Text(inline(text)).foregroundStyle(Theme.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .rule:
            Divider().padding(.vertical, 4)
        case let .paragraph(text):
            Text(inline(text))
        case let .turn(time, speaker, text):
            TranscriptBubble(speaker: speaker, time: time, text: text)
        }
    }

    /// A finished task: the task struck through, but not the bold owner ("**Sam**: book the room").
    static func struckThrough(_ text: String) -> AttributedString {
        var attributed = inline(text)
        for run in attributed.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) != true {
            attributed[run.range].swiftUI.strikethroughStyle = Text.LineStyle(pattern: .solid)
        }
        return attributed
    }

    /// Inline Markdown (bold, italics, links, `code`) with line breaks kept as written. Every view
    /// that shows Markdown text goes through this.
    static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

/// A bullet, check box or number, with its text wrapping under itself rather than under the marker.
private struct ListItemRow<Content: View>: View {
    let indent: Int
    let marker: Text
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            marker.frame(minWidth: 14, alignment: .trailing)
            content.fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, CGFloat(indent) * 20)
    }
}

/// One turn of a meeting, as in Messages: your words on the right in Murmur's blue, everyone else's on the left.
struct TranscriptBubble: View {
    let speaker: String
    let time: String
    let text: String

    private var isMe: Bool { speaker == Speaker.me.rawValue }

    var body: some View {
        VStack(alignment: isMe ? .trailing : .leading, spacing: 3) {
            HStack(spacing: Theme.Space.xs) {
                Text(speaker).fontWeight(.semibold)
                Text(time).monospacedDigit()
            }
            .themeFont(.caption)
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, Theme.Space.xsPlus)
            Text(MarkdownView.inline(text))
                .textSelection(.enabled)
                .padding(.horizontal, Theme.Space.m)
                .padding(.vertical, Theme.Space.s)
                .background(bubble.fill(isMe ? AnyShapeStyle(Theme.accent.opacity(0.18)) : AnyShapeStyle(.quinary)))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 560, alignment: isMe ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: isMe ? .trailing : .leading)
        .accessibilityElement(children: .combine)
    }

    /// Rounded, with a sharper corner on the speaker's side, like a chat bubble's tail.
    private var bubble: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: isMe ? 14 : 4,
                               bottomTrailingRadius: isMe ? 4 : 14, topTrailingRadius: 14, style: .continuous)
    }
}

/// Three dots that rise in turn while the next piece is transcribed. Still with Reduce Motion.
struct TypingIndicator: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.animationsRunning) private var running

    var body: some View {
        let still = reduceMotion || !running
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { timeline in
            let time: TimeInterval = still ? 0 : timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { index in
                    let wave: Double = Self.wave(index: index, time: time)
                    Circle()
                        .frame(width: 7, height: 7)
                        .opacity(0.35 + 0.65 * wave)
                        .offset(y: CGFloat(-2 * wave))
                }
            }
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Capsule().fill(.quinary))
        }
        .accessibilityLabel("Transcribing")
    }

    /// 0...1 for dot `index`: each rises a little after the one before it.
    static func wave(index: Int, time: TimeInterval) -> Double {
        let phase: Double = time * 1.4 - Double(index) * 0.2
        return 0.5 + 0.5 * sin(2 * Double.pi * phase)
    }
}
#endif
