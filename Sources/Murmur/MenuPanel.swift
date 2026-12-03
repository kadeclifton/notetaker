#if os(macOS)
import AppKit
import QuartzCore
import SwiftUI
import MurmurCore
import MurmurWidgetViews

// The panel that opens under the menu bar icon.
//
// StatusMenu builds a `MenuState` from the controller when the panel opens and whenever something
// changes, and puts it in `MenuModel`; `MenuPanelRoot` draws it with `MenuPanelView`. Buttons call
// the closures in `MenuActions`, which StatusMenu fills in. `MenuPanelController` owns the window
// (`MenuWindow`), sizes it to the content, and moves a menu-like highlight with the arrow keys.

/// Everything the menu bar panel shows, read from the controller each time it opens or changes.
struct MenuState: Equatable {
    enum Meeting: Equatable {
        case idle
        /// "Starting…", "Summarizing…": nothing to press until it is done.
        case busy(String)
        case recording(since: Date, warning: String?)
    }

    enum Fix: Equatable {
        case setup
        case problem(String)
    }

    enum Update: Equatable {
        case none
        case downloading(tag: String)
        case available(tag: String, highlights: [String], downloaded: Bool)
        case installing(String)
    }

    struct Hint: Hashable {
        var keys: String
        var action: String
    }

    struct Recent: Identifiable, Equatable {
        var id: UUID
        var text: String
        var date: Date
        var composed: Bool
    }

    var status = "Ready"
    var statusColor = Theme.ready
    /// Recording a dictation or a meeting: the badge breathes.
    var live = false
    /// Transcribing or writing: the bars ripple.
    var working = false
    var fix: Fix?
    var dictationEnabled = true
    var hotkey = "fn"
    var hints: [Hint] = []
    var meeting = Meeting.idle
    var meetingShortcut: String?
    var wordsToday = 0
    var minutesSavedToday = 0
    /// Words a day, oldest first; the last is today.
    var week: [Int] = Array(repeating: 0, count: 7)
    var recent: [Recent] = []
    var canUndo = false
    var update = Update.none
}

/// Everything in the panel you can act on, for the arrow keys.
enum MenuItemID: Hashable {
    case fix, dictation, meeting, liveTranscript, undo, recent(UUID), update
    case library, snippets, words, settings, quit
}

extension MenuState {
    /// How many recent dictations the panel lists: one fewer while an update banner needs the room.
    var recentLimit: Int { update == .none ? 3 : 2 }

    /// What the arrow keys move through, top to bottom and left to right, as laid out.
    var keyboardOrder: [MenuItemID] {
        var order: [MenuItemID] = []
        if fix != nil { order.append(.fix) }
        order.append(.dictation)
        switch meeting {
        case .busy: break
        case .idle, .recording: order.append(.meeting)
        }
        if case .recording = meeting { order.append(.liveTranscript) }
        if canUndo { order.append(.undo) }
        order += recent.prefix(recentLimit).map { .recent($0.id) }
        if case .available = update { order.append(.update) }
        order += [.library, .snippets, .words, .settings, .quit]
        return order
    }
}

private struct MenuHighlightKey: EnvironmentKey {
    static let defaultValue: MenuItemID? = nil
}

extension EnvironmentValues {
    /// The item the arrow keys are on in the menu panel.
    var menuHighlight: MenuItemID? {
        get { self[MenuHighlightKey.self] }
        set { self[MenuHighlightKey.self] = newValue }
    }
}

/// What the panel's buttons do. The panel closes itself first.
struct MenuActions {
    var toggleDictation: () -> Void = {}
    var startMeeting: () -> Void = {}
    var stopMeeting: () -> Void = {}
    var showLiveMeeting: () -> Void = {}
    var fix: () -> Void = {}
    var copyRecent: (UUID) -> Void = { _ in }
    var undo: () -> Void = {}
    var showLibrary: () -> Void = {}
    var showSettings: () -> Void = {}
    var quit: () -> Void = {}
    /// The snippets, to type one where you are, add or edit them: a menu at the pointer.
    var showSnippets: () -> Void = {}
    /// Vocabulary and corrections: a menu at the pointer.
    var showWords: () -> Void = {}
    var installUpdate: () -> Void = {}
    var releaseNotes: () -> Void = {}
}

@MainActor
final class MenuModel: ObservableObject {
    @Published var state = MenuState()
    /// Whether the panel is open. Its state is only refreshed while it is, so a closed panel can
    /// still say "working"; its animations stop meanwhile.
    @Published var isOpen = false
    /// The item the arrow keys are on, like a menu's highlighted item; nil until an arrow is pressed.
    @Published var highlighted: MenuItemID?
    /// The screen is too short for the whole panel: the middle scrolls above the pinned footer.
    @Published var scrollsBody = false
}

/// The panel under the menu bar icon, laid out like Control Center: Murmur's state, the two things
/// you switch (dictation and meeting notes), today's words, the keys, recent dictations, and a row
/// of everything else.
struct MenuPanelView: View {
    let state: MenuState
    let actions: MenuActions
    /// On a screen too short for all of it, everything above the footer scrolls; the footer (and
    /// Quit) stays in reach.
    var scrollsBody = false
    @Environment(\.textScale) private var textScale
    @Environment(\.menuHighlight) private var highlight

    static let width: CGFloat = 340

    private var recording: Bool {
        if case .recording = state.meeting { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if scrollsBody {
                ScrollView { sections }.scrollIndicators(.hidden)
            } else {
                sections
            }
            if state.update != .none { UpdateBanner(update: state.update, actions: actions) }
            Divider().padding(.horizontal, -4)
            MenuFooter(state: state, actions: actions)
        }
        .padding(Theme.Space.l)
        .frame(width: Self.width * textScale)
        .tint(Theme.accent)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Murmur")
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            MenuPanelHeader(state: state)
            if let fix = state.fix { FixBanner(fix: fix, action: actions.fix) }
            tiles
            if case let .recording(_, warning) = state.meeting { MeetingExtras(warning: warning, actions: actions) }
            TodayCard(state: state)
            // During a meeting the meeting matters more than the key reminders.
            if state.dictationEnabled && !state.hints.isEmpty && !recording { HintsGrid(hints: state.hints) }
            RecentList(state: state, actions: actions, limit: state.recentLimit)
        }
    }

    /// Two modules of the same height, whatever their text.
    private var tiles: some View {
        HStack(alignment: .top, spacing: Theme.Space.s) {
            ToggleTile(symbol: state.dictationEnabled ? "mic.fill" : "mic.slash.fill", title: "Dictation",
                       subtitle: state.dictationEnabled ? "Hold \(state.hotkey)" : "Off", on: state.dictationEnabled,
                       color: Theme.accent, shortcut: KeyboardShortcut("e", modifiers: .command),
                       action: actions.toggleDictation)
                .keyboardHighlighted(highlight == .dictation)
                .help(state.dictationEnabled ? "Turn dictation off (⌘E)" : "Turn dictation on (⌘E)")
            MeetingTile(meeting: state.meeting, shortcut: state.meetingShortcut, actions: actions)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct MenuPanelHeader: View {
    let state: MenuState

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            BrandBars(height: 14, animating: state.working)
            Text("Murmur").themeFont(.headline)
            Spacer(minLength: Theme.Space.s)
            StatusBadge(text: state.status, color: state.statusColor, pulsing: state.live)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Murmur, \(state.status)")
    }
}

/// "Finish Setup" or the first problem, in orange; it opens the fix.
private struct FixBanner: View {
    let fix: MenuState.Fix
    let action: () -> Void
    @Environment(\.menuHighlight) private var highlight

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.s) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.attentionText)
                Text(text).themeFont(.callout).lineLimit(4).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Theme.Space.xs)
                Image(systemName: "chevron.right").themeFont(.label).foregroundStyle(Theme.secondaryText)
            }
            .padding(.horizontal, Theme.Space.sPlus)
            .padding(.vertical, Theme.Space.s)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.attention.opacity(0.13)))
        }
        .buttonStyle(RowButtonStyle(cornerRadius: Theme.Radius.card))
        .keyboardHighlighted(highlight == .fix)
        .help(text)
    }

    private var text: String {
        switch fix {
        case .setup: return "Finish setting up Murmur"
        case let .problem(message): return message
        }
    }
}

/// A Control Center module: a round icon that fills with color when on, a title and a state line.
private struct ToggleTile: View {
    let symbol: String
    let title: String
    let subtitle: String
    let on: Bool
    let color: Color
    var shortcut: KeyboardShortcut?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            TileContent(symbol: symbol, on: on, color: color) {
                Text(title).themeFont(.headline)
                Text(subtitle).themeFont(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
            }
        }
        .buttonStyle(TileButtonStyle())
        .keyboardShortcut(shortcut)
        .accessibilityLabel(title)
        .accessibilityValue(subtitle)
    }
}

/// What a tile shows: the round icon, then its lines of text.
private struct TileContent<Lines: View>: View {
    let symbol: String
    let on: Bool
    let color: Color
    /// Working on it: a spinner instead of the symbol.
    var busy = false
    @ViewBuilder let lines: Lines

    var body: some View {
        HStack(spacing: Theme.Space.sPlus) {
            Circle()
                .fill(on ? AnyShapeStyle(color.gradient) : AnyShapeStyle(Theme.fillPressed))
                .frame(width: 30, height: 30)
                .overlay {
                    if busy {
                        Spinner().accessibilityLabel("Working")
                    } else {
                        Image(systemName: symbol)
                            .themeFont(.headline)
                            .foregroundStyle(on ? Color.white : Color.primary)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
            VStack(alignment: .leading, spacing: 1) { lines }
            Spacer(minLength: 0)
        }
        .padding(Theme.Space.sPlus)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .cardBackground()
    }
}

/// Start, the live clock while recording (the system keeps it ticking), or what it is busy with.
private struct MeetingTile: View {
    let meeting: MenuState.Meeting
    let shortcut: String?
    let actions: MenuActions
    @Environment(\.menuHighlight) private var highlight
    /// False while the panel is closed. Its state is not refreshed then, so a meeting that ended
    /// meanwhile would keep a clock ticking in a hidden window; it shows still text instead.
    @Environment(\.animationsRunning) private var running

    var body: some View {
        switch meeting {
        case .idle:
            Button(action: actions.startMeeting) {
                TileContent(symbol: "record.circle", on: false, color: Theme.recording) {
                    Text("Meeting").themeFont(.headline).lineLimit(1)
                    Text("Take notes").themeFont(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
                }
            }
            .buttonStyle(TileButtonStyle())
            .keyboardHighlighted(highlight == .meeting)
            .keyboardShortcut("m", modifiers: .command)
            .help("Meeting Notes: transcribe a call and write a summary when it ends (⌘M" + (shortcut.map { ", or \($0) anywhere" } ?? "") + ")")
            .accessibilityLabel("Start Meeting Notes")
        case let .busy(status):
            TileContent(symbol: "hourglass", on: false, color: Theme.inactive, busy: true) {
                Text("Meeting").themeFont(.headline).lineLimit(1)
                Text(status).themeFont(.caption).foregroundStyle(Theme.secondaryText).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        case let .recording(since, _):
            Button(action: actions.stopMeeting) {
                TileContent(symbol: "stop.fill", on: true, color: Theme.recording) {
                    Text("Recording").themeFont(.headline).lineLimit(1)
                    Group {
                        if running {
                            Text(since, style: .timer)
                        } else {
                            Text(MeetingTranscript.clock(Date().timeIntervalSince(since)))
                        }
                    }
                    .themeFont(.caption).monospacedDigit().foregroundStyle(Theme.secondaryText)
                }
            }
            .buttonStyle(TileButtonStyle())
            .keyboardHighlighted(highlight == .meeting)
            .keyboardShortcut("m", modifiers: .command)
            .help("Stop and write the summary (⌘M)")
            .accessibilityLabel("Stop Meeting Notes")
        }
    }
}

/// While a meeting records: the live transcript, and the last thing that went wrong.
private struct MeetingExtras: View {
    let warning: String?
    let actions: MenuActions
    @Environment(\.menuHighlight) private var highlight

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xsPlus) {
            Button(action: actions.showLiveMeeting) {
                HStack(spacing: Theme.Space.s) {
                    Image(systemName: "text.bubble").frame(width: 18)
                    Text("Live Transcript")
                    Spacer()
                    Image(systemName: "arrow.up.forward.app").foregroundStyle(Theme.secondaryText)
                }
                .themeFont(.callout)
                .padding(.horizontal, Theme.Space.s)
                .padding(.vertical, Theme.Space.xsPlus)
            }
            .buttonStyle(RowButtonStyle())
            .keyboardHighlighted(highlight == .liveTranscript)
            if let warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .themeFont(.caption)
                    .foregroundStyle(Theme.attentionText)
                    .lineLimit(3)
                    .padding(.horizontal, Theme.Space.s)
            }
        }
    }
}

/// Today's words and the time they saved, with the week as bars.
private struct TodayCard: View {
    let state: MenuState

    var body: some View {
        HStack(alignment: .bottom, spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: 3) {
                GroupLabel("Today")
                if state.wordsToday == 0 {
                    Text("Nothing dictated yet").themeFont(.headline)
                    Text(state.dictationEnabled ? "Hold \(state.hotkey) and talk, in any app." : "Dictation is off.")
                        .themeFont(.caption).foregroundStyle(Theme.secondaryText)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.xs) {
                        Text(state.wordsToday.formatted())
                            .themeFont(.display)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text(state.wordsToday == 1 ? "word" : "words").themeFont(.callout).foregroundStyle(Theme.secondaryText)
                    }
                    Text(state.minutesSavedToday > 0 ? "About \(state.minutesSavedToday) min saved" : "Keep going: time saved adds up")
                        .themeFont(.caption).foregroundStyle(Theme.secondaryText)
                }
            }
            Spacer(minLength: Theme.Space.s)
            if state.week.contains(where: { $0 > 0 }) { WeekBars(week: state.week) }
        }
        .padding(Theme.Space.m)
        .cardBackground()
        .accessibilityElement(children: .combine)
    }
}

/// Seven bars, today's in Murmur's colors.
struct WeekBars: View {
    let week: [Int]
    var height: CGFloat = 34

    var body: some View {
        let most = max(1, week.max() ?? 1)
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(week.indices, id: \.self) { index in
                Capsule()
                    .fill(index == week.count - 1 ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.primary.opacity(0.14)))
                    .frame(width: 6, height: Self.barHeight(week[index], most: most, room: height))
            }
        }
        .frame(height: height, alignment: .bottom)
        .accessibilityElement()
        .accessibilityLabel("\(week.reduce(0, +).formatted()) words this week")
    }

    static func barHeight(_ words: Int, most: Int, room: CGFloat) -> CGFloat {
        max(4, room * CGFloat(words) / CGFloat(most))
    }
}

/// Which keys do what: "fn  dictate", "fn⌃  clean up".
private struct HintsGrid: View {
    let hints: [MenuState.Hint]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: Theme.Space.xsPlus) {
            ForEach(Array(stride(from: 0, to: hints.count, by: 2)), id: \.self) { row in
                GridRow {
                    cell(hints[row])
                    if row + 1 < hints.count { cell(hints[row + 1]) }
                }
            }
        }
        .padding(.horizontal, Theme.Space.xs)
    }

    private func cell(_ hint: MenuState.Hint) -> some View {
        HStack(spacing: Theme.Space.xsPlus) {
            KeyCap(hint.keys)
            Text(hint.action).themeFont(.caption).foregroundStyle(Theme.secondaryText)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The last few things Murmur typed: click one to copy it again.
private struct RecentList: View {
    let state: MenuState
    let actions: MenuActions
    var limit = 3
    @Environment(\.menuHighlight) private var highlight

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                GroupLabel("Recent")
                Spacer()
                if state.canUndo {
                    Button("Undo Last", action: actions.undo)
                        .buttonStyle(.borderless)
                        .padding(.horizontal, Theme.Space.xs)
                        .focusRing(highlight == .undo, radius: Theme.Radius.small)
                        .themeFont(.caption)
                        .help("Sends ⌘Z to the app it went into. Or say \u{201C}scratch that\u{201D}.")
                }
            }
            .padding(.horizontal, Theme.Space.xs)
            .padding(.bottom, Theme.Space.xxs)
            if state.recent.isEmpty {
                InlineEmptyState(symbol: "text.quote", text: "Your last few dictations show up here, to copy again.")
                    .padding(.horizontal, Theme.Space.s)
            }
            ForEach(state.recent.prefix(limit)) { item in
                Button { actions.copyRecent(item.id) } label: { RecentRow(item: item) }
                    .buttonStyle(RowButtonStyle())
                    .keyboardHighlighted(highlight == .recent(item.id))
                    .help("Click to copy")
            }
        }
    }
}

private struct RecentRow: View {
    let item: MenuState.Recent
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Image(systemName: hovering ? "doc.on.doc" : (item.composed ? "sparkles" : "text.quote"))
                .themeFont(.caption)
                .foregroundStyle(hovering ? Theme.accentText : Theme.secondaryText)
                .frame(width: 16)
            Text(item.text).themeFont(.callout).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: Theme.Space.xsPlus)
            Text(Self.ago(item.date)).themeFont(.caption).foregroundStyle(Theme.secondaryText).monospacedDigit()
        }
        .padding(.horizontal, Theme.Space.s)
        .padding(.vertical, Theme.Space.xsPlus)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Copies it")
    }

    /// "now", "4m", "2h", "Mon".
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        if seconds < 86_400 { return "\(Int(seconds / 3600))h" }
        return date.formatted(.dateTime.weekday(.abbreviated))
    }
}

private struct UpdateBanner: View {
    let update: MenuState.Update
    let actions: MenuActions
    @Environment(\.menuHighlight) private var highlight

    var body: some View {
        HStack(spacing: Theme.Space.sPlus) {
            IconTile(symbol: "arrow.down", color: Theme.accent, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).themeFont(.callout).fontWeight(.semibold)
                if case let .available(_, highlights, _) = update, let first = highlights.first {
                    Button(first, action: actions.releaseNotes)
                        .buttonStyle(.plain)
                        .themeFont(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                        .help("What's new")
                }
            }
            Spacer(minLength: Theme.Space.xsPlus)
            switch update {
            case let .available(_, _, downloaded):
                Button(downloaded ? "Restart" : "Update", action: actions.installUpdate)
                    .buttonStyle(.borderedProminent)
                    .focusRing(highlight == .update, radius: Theme.Radius.small)
                    .controlSize(.small)
            case .downloading, .installing:
                Spinner()
            case .none:
                EmptyView()
            }
        }
        .padding(Theme.Space.sPlus)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.accent.opacity(0.1)))
    }

    private var title: String {
        switch update {
        case let .available(tag, _, _): return "Murmur \(tag) is ready"
        case let .downloading(tag): return "Downloading Murmur \(tag)…"
        case let .installing(step): return step
        case .none: return ""
        }
    }
}

/// Library, snippets, words, settings and quit, as one row of small buttons. Snippets and Words
/// open a menu at the pointer.
private struct MenuFooter: View {
    let state: MenuState
    let actions: MenuActions
    @Environment(\.menuHighlight) private var highlight

    var body: some View {
        HStack(spacing: Theme.Space.xxs) {
            FooterButton(title: "Library", symbol: "books.vertical", help: "Everything Compose wrote, and your meeting notes (⌘L)",
                         shortcut: KeyboardShortcut("l", modifiers: .command), action: actions.showLibrary)
                .keyboardHighlighted(highlight == .library)
            FooterButton(title: "Snippets", symbol: "text.badge.plus", help: "Click one to type it where you are, or say its phrase",
                         action: actions.showSnippets)
                .keyboardHighlighted(highlight == .snippets)
            FooterButton(title: "Words", symbol: "character.book.closed", help: "Names to spell right, and words to always fix",
                         action: actions.showWords)
                .keyboardHighlighted(highlight == .words)
            FooterButton(title: "Settings", symbol: "gearshape", help: "Settings (⌘,)",
                         shortcut: KeyboardShortcut(",", modifiers: .command), action: actions.showSettings)
                .keyboardHighlighted(highlight == .settings)
            FooterButton(title: "Quit", symbol: "power", help: "Quit Murmur (⌘Q)",
                         shortcut: KeyboardShortcut("q", modifiers: .command), action: actions.quit)
                .keyboardHighlighted(highlight == .quit)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct FooterButton: View {
    let title: String
    let symbol: String
    let help: String
    var shortcut: KeyboardShortcut?
    let action: () -> Void

    var body: some View {
        Button(action: action) { FooterLabel(title: title, symbol: symbol) }
            .buttonStyle(RowButtonStyle())
            .keyboardShortcut(shortcut)
            .help(help)
    }
}

private struct FooterLabel: View {
    let title: String
    let symbol: String
    @Environment(\.textScale) private var textScale

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: (14 * textScale).rounded())).frame(height: (16 * textScale).rounded())
            Text(title).themeFont(.caption)
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Space.xsPlus)
        .contentShape(Rectangle())
    }
}

/// The panel window: borderless, never activates Murmur (the app you were typing in stays in
/// front), but takes the keyboard so Esc and the ⌘ shortcuts work. Built once and kept, so it
/// opens instantly; it closes on Esc, on a click anywhere else, or after any action.
@MainActor
final class MenuPanelController: NSObject, NSWindowDelegate {
    let model: MenuModel
    private let actions: MenuActions
    private let panel: MenuWindow
    private let hosting: NSHostingView<MenuPanelRoot>
    private var mouseMonitor: Any?
    private var closedAt = Date.distantPast
    /// Called when the panel closes, so the menu bar icon stops looking pressed.
    var onClose: (() -> Void)?

    init(actions: MenuActions) {
        let model = MenuModel()
        self.model = model
        self.actions = actions
        hosting = NSHostingView(rootView: MenuPanelRoot(model: model, actions: actions))
        panel = MenuWindow(contentRect: NSRect(x: 0, y: 0, width: MenuPanelView.width, height: 400),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.contentView = hosting
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }
        panel.onKey = { [weak self] key in self?.handle(key) ?? false }
    }

    var isOpen: Bool { panel.isVisible }

    /// The window, for the screenshot tests.
    var window: NSWindow { panel }

    func toggle(under button: NSStatusBarButton) {
        if isOpen {
            close()
        } else if Date().timeIntervalSince(closedAt) > 0.25 {
            // A click on the icon that just closed the panel (by taking focus) must not reopen it.
            open(under: button)
        }
    }

    /// Up and left go back, down and right go forward, wrapping like a menu; the first press of
    /// an arrow lands on the first (or last) item. Return and Space press the highlighted item.
    /// Returns false for a key it leaves alone: Return or Space with nothing highlighted goes on to
    /// the control focused with Tab (Keyboard navigation).
    private func handle(_ key: MenuWindow.Key) -> Bool {
        let order = model.state.keyboardOrder
        guard !order.isEmpty else { return false }
        let current = model.highlighted.flatMap { order.firstIndex(of: $0) }
        switch key {
        case .down, .right:
            model.highlighted = order[current.map { ($0 + 1) % order.count } ?? 0]
        case .up, .left:
            model.highlighted = order[current.map { ($0 - 1 + order.count) % order.count } ?? order.count - 1]
        case .press:
            guard let item = model.highlighted else { return false }
            perform(item)
        }
        return true
    }

    private func perform(_ item: MenuItemID) {
        switch item {
        case .fix: actions.fix()
        case .dictation: actions.toggleDictation()
        case .meeting:
            switch model.state.meeting {
            case .idle: actions.startMeeting()
            case .recording: actions.stopMeeting()
            case .busy: break
            }
        case .liveTranscript: actions.showLiveMeeting()
        case .undo: actions.undo()
        case let .recent(id): actions.copyRecent(id)
        case .update: actions.installUpdate()
        case .library: actions.showLibrary()
        case .snippets: actions.showSnippets()
        case .words: actions.showWords()
        case .settings: actions.showSettings()
        case .quit: actions.quit()
        }
    }

    /// The panel's natural size for the current state and text size, measured on its own: the
    /// window's fittingSize would report the smallest size SwiftUI allows, not the size it wants.
    private func naturalSize() -> NSSize {
        let measure = NSHostingView(rootView: MenuPanelView(state: model.state, actions: MenuActions()).followsTextSize()
            .environment(\.animationsRunning, false))
        return measure.fittingSize
    }

    /// Fits the window to the content, up to the screen's height; past that, the middle scrolls.
    private func fittedSize(on screen: NSRect?) -> NSSize {
        var size = naturalSize()
        let room = (screen?.height ?? .greatestFiniteMagnitude) - 16
        model.scrollsBody = size.height > room
        size.height = min(size.height, room)
        return size
    }

    func open(under button: NSStatusBarButton?) {
        model.highlighted = nil
        var size = NSSize.zero
        var origin = NSPoint(x: 0, y: 0)
        if let button, let buttonWindow = button.window {
            let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
            let screen = (buttonWindow.screen ?? NSScreen.main)?.visibleFrame ?? anchor
            size = fittedSize(on: screen)
            origin.x = min(max(anchor.minX, screen.minX + 8), screen.maxX - size.width - 8)
            origin.y = anchor.minY - 5 - size.height
        } else {
            let screen = NSScreen.main?.visibleFrame
            size = fittedSize(on: screen)
            if let screen { origin = NSPoint(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 8) }
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = animate ? 0 : 1
        model.isOpen = true
        panel.makeKeyAndOrderFront(nil)
        if animate {
            let panel = panel
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    /// The content changed while open (a meeting started, a dictation went in): fit it, keeping the top edge.
    func fitContent() {
        guard isOpen else { return }
        // Next turn of the run loop, once SwiftUI has laid out the new state.
        Task { @MainActor [weak self] in
            guard let self, self.isOpen else { return }
            let size = self.fittedSize(on: self.panel.screen?.visibleFrame)
            let frame = self.panel.frame
            guard size != frame.size else { return }
            self.panel.setFrame(NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height),
                                display: true)
            self.panel.invalidateShadow()
        }
    }

    func close() {
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        guard isOpen else { return }
        closedAt = Date()
        panel.orderOut(nil)
        model.isOpen = false
        onClose?()
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }
}

/// Re-renders when the state changes; the actions never do.
struct MenuPanelRoot: View {
    @ObservedObject var model: MenuModel
    let actions: MenuActions

    var body: some View {
        // On a short screen the window is capped: the panel scrolls above a footer that stays put.
        MenuPanelView(state: model.state, actions: actions, scrollsBody: model.scrollsBody)
        .panelSurface()
        .followsTextSize()
        .environment(\.menuHighlight, model.highlighted)
        .environment(\.animationsRunning, model.isOpen)
        // Like a menu: the pointer moving takes over from the arrow keys.
        .onContinuousHover { _ in
            if model.highlighted != nil { model.highlighted = nil }
        }
    }
}

/// Takes the keyboard without activating Murmur. Esc closes it; the arrow keys move a highlight
/// through it and Return or Space presses the highlighted item, as in a menu. These are taken
/// before SwiftUI sees them, so they work without Keyboard navigation turned on.
private final class MenuWindow: NSPanel {
    enum Key { case up, down, left, right, press }
    var onCancel: (() -> Void)?
    /// Handles a key and says whether it did; a key it leaves goes on to the focused control.
    var onKey: ((Key) -> Bool)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           let key = Self.key(for: event.keyCode), onKey?(key) == true {
            return
        }
        super.sendEvent(event)
    }

    static func key(for code: UInt16) -> Key? {
        switch code {
        case 126: return .up
        case 125: return .down
        case 123: return .left
        case 124: return .right
        case 36, 76, 49: return .press   // Return, Enter, Space
        default: return nil
        }
    }
}
#endif
