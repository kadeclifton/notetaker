#if os(macOS)
import AppKit
import SwiftUI
import MurmurCore
import MurmurWidgetViews

// The Settings window: its controller and model, the sidebar of pages, and the pieces the pages
// share. Each page lives in its own file: SettingsGeneral, SettingsSpeech, SettingsWriting,
// SettingsSnippets, SettingsMeetings and SettingsAbout.

/// The settings people change most, without editing the settings file.
@MainActor
final class SettingsWindowController {
    let model: SettingsModel
    private var window: NSWindow?

    /// Room for the sidebar plus the pages at their usual width; the window can be made larger.
    static let size = CGSize(width: 780, height: 560)
    static let minSize = CGSize(width: 680, height: 460)

    init(controller: DictationController) {
        model = SettingsModel(controller: controller)
    }

    func show(tab: SettingsTab? = nil) {
        if let tab { model.tab = tab }
        model.refresh()
        if window == nil {
            // A plain titled window hosting a plain HStack: a NavigationSplitView with its title and
            // toolbar bridged into an AppKit window can draw nothing at all.
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "Murmur Settings"
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            window.contentMinSize = Self.minSize
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("MurmurSettings")
            if window.frame.origin == .zero { window.center() }
            self.window = window
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.model.cancelShortcutCapture() }
            }
        }
        NSApp.bringToFront()
        window?.makeKeyAndOrderFront(nil)
        // The sidebar's search field would otherwise take focus by itself and look active.
        window?.makeFirstResponder(nil)
    }

    /// Something changed (settings reloaded, a download finished): redraw if open, or minimized
    /// (so it is current when it comes back).
    func refresh() {
        guard let window, window.isVisible || window.isMiniaturized else { return }
        model.refresh()
    }
}

/// A snippet row with an identity that survives typing in it.
struct SnippetDraft: Identifiable, Equatable {
    let id = UUID()
    var say: String
    var insert: String

    init(_ snippet: Snippet) {
        say = snippet.say
        insert = snippet.insert
    }

    var snippet: Snippet { Snippet(say: say, insert: insert) }
}

enum SettingsTab: String, CaseIterable {
    case general = "General"
    case speech = "Speech"
    case writing = "Writing"
    case snippets = "Snippets"
    case meetings = "Meetings"
    case about = "About"

    /// White on the tile's color, like System Settings.
    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .speech: return "mic.fill"
        case .writing: return "sparkles"
        case .snippets: return "text.badge.plus"
        case .meetings: return "person.2.wave.2.fill"
        case .about: return "info"
        }
    }

    var color: Color {
        switch self {
        case .general: return .gray
        case .speech: return .red
        case .writing: return Theme.violet
        case .snippets: return .blue
        case .meetings: return .green
        case .about: return .indigo
        }
    }

    /// The line under the page's title.
    var subtitle: String {
        switch self {
        case .general: return "Your hotkey, the pill, and how Murmur starts."
        case .speech: return "How Murmur hears you: microphone, engine, language, and the words it should know."
        case .writing: return "Clean Up and Compose: which models write for you, and how long they stay loaded."
        case .snippets: return "Say a short phrase, get a whole block of text."
        case .meetings: return "Notes for your calls: transcripts, summaries and the shortcut."
        case .about: return "Version, updates, help, and the settings file."
        }
    }

    /// Words the sidebar search finds the page by, besides its name and subtitle.
    var keywords: [String] {
        switch self {
        case .general: return ["hotkey", "shortcut", "fn", "key", "paste last", "stats", "words", "launch at login",
                               "startup", "sounds", "pill", "position", "dictation on", "off", "text size", "larger text",
                               "font", "accessibility", "bigger"]
        case .speech: return ["microphone", "mic", "input", "engine", "whisper", "apple", "groq", "openai", "language",
                              "model", "memory", "unload", "vocabulary", "corrections", "fix a word", "transcription"]
        case .writing: return ["clean up", "cleanup", "compose", "ollama", "lm studio", "llm", "model", "library",
                               "neural engine", "summaries", "keep loaded"]
        case .snippets: return ["text replacement", "phrase", "insert", "signature", "email", "scratch that"]
        case .meetings: return ["call", "zoom", "facetime", "teams", "meet", "transcript", "summary", "audio",
                                "offer", "notes", "shortcut", "live transcript"]
        case .about: return ["version", "update", "beta", "release notes", "what's new", "diagnostics", "help",
                             "setup", "settings file", "api keys", "reload", "remove", "uninstall", "privacy", "problem"]
        }
    }

    func matches(_ query: String) -> Bool {
        let words = query.lowercased().split(separator: " ").map(String.init)
        let haystack = ([rawValue, subtitle] + keywords).joined(separator: " ").lowercased()
        return words.allSatisfy { haystack.contains($0) }
    }
}

/// A page's icon: a white symbol on a colored rounded square, with a soft shadow under it.
struct SettingsIcon: View {
    let tab: SettingsTab
    var size: CGFloat = 20

    var body: some View {
        IconTile(symbol: tab.symbol, color: tab.color, size: size)
            .shadow(color: .black.opacity(0.12), radius: size * 0.04, y: size * 0.03)
    }
}

/// The top of each page: its icon, name and what it is for, as in System Settings.
struct PageHeader: View {
    let tab: SettingsTab

    var body: some View {
        VStack(spacing: Theme.Space.xsPlus) {
            // The same size on every page, so nothing below jumps when you switch.
            if tab == .about {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44).padding(-2)
                    .accessibilityHidden(true)
            } else {
                SettingsIcon(tab: tab, size: 40)
            }
            Text(tab.rawValue).themeFont(.title)
            Text(tab.subtitle)
                .themeFont(.callout)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .lineLimit(2, reservesSpace: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Space.xs)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

@MainActor
final class SettingsModel: ObservableObject {
    let controller: DictationController
    @Published var tab: SettingsTab = .general
    /// Bumped to redraw from the controller's state.
    @Published private(set) var revision = 0
    /// Snippets as edited in the window; saved with Save.
    @Published var snippets: [SnippetDraft] = []
    /// What the settings file had when `snippets` was last loaded.
    private var loadedSnippets: [Snippet] = []
    var snippetsChanged: Bool { snippets.map(\.snippet) != loadedSnippets }
    /// The hotkey or one of the two shortcuts, for the key Settings is waiting for.
    enum ShortcutTarget: Equatable { case hotkey, pasteLast, meeting }
    /// Which key Settings is waiting for you to press, if any.
    @Published private(set) var listeningFor: ShortcutTarget?
    var listeningForHotkey: Bool { listeningFor == .hotkey }
    @Published private(set) var hotkeyMessage: String?
    /// What to say under a shortcut while Settings waits for it, or why a key cannot be used.
    @Published private(set) var shortcutMessage: String?
    private var monitor: Any?
    private var pendingModifier: UInt16?
    private var sawKeyWithModifier = false
    /// Launch at login as macOS last said, read once per refresh rather than at every redraw.
    private(set) var launchAtLogin = false
    private(set) var loginNeedsApproval = false

    init(controller: DictationController) {
        self.controller = controller
    }

    func refresh() {
        // Unsaved edits are kept; otherwise show what the settings file says now.
        if !snippetsChanged, loadedSnippets != controller.snippets {
            loadedSnippets = controller.snippets
            snippets = loadedSnippets.map(SnippetDraft.init)
        }
        let login = LoginItem.state()
        launchAtLogin = login.enabled
        loginNeedsApproval = login.needsApproval
        revision += 1
    }

    /// A switch for a true/false key in the settings file: it shows the loaded value, and
    /// flipping it writes the file, which reloads the settings.
    func fileSetting(_ section: String, _ key: String, _ value: KeyPath<Config, Bool>) -> Binding<Bool> {
        let controller = self.controller
        return Binding(get: { controller.config[keyPath: value] }, set: { on in
            controller.editSettings(section, key, json: on ? "true" : "false") { $0[keyPath: value] == on }
        })
    }

    // MARK: Snippets

    /// The first row that cannot be saved, as a message for the Snippets tab.
    var snippetProblem: String? {
        snippets.lazy.map(\.snippet).filter { !($0.say.isEmpty && $0.insert.isEmpty) }
            .compactMap(VoiceCommands.problem(with:)).first
    }

    func saveSnippets() {
        guard snippetProblem == nil else { return }
        controller.setSnippets(snippets.map(\.snippet))
        loadedSnippets = controller.snippets
        snippets = loadedSnippets.map(SnippetDraft.init)
    }

    func removeSnippet(_ id: UUID) {
        snippets.removeAll { $0.id == id }
        saveSnippets()
    }

    // MARK: Hotkey and shortcut pickers

    /// Listens for the next key: every key goes to the picker, not the window, until one is chosen or Esc.
    func startShortcutCapture(_ target: ShortcutTarget) {
        if listeningFor != nil { cancelShortcutCapture() }
        listeningFor = target
        pendingModifier = nil
        sawKeyWithModifier = false
        if target == .hotkey {
            hotkeyMessage = "Press the key (or shortcut) to use. Esc cancels."
            controller.pauseHotkey()
        } else {
            shortcutMessage = "Press the new shortcut, with ⌃, ⌥ or ⌘. Esc cancels."
            controller.pauseShortcuts()
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            // Local monitors run on the main thread.
            let type = event.type
            let keyCode = event.keyCode
            let flags = UInt64(event.modifierFlags.rawValue)
            MainActor.assumeIsolated { self?.handle(type: type, keyCode: keyCode, flags: flags) }
            return nil
        }
    }

    /// Stops waiting for a key, for the hotkey or a shortcut alike, and keeps what was set.
    func cancelShortcutCapture() {
        guard let target = listeningFor else { return }
        finishShortcutCapture()
        hotkeyMessage = nil
        shortcutMessage = nil
        if target == .hotkey { controller.resumeHotkey() } else { controller.resumeShortcuts() }
    }

    /// Turns a shortcut off.
    func clearShortcut(_ target: ShortcutTarget) {
        if listeningFor != nil { cancelShortcutCapture() }
        switch target {
        case .pasteLast: controller.setPasteLastShortcut("")
        case .meeting: controller.setMeetingShortcut("")
        case .hotkey: return
        }
        refresh()
    }

    private func finishShortcutCapture() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        listeningFor = nil
    }

    /// The hotkey: a modifier pressed and released alone picks that modifier; any key picks a
    /// shortcut. The other shortcuts need ⌃, ⌥ or ⌘ with a key.
    private func handle(type: NSEvent.EventType, keyCode: UInt16, flags: UInt64) {
        guard let target = listeningFor else { return }
        if type == .keyDown {
            if keyCode == 53 {
                cancelShortcutCapture()
                return
            }
            pendingModifier = nil
            sawKeyWithModifier = true
            let modifiers = ShortcutModifiers(eventFlags: flags)
            if target != .hotkey, modifiers.isDisjoint(with: [.control, .option, .command]) {
                shortcutMessage = "Add ⌃, ⌥ or ⌘, so the key still types normally everywhere else."
                return
            }
            guard let name = HotkeySpec.configName(keyCode: Int64(keyCode), modifiers: modifiers, modifierOnly: false) else {
                if target == .hotkey {
                    hotkeyMessage = "That key can't be the hotkey. Add ⌃, ⌥ or ⌘, or pick a modifier or F-key."
                } else {
                    shortcutMessage = "That key can't be used. Try another."
                }
                return
            }
            choose(name)
            return
        }
        // flagsChanged: only the hotkey can be a modifier on its own.
        guard target == .hotkey, let key = ModifierKey.allCases.first(where: { $0.keyCode == Int64(keyCode) }) else { return }
        if key.isDown(flags: flags) {
            pendingModifier = keyCode
            sawKeyWithModifier = false
        } else if pendingModifier == keyCode, !sawKeyWithModifier,
                  let name = HotkeySpec.configName(keyCode: Int64(keyCode), modifiers: [], modifierOnly: true) {
            choose(name)
        }
    }

    private func choose(_ name: String) {
        guard let target = listeningFor else { return }
        finishShortcutCapture()
        hotkeyMessage = nil
        shortcutMessage = nil
        switch target {
        case .hotkey: controller.setHotkey(name)
        case .pasteLast: controller.setPasteLastShortcut(name)
        case .meeting: controller.setMeetingShortcut(name)
        }
        refresh()
    }
}

private struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @State private var query = ""

    private var matches: [SettingsTab] {
        query.isEmpty ? SettingsTab.allCases : SettingsTab.allCases.filter { $0.matches(query) }
    }

    /// A sidebar with every section named and searchable, like System Settings, rather than a tab
    /// bar whose icons can end up folded behind a » button.
    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                SearchField(text: $query, prompt: "Search")
                    .padding(.horizontal, Theme.Space.sPlus)
                    .padding(.top, Theme.Space.sPlus)
                    .padding(.bottom, Theme.Space.xs)
                List(selection: Binding(get: { model.tab }, set: { if let tab = $0 { model.tab = tab } })) {
                    ForEach(matches, id: \.self) { tab in
                        Label { Text(tab.rawValue) } icon: { SettingsIcon(tab: tab) }
                            .tag(tab)
                    }
                }
                .listStyle(.sidebar)
                .overlay {
                    // The same "no results" as the Library's searches.
                    if matches.isEmpty { ContentUnavailableView.search(text: query) }
                }
            }
            .frame(width: 210)
            Divider()
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(minWidth: SettingsWindowController.minSize.width, minHeight: SettingsWindowController.minSize.height)
        .tint(Theme.accent)
        .followsTextSize()
        // Searching jumps to the first page that has it, unless the open page does.
        .onChange(of: query) { _, _ in
            if let first = matches.first, !matches.contains(model.tab) { model.tab = first }
        }
    }

    @ViewBuilder
    private var page: some View {
        switch model.tab {
        case .general: GeneralTab(model: model)
        case .speech: SpeechTab(model: model)
        case .writing: WritingTab(model: model)
        case .snippets: SnippetsTab(model: model)
        case .meetings: MeetingsTab(model: model)
        case .about: AboutTab(model: model)
        }
    }
}

// MARK: - Pieces several pages use

/// A shortcut you set by pressing it: its keys, Change and Turn Off.
struct ShortcutField: View {
    let title: String
    let name: String?
    let target: SettingsModel.ShortcutTarget
    @ObservedObject var model: SettingsModel
    let note: String

    private var listening: Bool { model.listeningFor == target }

    var body: some View {
        LabeledContent(title) {
            HStack {
                KeyCap(listening ? "Press keys…" : (name ?? "Off"), size: .large, highlighted: listening)
                    .foregroundStyle(name == nil && !listening ? Theme.secondaryText : Color.primary)
                if listening {
                    Button { model.cancelShortcutCapture() } label: { Text("Cancel").themeFont(.body) }
                } else {
                    Button { model.startShortcutCapture(target) } label: { Text("Change…").themeFont(.body) }
                    if name != nil { Button { model.clearShortcut(target) } label: { Text("Turn Off").themeFont(.body) } }
                }
            }
        }
        Text(listening ? (model.shortcutMessage ?? note) : note)
            .themeFont(.caption)
            .foregroundStyle(Theme.secondaryText)
    }
}

/// "Clean up plain fn too": the hotkey alone cleans up, as hotkey + ⌃ does. On General and
/// Writing; only for a hotkey that has modes, and only while plain is dictate or clean up.
struct PlainCleanupToggle: View {
    let controller: DictationController

    var body: some View {
        Toggle("Clean up plain \(controller.hotkeyDescription) too", isOn: Binding(
            get: { controller.plainMode == .clean },
            set: { controller.setPlainMode($0 ? .clean : .dictate) }))
            .disabled(![.dictate, .clean].contains(controller.plainMode))
    }
}
#endif
