#if os(macOS)
import AppKit
import SwiftUI
import MurmurCore
import MurmurWidgetViews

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
            // A plain titled window hosting a plain HStack: in 0.2.5 a NavigationSplitView with the
            // title and toolbar bridged into this window drew nothing at all.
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
                MainActor.assumeIsolated { self?.model.cancelHotkeyRecording() }
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        // The sidebar's search field would otherwise take focus by itself and look active.
        window?.makeFirstResponder(nil)
    }

    /// Something changed (settings reloaded, a download finished): redraw if open.
    func refresh() {
        guard window?.isVisible == true else { return }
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

/// A page's icon: a white symbol on a colored rounded square.
struct SettingsIcon: View {
    let tab: SettingsTab
    var size: CGFloat = 20

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
            .fill(tab.color.gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: tab.symbol)
                    .font(.system(size: size * 0.55, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .shadow(color: .black.opacity(0.12), radius: size * 0.04, y: size * 0.03)
            .accessibilityHidden(true)
    }
}

/// The top of each page: its icon, name and what it is for, as in System Settings.
private struct PageHeader: View {
    let tab: SettingsTab

    var body: some View {
        VStack(spacing: Theme.Space.xs + 2) {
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
    /// Which key Settings is listening for, if any: the hotkey or one of the two shortcuts.
    enum ShortcutTarget: Equatable { case hotkey, pasteLast, meeting }
    @Published private(set) var recording: ShortcutTarget?
    var recordingHotkey: Bool { recording == .hotkey }
    @Published private(set) var hotkeyMessage: String?
    /// What to say under a shortcut while it is recorded, or why a key cannot be used.
    @Published private(set) var shortcutMessage: String?
    private var monitor: Any?
    private var pendingModifier: UInt16?
    private var sawKeyWithModifier = false

    init(controller: DictationController) {
        self.controller = controller
    }

    func refresh() {
        // Unsaved edits are kept; otherwise show what the settings file says now.
        if !snippetsChanged, loadedSnippets != controller.snippets {
            loadedSnippets = controller.snippets
            snippets = loadedSnippets.map(SnippetDraft.init)
        }
        revision += 1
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

    func startHotkeyRecording() {
        startRecording(.hotkey)
    }

    /// Listens for the next key: every key goes to the picker, not the window, until one is chosen or Esc.
    func startRecording(_ target: ShortcutTarget) {
        if recording != nil { cancelHotkeyRecording() }
        recording = target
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

    func cancelHotkeyRecording() {
        guard let target = recording else { return }
        finishRecording()
        hotkeyMessage = nil
        shortcutMessage = nil
        if target == .hotkey { controller.resumeHotkey() } else { controller.resumeShortcuts() }
    }

    /// Turns a shortcut off.
    func clearShortcut(_ target: ShortcutTarget) {
        if recording != nil { cancelHotkeyRecording() }
        switch target {
        case .pasteLast: controller.setPasteLastShortcut("")
        case .meeting: controller.setMeetingShortcut("")
        case .hotkey: return
        }
        refresh()
    }

    private func finishRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
    }

    /// The hotkey: a modifier pressed and released alone picks that modifier; any key picks a
    /// shortcut. The other shortcuts need ⌃, ⌥ or ⌘ with a key.
    private func handle(type: NSEvent.EventType, keyCode: UInt16, flags: UInt64) {
        guard let target = recording else { return }
        if type == .keyDown {
            if keyCode == 53 {
                cancelHotkeyRecording()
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
        guard let target = recording else { return }
        finishRecording()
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
                    .padding(.horizontal, 10)
                    .padding(.top, 10)
                    .padding(.bottom, 4)
                List(selection: Binding(get: { model.tab }, set: { if let tab = $0 { model.tab = tab } })) {
                    ForEach(matches, id: \.self) { tab in
                        Label { Text(tab.rawValue) } icon: { SettingsIcon(tab: tab) }
                            .tag(tab)
                    }
                }
                .listStyle(.sidebar)
                .overlay {
                    if matches.isEmpty { Text("No Results").foregroundStyle(Theme.secondaryText) }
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

// MARK: - Tabs

private struct GeneralTab: View {
    @ObservedObject var model: SettingsModel
    @AppStorage(TextSize.defaultsKey) private var textSize = TextSize.standard.rawValue
    private var c: DictationController { model.controller }

    var body: some View {
        Form {
            Section { PageHeader(tab: .general) }
            Section {
                LabeledContent("Hotkey") {
                    HStack {
                        Text(model.recordingHotkey ? "Press a key…" : c.hotkeyDescription)
                            .themeFont(.keyLarge)
                            .padding(.horizontal, 10).padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 6)
                                .fill(model.recordingHotkey ? Theme.accent.opacity(0.28) : Theme.fillHover))
                        if model.recordingHotkey {
                            SizedButton("Cancel") { model.cancelHotkeyRecording() }
                        } else {
                            SizedButton("Change…") { model.startHotkeyRecording() }
                            if c.hotkeySetting != "fn" { SizedButton("Use fn") { c.setHotkey("fn") } }
                        }
                    }
                }
                if let message = model.hotkeyMessage {
                    Text(message).captionStyle()
                } else {
                    Text(c.hasModes
                         ? "Hold to talk, double-tap for hands-free. Add ⌃ to clean up, ⌃⌥ to compose."
                         : "A shortcut hotkey dictates only; pick a single modifier like fn or right ⌥ to get clean-up and compose too.")
                        .captionStyle()
                }
                if c.hasModes {
                    Toggle("Clean up plain \(c.hotkeyDescription) too", isOn: Binding(
                        get: { c.plainMode == .clean },
                        set: { c.setPlainMode($0 ? .clean : .dictate) }))
                        .disabled(![.dictate, .clean].contains(c.plainMode))
                }
            }
            Section {
                ShortcutField(title: "Paste last again", name: c.pasteLastShortcutName, target: .pasteLast, model: model,
                              note: "Types your last dictation again, wherever you are.")
            }
            StatsSection(controller: c)
            Section {
                Picker("Text size", selection: $textSize) {
                    ForEach(TextSize.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                Text("Makes the text larger everywhere in Murmur: its windows, the menu bar panel, the pill and the call banner. Changes at once.")
                    .captionStyle()
            }
            Section {
                Toggle("Dictation on", isOn: Binding(get: { c.enabled }, set: { c.enabled = $0 }))
                Toggle("Launch at login", isOn: Binding(get: { LoginItem.isEnabled }, set: { on in _ = try? LoginItem.set(on) }))
                if LoginItem.needsApproval {
                    InlineMessage(kind: .warning, text: "Approve Murmur in System Settings → General → Login Items.")
                }
                Toggle("Sounds", isOn: Binding(get: { c.config.feedback.sounds }, set: { on in
                    c.editSettings("feedback", "sounds", json: on ? "true" : "false") { $0.feedback.sounds == on }
                }))
                Toggle("Show the pill while recording", isOn: Binding(get: { c.config.feedback.pill }, set: { on in
                    c.editSettings("feedback", "pill", json: on ? "true" : "false") { $0.feedback.pill == on }
                }))
                Picker("Pill position", selection: Binding(get: { c.pillPosition }, set: { c.pillPosition = $0 })) {
                    ForEach(PillPosition.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .disabled(!c.config.feedback.pill)
            }
        }
        .formStyle(.grouped)
    }
}

private struct SpeechTab: View {
    @ObservedObject var model: SettingsModel
    @State private var newWord = ""
    @State private var newHeard = ""
    @State private var newWrite = ""
    private var c: DictationController { model.controller }

    var body: some View {
        Form {
            Section { PageHeader(tab: .speech) }
            Section {
                Picker("Microphone", selection: Binding(get: { c.microphoneUID ?? "" }, set: { c.setMicrophone($0.isEmpty ? nil : $0) })) {
                    Text("System Default" + (c.defaultMicrophoneName.map { " (\($0))" } ?? "")).tag("")
                    ForEach(c.microphones, id: \.uid) { Text($0.name).tag($0.uid) }
                }
                Picker("Speech recognition", selection: Binding(get: { c.speechEngine }, set: { c.setSpeechEngine($0) })) {
                    Text("Automatic").tag(TranscriptionEngine.auto)
                    Text("Whisper on this Mac").tag(TranscriptionEngine.local)
                    if SystemSpeech.isAvailable || c.speechEngine == .apple {
                        Text("Apple, built into macOS").tag(TranscriptionEngine.apple)
                    }
                    if c.speechEngine == .groq { Text("Groq").tag(TranscriptionEngine.groq) }
                    if c.speechEngine == .openai { Text("OpenAI").tag(TranscriptionEngine.openai) }
                }
                Text(Self.engineNote(c.speechEngine, appleAvailable: SystemSpeech.isAvailable))
                    .captionStyle()
                Picker("Language", selection: Binding(get: { c.speechLanguage }, set: { c.setSpeechLanguage($0) })) {
                    if !SpeechLanguage.choices.contains(where: { $0.code == c.speechLanguage }) {
                        Text(c.speechLanguage).tag(c.speechLanguage)
                    }
                    ForEach(SpeechLanguage.choices) { Text($0.name).tag($0.code) }
                }
                if SpeechLanguage.needsMultilingualModel(c.speechLanguage), c.usesLocalWhisper {
                    Text("Fastest and Balanced understand English only, so other languages use Most accurate.")
                        .captionStyle()
                }
                if c.usesLocalWhisper {
                    Picker("Speech model", selection: Binding(
                        get: { c.currentWhisperModel?.id ?? "" },
                        set: { id in if let option = WhisperModelOption.catalog.first(where: { $0.id == id }) { c.selectWhisperModel(option) } })) {
                        if c.currentWhisperModel == nil { Text("Custom").tag("") }
                        ForEach(WhisperModelOption.catalog, id: \.id) { option in
                            let installed = FileManager.default.fileExists(atPath: option.localURL().path)
                            Text(option.title + (installed ? "" : " · \(option.megabytes) MB download")).tag(option.id)
                        }
                    }
                    .disabled(c.downloader.isDownloading)
                    if case let .downloading(option, progress) = c.downloader.state {
                        ProgressView("Downloading \(option.title)…", value: progress)
                    }
                    NeuralEngineRow(controller: c, installer: c.coreML)
                    if c.keepsSpeechModelLoaded {
                        Picker("Free memory when idle", selection: Binding(get: { c.unloadAfterMinutes },
                                                                            set: { c.setUnloadAfterMinutes($0) })) {
                            if !Self.unloadChoices.contains(c.unloadAfterMinutes) {
                                Text("After \(Self.minutes(c.unloadAfterMinutes)) minutes").tag(c.unloadAfterMinutes)
                            }
                            Text("After 5 minutes").tag(5.0)
                            Text("After 15 minutes").tag(15.0)
                            Text("After 30 minutes").tag(30.0)
                            Text("Never").tag(0.0)
                        }
                        Text(c.unloadAfterMinutes > 0
                             ? "The speech model uses memory while loaded. It loads again when you press \(c.hotkeyDescription), so the first dictation after a break is about a second slower."
                             : "The speech model stays loaded while Murmur runs: every dictation starts instantly, and it keeps using memory.")
                            .captionStyle()
                    }
                }
                LabeledContent("Transcription", value: c.transcriberName)
                if let timing = c.lastTiming { LabeledContent("Last dictation", value: timing) }
            }
            Section("Vocabulary") {
                Text("Names and jargon Whisper keeps getting wrong, spelled the way they should appear.")
                    .captionStyle()
                HStack {
                    TextField("Add a word", text: $newWord).onSubmit(add)
                    Button("Add", action: add).disabled(newWord.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if c.vocabulary.isEmpty {
                    InlineEmptyState(symbol: "character.book.closed", text: "No words yet. Add a name or term above, spelled the way it should appear.")
                }
                ForEach(c.vocabulary, id: \.self) { word in
                    HStack {
                        Text(word)
                        Spacer()
                        Button { c.removeVocabulary(word) } label: { Image(systemName: "minus.circle") }
                            .accessibilityLabel("Remove \(word)")
                            .buttonStyle(.borderless)
                    }
                }
            }
            Section("Corrections") {
                Text("Words it keeps getting wrong, fixed in every dictation and meeting: \u{201C}cloud code\u{201D} → \u{201C}Claude Code\u{201D}.")
                    .captionStyle()
                HStack {
                    TextField("It writes", text: $newHeard).accessibilityLabel("What it writes")
                    Image(systemName: "arrow.right").foregroundStyle(Theme.secondaryText).accessibilityHidden(true)
                    TextField("Should be", text: $newWrite).accessibilityLabel("What it should be").onSubmit(addCorrection)
                    Button("Add", action: addCorrection)
                        .disabled(newHeard.trimmingCharacters(in: .whitespaces).isEmpty || newWrite.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if c.corrections.isEmpty {
                    InlineEmptyState(symbol: "character.cursor.ibeam", text: "No corrections yet. Add what it writes and what it should be.")
                }
                ForEach(c.corrections, id: \.self) { correction in
                    HStack {
                        Text(correction.heard).foregroundStyle(Theme.secondaryText)
                        Image(systemName: "arrow.right").foregroundStyle(Theme.secondaryText).accessibilityHidden(true)
                        Text(correction.write)
                        Spacer()
                        Button { c.removeCorrection(correction) } label: { Image(systemName: "minus.circle") }
                            .accessibilityLabel("Remove correction \(correction.heard)")
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private static let unloadChoices: [Double] = [5, 15, 30, 0]

    private static func minutes(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    private func add() {
        c.addVocabulary(newWord)
        newWord = ""
    }

    private func addCorrection() {
        c.addCorrection(heard: newHeard, write: newWrite)
        newHeard = ""
        newWrite = ""
    }

    static func engineNote(_ engine: TranscriptionEngine, appleAvailable: Bool) -> String {
        switch engine {
        case .auto: return "Groq or OpenAI if you added an API key, otherwise Whisper on this Mac."
        case .local: return "Whisper runs on this Mac with the speech model below. Best with names and vocabulary."
        case .apple:
            return appleAvailable
                ? "Built into macOS: no model to download, light on battery, no memory used while idle, and your words show as you talk. Vocabulary is Whisper's; corrections work with both."
                : "Needs macOS 26 or later. Pick Whisper on this Mac."
        case .groq, .openai: return "Sent to \(engine == .groq ? "Groq" : "OpenAI") with your API key."
        }
    }
}

/// Words dictated and typing time saved, counted on this Mac only.
private struct StatsSection: View {
    let controller: DictationController
    @State private var confirmReset = false

    var body: some View {
        let today = controller.stats.summary(lastDays: 1)
        let week = controller.stats.summary(lastDays: 7)
        let quarter = controller.stats.summary(lastDays: UsageStats.keepDays)
        let days = WidgetSnapshot.make(stats: controller.stats, lastMeeting: nil, meetingStarted: nil, hotkey: "").week.map(\.words)
        Section("Your dictation") {
            // Wide: the three numbers and the week; narrower: the numbers; narrowest: one under another.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: Theme.Space.m) {
                    tiles(today: today, week: week, quarter: quarter)
                    Spacer(minLength: Theme.Space.xs)
                    if days.contains(where: { $0 > 0 }) { WeekBars(week: days, height: 40) }
                }
                HStack(alignment: .bottom, spacing: Theme.Space.m) {
                    tiles(today: today, week: week, quarter: quarter)
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    tiles(today: today, week: week, quarter: quarter)
                }
            }
            .padding(.vertical, Theme.Space.xs)
            HStack {
                Text("Time saved compares your words with typing at \(Int(UsageStats.typingWPM)) words a minute, on this Mac only.")
                    .captionStyle()
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Reset") { confirmReset = true }.controlSize(.small).fixedSize()
            }
        }
        .confirmationDialog("Reset your dictation stats?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { controller.resetStats() }
        }
    }

    @ViewBuilder
    private func tiles(today: UsageStats.Summary, week: UsageStats.Summary, quarter: UsageStats.Summary) -> some View {
        StatTile(value: today.words.formatted(), label: "words today")
        StatTile(value: week.words.formatted(), label: "this week")
        StatTile(value: Self.saved(quarter.minutesSaved), label: "saved in 90 days")
    }

    /// "45 min", "3 h 20 min".
    static func saved(_ minutes: Double) -> String {
        let total = Int(minutes.rounded())
        return total >= 60 ? "\(total / 60) h \(total % 60) min" : "\(total) min"
    }
}

private struct StatTile: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .themeFont(.display)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label).captionStyle()
        }
        .frame(minWidth: 84, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A shortcut you set by pressing it: its keys, Change and Turn Off.
private struct ShortcutField: View {
    let title: String
    let name: String?
    let target: SettingsModel.ShortcutTarget
    @ObservedObject var model: SettingsModel
    let note: String

    private var listening: Bool { model.recording == target }

    var body: some View {
        LabeledContent(title) {
            HStack {
                Text(listening ? "Press keys…" : (name ?? "Off"))
                    .themeFont(.keyLarge)
                    .foregroundStyle(name == nil && !listening ? Theme.secondaryText : Color.primary)
                    .padding(.horizontal, 10).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6).fill(listening ? Theme.accent.opacity(0.28) : Theme.fillHover))
                if listening {
                    SizedButton("Cancel") { model.cancelHotkeyRecording() }
                } else {
                    SizedButton("Change…") { model.startRecording(target) }
                    if name != nil { SizedButton("Turn Off") { model.clearShortcut(target) } }
                }
            }
        }
        Text(listening ? (model.shortcutMessage ?? note) : note)
            .themeFont(.caption)
            .foregroundStyle(Theme.secondaryText)
    }
}

/// Cleanup (hotkey + ⌃) and Compose (hotkey + ⌃⌥): which models, and how long they stay loaded.
private struct WritingTab: View {
    @ObservedObject var model: SettingsModel
    private var c: DictationController { model.controller }

    var body: some View {
        Form {
            Section { PageHeader(tab: .writing) }
            Section("Clean up") {
                LabeledContent("Model", value: c.cleanerName)
                if c.hasModes {
                    Toggle("Clean up plain \(c.hotkeyDescription) too", isOn: Binding(
                        get: { c.plainMode == .clean },
                        set: { c.setPlainMode($0 ? .clean : .dictate) }))
                        .disabled(![.dictate, .clean].contains(c.plainMode))
                }
                if let ollama = c.cleanupOllamaModel {
                    Picker("Keep \(ollama) loaded", selection: Binding(get: { c.keepAlive }, set: { c.keepAlive = $0 })) {
                        ForEach(KeepAlive.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
            }
            Section("Compose") {
                LabeledContent("Model", value: c.composerName)
                let choices = c.composeModelChoices
                if !choices.isEmpty {
                    Picker("Compose model", selection: Binding(get: { c.composeModelSetting }, set: { c.setComposeModel($0) })) {
                        Text("Automatic" + (c.automaticComposeModel.map { " (\($0))" } ?? "")).tag("")
                        ForEach(choices, id: \.self) { name in
                            Text(name + (c.composeModelSize(name).map { " · \($0)" } ?? "")).tag(name)
                        }
                    }
                    Text("Automatic picks the best one that fits this Mac. Pick a smaller one if writing feels slow.")
                        .captionStyle()
                }
                if let suggestion = c.composeSuggestion {
                    HStack {
                        Text("Better for this Mac: \(suggestion)").themeFont(.callout)
                        Spacer()
                        Button("Copy \"ollama pull\"") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("ollama pull \(suggestion)", forType: .string)
                        }
                    }
                }
                HStack {
                    Button("Library…") { c.showLibrary() }
                    Button("Open Library Folder") { c.openLibraryFolder() }
                }
            }
            Section {
                LabeledContent("Meeting summaries", value: c.summaryName)
                Button("Look for Ollama or LM Studio Again") { c.detectLocalLLM() }
            }
        }
        .formStyle(.grouped)
    }
}

/// Core ML on or off for the current speech model.
private struct NeuralEngineRow: View {
    let controller: DictationController
    @ObservedObject var installer: CoreMLInstaller

    var body: some View {
        if controller.neuralEngineAvailable, let option = controller.currentWhisperModel {
            Toggle(isOn: Binding(get: { controller.neuralEngineOn || installer.isBusy },
                                 set: { controller.setNeuralEngine($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use the Neural Engine")
                    Text(controller.neuralEngineOn
                         ? "The speech encoder runs on the Neural Engine, leaving the GPU free."
                         : "Runs the speech encoder on Apple's Neural Engine: less GPU and battery. A \(option.coreMLMegabytes) MB download; the first load takes a minute or two.")
                        .captionStyle()
                }
            }
            switch installer.state {
            case let .downloading(progress):
                ProgressView("Downloading the Core ML encoder…", value: progress)
            case .unpacking:
                ProgressView("Unpacking…")
            case let .failed(message):
                InlineMessage(kind: .error, text: message)
            case .idle:
                EmptyView()
            }
        }
    }
}

private struct SnippetsTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section { PageHeader(tab: .snippets) }
            Section {
                Text("Say the phrase on its own, and the text is inserted instead. Say \u{201C}scratch that\u{201D} on its own to undo the last dictation.")
                    .captionStyle()
                if model.snippets.isEmpty {
                    InlineEmptyState(symbol: "text.badge.plus",
                                     text: "No snippets yet. Try \u{201C}my email\u{201D} → your address, or \u{201C}sign off\u{201D} → your signature.")
                } else {
                    HStack(spacing: Theme.Space.m) {
                        Text("When you say").frame(width: 150, alignment: .leading)
                        Text("Murmur types")
                        Spacer()
                    }
                    .themeFont(.captionStrong)
                    .foregroundStyle(Theme.secondaryText)
                    .accessibilityHidden(true)
                }
                ForEach($model.snippets) { $draft in
                    HStack(alignment: .center, spacing: Theme.Space.m) {
                        TextField("my email", text: $draft.say)
                            .textFieldStyle(.plain)
                            .labelsHidden()
                            .padding(.horizontal, Theme.Space.s - 2)
                            .padding(.top, Theme.Space.xs + 2)
                            .frame(width: 150, height: 48, alignment: .topLeading)
                            .background(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                                .fill(Color(nsColor: .textBackgroundColor)))
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                                .strokeBorder(Theme.stroke, lineWidth: 1))
                            .accessibilityLabel("Phrase to say")
                        TextEditor(text: $draft.insert)
                            .themeFont(.body)
                            .scrollContentBackground(.hidden)
                            .scrollIndicators(.never)
                            .padding(.horizontal, Theme.Space.xs)
                            .padding(.vertical, Theme.Space.xxs)
                            .frame(height: 48)
                            .background(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                                .fill(Color(nsColor: .textBackgroundColor)))
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                                .strokeBorder(Theme.stroke, lineWidth: 1))
                            .accessibilityLabel("Text to insert")
                        Button { model.removeSnippet(draft.id) } label: {
                            Image(systemName: "minus.circle.fill").font(.system(size: 15))
                                .foregroundStyle(Theme.secondaryText)
                        }
                        .buttonStyle(.borderless)
                        .help("Remove this snippet")
                        .accessibilityLabel(draft.say.isEmpty ? "Remove snippet" : "Remove snippet \(draft.say)")
                    }
                }
                Button { model.snippets.append(SnippetDraft(Snippet(say: "", insert: ""))) } label: {
                    Label("Add Snippet", systemImage: "plus")
                }
            }
            Section {
                HStack {
                    if let problem = model.snippetProblem {
                        InlineMessage(kind: .error, text: problem)
                    } else if model.snippetsChanged {
                        Text("Not saved yet").captionStyle()
                    } else {
                        Text("Saved").captionStyle()
                    }
                    Spacer()
                    Button("Save") { model.saveSnippets() }
                        .keyboardShortcut("s")
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.snippetsChanged || model.snippetProblem != nil)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct MeetingsTab: View {
    @ObservedObject var model: SettingsModel
    private var c: DictationController { model.controller }

    var body: some View {
        Form {
            Section { PageHeader(tab: .meetings) }
            Section {
                Toggle("Offer to take notes when a call starts", isOn: Binding(get: { c.config.meeting.offerWhenCallStarts }, set: { on in
                    c.editSettings("meeting", "offerWhenCallStarts", json: on ? "true" : "false") { $0.meeting.offerWhenCallStarts == on }
                }))
                Text("When Zoom, Teams, FaceTime, Slack or a browser starts using the microphone, Murmur asks. It never records without you saying yes.")
                    .captionStyle()
                Toggle("Offer to stop when the call ends", isOn: Binding(get: { c.config.meeting.offerToStopWhenCallEnds }, set: { on in
                    c.editSettings("meeting", "offerToStopWhenCallEnds", json: on ? "true" : "false") { $0.meeting.offerToStopWhenCallEnds == on }
                }))
                Toggle("Record the call's audio, not just my mic", isOn: Binding(get: { c.config.meeting.captureSystemAudio }, set: { on in
                    c.editSettings("meeting", "captureSystemAudio", json: on ? "true" : "false") { $0.meeting.captureSystemAudio == on }
                }))
                Toggle("Write a summary when it ends", isOn: Binding(get: { c.config.meeting.summarize }, set: { on in
                    c.editSettings("meeting", "summarize", json: on ? "true" : "false") { $0.meeting.summarize == on }
                }))
                LabeledContent("Summaries by", value: c.summaryName)
            }
            Section {
                ShortcutField(title: "Start or stop", name: c.meetingShortcutName, target: .meeting, model: model,
                              note: "Starts Meeting Notes from anywhere, and stops and summarizes them.")
            }
            Section {
                HStack {
                    Button("Meetings in Library…") { c.showLibrary(section: .meetings) }
                    Button("Open Folder") { c.openMeetingsFolder() }
                    if c.meeting != nil { Button("Live Transcript…") { c.showLiveMeeting() } }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct AboutTab: View {
    @ObservedObject var model: SettingsModel
    @State private var confirmRemove = false
    private var c: DictationController { model.controller }

    var body: some View {
        Form {
            Section { PageHeader(tab: .about) }
            Section {
                LabeledContent("Version", value: c.updater.currentVersion)
                Picker("Updates", selection: Binding(get: { c.config.updates.betaUpdates }, set: { beta in
                    c.editSettings("updates", "betaUpdates", json: beta ? "true" : "false") { $0.updates.betaUpdates == beta }
                })) {
                    Text("Release").tag(false)
                    Text("Beta").tag(true)
                }
                .pickerStyle(.segmented)
                Text(c.config.updates.betaUpdates
                     ? "Beta: new versions arrive first, before everyone else. They may have rough edges."
                     : "Release: tested versions only. Switch to Beta to try new ones early.")
                    .captionStyle()
                HStack {
                    Button("Check for Updates") { Task { await c.updater.check(userInitiated: true); model.refresh() } }
                        .disabled(c.updater.state == .checking)
                    if c.updater.state == .checking {
                        ProgressView().controlSize(.small)
                        Text("Checking…").captionStyle()
                    }
                    if let release = c.updater.available {
                        Button(c.updater.isReady ? "Restart to Update (\(release.tag))" : "Update to \(release.tag)") { c.updater.install(release) }
                            .buttonStyle(.borderedProminent)
                    }
                }
                if case .upToDate = c.updater.state { InlineMessage(kind: .success, text: "You have the latest version.") }
                if case let .failed(message) = c.updater.state { InlineMessage(kind: .error, text: message) }
                if let release = c.updater.available, !release.highlights.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("What's new in \(release.tag)").themeFont(.captionStrong)
                        ForEach(release.highlights, id: \.self) { Text("• " + $0).themeFont(.caption) }
                        Button("Full Release Notes…") { c.updater.openReleasePage() }
                            .buttonStyle(.link).themeFont(.caption).tint(Theme.accentText)
                    }
                }
            }
            Section {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Button("Copy Diagnostics") { c.copyDiagnostics() }
                    Text("Settings and status for a bug report. Nothing you dictated, no API keys.").captionStyle()
                }
                HStack {
                    Button("How to Use Murmur…") { c.showHowTo() }
                    Button("Setup…") { c.showSetup() }
                }
                HStack {
                    Button("Open Settings File") {
                        _ = try? Config.loadOrCreate(at: AppPaths.configFile)
                        NSWorkspace.shared.open(AppPaths.configFile)
                    }
                    Button("Open API Keys") { c.openAPIKeys() }
                    Button("Reload Settings") { c.reloadConfig() }
                }
                ForEach(c.problems, id: \.self) { problem in
                    InlineMessage(kind: .warning, text: problem)
                }
                if let failure = c.lastFailure {
                    Text("Last issue: " + failure).captionStyle().textSelection(.enabled)
                }
                HStack(spacing: Theme.Space.l) {
                    Link("Privacy", destination: URL(string: "https://github.com/kadeclifton/notetaker/blob/main/PRIVACY.md")!)
                    Link("Report a Problem", destination: URL(string: "https://github.com/kadeclifton/notetaker/issues/new/choose")!)
                }
                .themeFont(.callout)
                .tint(Theme.accentText)
            }
            Section {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Button("Remove Murmur…", role: .destructive) { confirmRemove = true }
                        .tint(Theme.errorText)
                        .foregroundStyle(Theme.errorText)
                    Text("Deletes Murmur, its settings, API keys, speech models and permissions.").captionStyle()
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Remove Murmur from this Mac?", isPresented: $confirmRemove) {
            Button("Remove Murmur", role: .destructive) { c.removeMurmur() }
        } message: {
            Text("Murmur moves to the Trash with its settings, API keys, speech models and permissions. Your Library and meeting notes in Documents stay.")
        }
    }
}
/// A button whose label follows the Text Size setting. The font goes on the label's Text: on
/// macOS 26 a grouped Form's button style sets a font of its own around the label, which wins over
/// a font set on the Button, so `.themeFont` on the Button left "Change…" at the default size.
private struct SizedButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    init(_ title: LocalizedStringKey, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) { Text(title).themeFont(.body) }
    }
}
#endif
