#if os(macOS)
import AppKit
import SwiftUI
import MurmurCore
import MurmurWidgetViews

/// The menu bar icon. A click opens Murmur's panel (MenuPanel); a right-click, a short classic menu.
@MainActor
final class StatusMenu: NSObject {
    private let controller: DictationController
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private lazy var panel: MenuPanelController = {
        let panel = MenuPanelController(actions: makeActions())
        panel.onClose = { [weak self] in self?.statusItem.button?.highlight(false) }
        return panel
    }()
    /// Pulses the wave while a dictation is being transcribed, cleaned up or composed.
    private var pulseTimer: Timer?
    private var pulseDim = false
    /// While a meeting records, the clock next to the icon, once a second. Nothing ticks otherwise.
    private var clockTimer: Timer?
    /// The bars in each style, drawn once.
    private var iconImages: [MenuBarIcon.Style: NSImage] = [:]
    /// What the button shows now, so it is only redrawn when that changes.
    private var shownIcon: Icon?

    /// The menu bar icon's look, apart from the meeting clock.
    private enum Icon: Equatable {
        case bars(MenuBarIcon.Style)
        case warning
    }

    init(controller: DictationController) {
        self.controller = controller
        super.init()
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(clicked)
            // Opens on press, like a menu, not on release.
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            // The meeting clock's digits all the same width, so the item does not change width (and
            // move the whole menu bar) every second.
            let size = button.font?.pointSize ?? NSFont.systemFontSize
            button.font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
        }
        updateIcon()
    }

    @objc private func clicked() {
        guard let button = statusItem.button else { return }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true {
            panel.close()
            showShortMenu(button)
            return
        }
        if !panel.isOpen {
            controller.menuWillOpen()
            panel.model.state = makeState()
        }
        panel.toggle(under: button)
        let open = panel.isOpen
        // After AppKit's own press handling, which would undo it.
        Task { @MainActor in button.highlight(open) }
    }

    /// Right-click: the few things people look for there.
    private func showShortMenu(_ button: NSStatusBarButton) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let dictation = item("Dictation", action: #selector(toggleEnabled), symbol: "mic")
        dictation.state = controller.enabled ? .on : .off
        menu.addItem(dictation)
        menu.addItem(.separator())
        menu.addItem(item("Library…", action: #selector(showLibrary), symbol: "books.vertical"))
        menu.addItem(item("Settings…", action: #selector(showSettingsWindow), key: ",", symbol: "gearshape"))
        menu.addItem(.separator())
        menu.addItem(item("Quit Murmur", action: #selector(quit), key: "q", symbol: "power"))
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 5), in: button)
    }

    /// Called on every change the controller reports; the button is only touched when what it shows
    /// changes, so most calls redraw nothing.
    func updateIcon() {
        // Murmur's own wave for its normal states; a warning symbol when something needs attention.
        let icon: Icon
        if controller.meeting != nil {
            icon = .bars(.recording)
        } else if !controller.enabled {
            icon = .bars(.off)
        } else if controller.isRecording {
            icon = .bars(.recording)
        } else if !controller.hotkeyIsListening || !controller.problems.isEmpty {
            icon = .warning
        } else if controller.isWorking {
            icon = .bars(pulseDim ? .off : .idle)
        } else {
            icon = .bars(.idle)
        }
        updatePulse()
        updateClock()
        if let button = statusItem.button {
            if icon != shownIcon {
                shownIcon = icon
                switch icon {
                case let .bars(style): button.image = barsImage(style)
                case .warning: button.image = symbol("exclamationmark.triangle")
                }
                button.imagePosition = .imageLeft
            }
            let label = controller.meeting != nil ? "Murmur, recording meeting notes"
                : controller.isRecording ? "Murmur, listening" : "Murmur"
            if button.accessibilityLabel() != label { button.setAccessibilityLabel(label) }
            let tip = controller.enabled ? "Murmur: " + controller.modesDescription : "Murmur is off"
            if button.toolTip != tip { button.toolTip = tip }
        }
        if panel.isOpen {
            let state = makeState()
            if state != panel.model.state {
                panel.model.state = state
                panel.fitContent()
            }
        }
    }

    private func updatePulse() {
        let working = controller.isWorking && controller.enabled && !controller.isRecording && controller.meeting == nil
        if working, pulseTimer == nil {
            pulseTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.pulseDim.toggle()
                    self.updateIcon()
                }
            }
        } else if !working, let timer = pulseTimer {
            timer.invalidate()
            pulseTimer = nil
            pulseDim = false
        }
    }

    /// The meeting's length next to the icon, to the second: from its start time, not from how
    /// often the recorder reports, so it never jumps.
    private func updateClock() {
        guard let meeting = controller.meeting else {
            clockTimer?.invalidate()
            clockTimer = nil
            setTitle("")
            return
        }
        setTitle(" " + MeetingTranscript.clock(meeting.elapsed))
        guard clockTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let meeting = self.controller.meeting else { return }
                self.setTitle(" " + MeetingTranscript.clock(meeting.elapsed))
            }
        }
        // A little slack lets macOS batch this wake-up with others.
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        clockTimer = timer
    }

    private func setTitle(_ title: String) {
        guard let button = statusItem.button, button.title != title else { return }
        button.title = title
    }

    private func barsImage(_ style: MenuBarIcon.Style) -> NSImage {
        if let image = iconImages[style] { return image }
        let image = MenuBarIcon.image(style)
        iconImages[style] = image
        return image
    }

    private func symbol(_ name: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Murmur")
        image?.isTemplate = true
        return image
    }

    // MARK: Panel

    private func makeState() -> MenuState {
        var state = MenuState()
        (state.status, state.statusColor) = headerStatus
        state.live = controller.isRecording || controller.meeting != nil
        state.working = controller.isWorking && !controller.isRecording
        if controller.needsSetup {
            state.fix = .setup
        } else if let problem = controller.problems.first {
            state.fix = .problem(problem)
        }
        state.dictationEnabled = controller.enabled
        state.hotkey = controller.hotkeyDescription
        state.hints = controller.modeHints.map { MenuState.Hint(keys: $0.keys, action: $0.action) }
        if let status = controller.meetingStatus {
            state.meeting = .busy(status)
        } else if let meeting = controller.meeting {
            state.meeting = .recording(since: meeting.startedAt, warning: meeting.warnings.last)
        }
        state.meetingShortcut = controller.meetingShortcutName
        let today = controller.stats.summary(lastDays: 1)
        state.wordsToday = today.words
        state.minutesSavedToday = Int(today.minutesSaved(typingAt: TypingSpeed.current()).rounded())
        state.week = controller.stats.wordsPerDay(last: 7)
        state.recent = controller.recent.items.map {
            MenuState.Recent(id: $0.id, text: $0.preview, date: $0.date, composed: $0.mode == .compose)
        }
        state.canUndo = controller.canUndoLastDictation
        switch controller.updater.state {
        case let .downloading(release): state.update = .downloading(tag: release.tag)
        case let .ready(release, _): state.update = .available(tag: release.tag, highlights: release.highlights, downloaded: true)
        case let .available(release): state.update = .available(tag: release.tag, highlights: release.highlights, downloaded: false)
        case let .installing(step): state.update = .installing(step)
        case .idle, .checking, .upToDate, .failed: state.update = .none
        }
        return state
    }

    private var headerStatus: (String, Color) {
        if controller.needsSetup { return ("Set Up", Theme.attention) }
        if !controller.problems.isEmpty { return ("Needs Attention", Theme.attention) }
        if controller.meeting != nil { return ("Recording", Theme.recording) }
        if controller.isRecording { return ("Listening", Theme.recording) }
        if !controller.enabled { return ("Off", Theme.inactive) }
        if controller.isWorking { return ("Working", Theme.accent) }
        return ("Ready", Theme.ready)
    }

    /// Each closes the panel first, so a dialog or the text it types lands where it should.
    private func makeActions() -> MenuActions {
        func run(_ body: @escaping @MainActor (StatusMenu) -> Void) -> () -> Void {
            { [weak self] in
                guard let self else { return }
                self.panel.close()
                body(self)
            }
        }
        var actions = MenuActions()
        actions.toggleDictation = { [weak self] in
            // Stays open: it is a switch, and the panel shows the new state at once.
            self?.controller.enabled.toggle()
        }
        actions.startMeeting = run { $0.controller.startMeeting() }
        actions.stopMeeting = run { $0.controller.stopMeeting() }
        actions.showLiveMeeting = run { $0.controller.showLiveMeeting() }
        actions.fix = run { menu in
            if menu.controller.needsSetup { menu.controller.showSetup() } else { menu.controller.showSettings(tab: .about) }
        }
        actions.copyRecent = { [weak self] id in
            self?.panel.close()
            self?.controller.copyRecent(id)
        }
        actions.undo = run { $0.undoLastDictation() }
        actions.showLibrary = run { $0.controller.showLibrary() }
        actions.showSettings = run { $0.controller.showSettings() }
        actions.quit = run { $0.quit() }
        actions.showSnippets = { [weak self] in self?.popUp(self?.snippetsMenu()) }
        actions.showWords = { [weak self] in self?.popUp(self?.vocabularyMenu()) }
        actions.installUpdate = run { $0.restartToUpdate() }
        actions.releaseNotes = run { $0.controller.updater.openReleasePage() }
        return actions
    }

    /// A menu at the pointer, over the panel; each item's action closes the panel first.
    /// Opened from the keyboard, it appears over the panel's footer instead, wherever the pointer is.
    private func popUp(_ menu: NSMenu?) {
        guard let menu else { return }
        var location = NSEvent.mouseLocation
        if NSApp.currentEvent?.type == .keyDown {
            let frame = panel.window.frame
            location = NSPoint(x: frame.midX - 60, y: frame.minY + 56)
        }
        menu.popUp(positioning: nil, at: location, in: nil)
    }

    /// Saved text: click one to type it where you are; say its phrase to do the same by voice.
    private func snippetsMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(item("Add Snippet…", action: #selector(addSnippet), symbol: "plus"))
        let snippets = controller.snippets
        if snippets.isEmpty {
            menu.addItem(info("Say a phrase, get saved text: \u{201C}my email\u{201D} → your address"))
        } else {
            menu.addItem(.separator())
            for (index, snippet) in snippets.enumerated() {
                let preview = snippet.insert.split(whereSeparator: \.isNewline).joined(separator: " ")
                let short = preview.count > 40 ? String(preview.prefix(37)) + "…" : preview
                let entry = item("\u{201C}\(snippet.say)\u{201D}  →  \(short)", action: #selector(insertSnippet(_:)))
                entry.representedObject = index
                entry.toolTip = "Click to type it, or say \u{201C}\(snippet.say)\u{201D} on its own"
                menu.addItem(entry)
            }
            menu.addItem(info("Click one to type it where you are"))
        }
        menu.addItem(.separator())
        menu.addItem(item("Edit Snippets…", action: #selector(editSnippets), symbol: "pencil"))
        return menu
    }

    /// Names and jargon Whisper should spell right, and words to always write differently.
    private func vocabularyMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(item("Add a Word…", action: #selector(addVocabularyWord), symbol: "plus"))
        let fix = item("Fix a Word…", action: #selector(addCorrection), symbol: "character.cursor.ibeam")
        fix.toolTip = "Always write a word it keeps getting wrong the way it should be."
        menu.addItem(fix)
        let words = controller.vocabulary
        if words.isEmpty {
            menu.addItem(info("Names and jargon Whisper keeps getting wrong"))
        } else {
            menu.addItem(.separator())
            for word in words {
                let entry = item(word, action: #selector(removeVocabularyWord(_:)))
                entry.representedObject = word
                entry.toolTip = "Click to remove"
                menu.addItem(entry)
            }
            menu.addItem(info("Click a word to remove it"))
        }
        return menu
    }

    private func item(_ title: String, action: Selector, key: String = "", symbol: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.image = symbol.flatMap(Self.icon)
        return item
    }

    private func info(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        if title.count > 90 {
            item.toolTip = title
            item.title = String(title.prefix(87)) + "…"
        }
        return item
    }

    /// An SF Symbol sized for a menu row; macOS tints it with the row's text.
    private static func icon(_ name: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .regular))
        image?.isTemplate = true
        return image
    }

    // MARK: Actions

    @objc private func toggleEnabled() {
        panel.close()
        controller.enabled.toggle()
    }

    /// One click, no questions, unless a meeting is recording: it would be saved without its summary.
    private func restartToUpdate() {
        guard let release = controller.updater.available else { return }
        if controller.meeting != nil {
            let alert = NSAlert()
            alert.messageText = "Restart to update now?"
            alert.informativeText = "The meeting being recorded is saved first, without its summary."
            alert.addButton(withTitle: "Restart to Update")
            alert.addButton(withTitle: "Later")
            NSApp.bringToFront()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        controller.updater.install(release)
    }

    @objc private func addVocabularyWord() {
        panel.close()
        let alert = NSAlert()
        alert.messageText = "Add to Vocabulary"
        alert.informativeText = "A name or term Whisper keeps misspelling, written the way it should appear."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "e.g. Kubernetes, Siobhan, Murmur"
        alert.accessoryView = field
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.bringToFront()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        controller.addVocabulary(field.stringValue)
    }

    /// "It writes … / Should be …": a correction applied to every dictation from now on.
    @objc private func addCorrection() {
        panel.close()
        let alert = NSAlert()
        alert.messageText = "Fix a Word"
        alert.informativeText = "From now on, whenever it writes the first, it writes the second instead."
        let heard = NSTextField(frame: NSRect(x: 0, y: 30, width: 260, height: 24))
        heard.placeholderString = "It writes, e.g. cloud code"
        let write = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        write.placeholderString = "Should be, e.g. Claude Code"
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 54))
        box.addSubview(heard)
        box.addSubview(write)
        heard.nextKeyView = write
        alert.accessoryView = box
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = heard
        NSApp.bringToFront()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        controller.addCorrection(heard: heard.stringValue, write: write.stringValue)
    }

    @objc private func removeVocabularyWord(_ sender: NSMenuItem) {
        panel.close()
        guard let word = sender.representedObject as? String else { return }
        controller.removeVocabulary(word)
    }

    @objc private func addSnippet() {
        panel.close()
        let alert = NSAlert()
        alert.messageText = "Add a Snippet"
        alert.informativeText = "Say the phrase on its own and the text is typed instead."
        let say = NSTextField(frame: NSRect(x: 0, y: 64, width: 300, height: 24))
        say.placeholderString = "When I say… (e.g. my email)"
        let text = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 56))
        text.placeholderString = "Type this (e.g. name@example.com)"
        text.usesSingleLineMode = false
        text.cell?.wraps = true
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 88))
        box.addSubview(say)
        box.addSubview(text)
        alert.accessoryView = box
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = say
        NSApp.bringToFront()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if let problem = controller.addSnippet(Snippet(say: say.stringValue, insert: text.stringValue)) {
            showAlert(problem)
        }
    }

    @objc private func insertSnippet(_ sender: NSMenuItem) {
        panel.close()
        guard let index = sender.representedObject as? Int, controller.snippets.indices.contains(index) else { return }
        controller.insertSnippet(controller.snippets[index])
    }

    @objc private func editSnippets() {
        panel.close()
        controller.showSettings(tab: .snippets)
    }

    @objc private func showSettingsWindow() {
        panel.close()
        controller.showSettings()
    }

    @objc private func undoLastDictation() {
        let result = controller.undoLastDictation()
        if result != .undone { showAlert(result.message + ".") }
    }

    @objc private func showLibrary() {
        panel.close()
        controller.showLibrary()
    }

    @objc private func quit() {
        Permissions.cancelReopen()
        NSApp.terminate(nil)
    }

    private func showAlert(_ text: String) {
        let alert = NSAlert()
        alert.messageText = "Murmur"
        alert.informativeText = text
        NSApp.bringToFront()
        alert.runModal()
    }
}
#endif
