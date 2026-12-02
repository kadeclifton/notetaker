#if os(macOS)
import AppKit
import MurmurCore

/// What happened to recent dictations: undo ("scratch that"), the Recent list, Paste Last Again,
/// and the murmur:// links the widget opens.
extension DictationController {
    // MARK: Undo

    /// What Undo, or saying "scratch that", did.
    enum UndoResult: Equatable {
        case undone
        case nothingToUndo
        /// The last dictation went into another app, and undo only works there.
        case otherApp

        var message: String {
            switch self {
            case .undone: return "Undone"
            case .nothingToUndo: return "Nothing to undo"
            case .otherApp: return "Switch back to where you dictated to undo"
            }
        }
    }

    /// How long after a dictation it can still be undone.
    private static let undoWindow: TimeInterval = 120

    /// Remembers where a dictation went: "scratch that" undoes it only there, and not long after.
    func noteInsertion(into pid: pid_t?) {
        lastInsertion = (pid, Date())
        // The setup window's Try It step ticks once one dictation has gone in anywhere.
        UserDefaults.standard.set(true, forKey: Self.firstDictationKey)
        onChange?()
    }

    static let firstDictationKey = "firstDictationWorked"

    var canUndoLastDictation: Bool {
        guard let last = lastInsertion else { return false }
        return Date().timeIntervalSince(last.date) < Self.undoWindow
    }

    /// Sends ⌘Z to the app the last dictation was pasted into.
    func undoLastDictation() -> UndoResult {
        guard canUndoLastDictation, let last = lastInsertion else { return .nothingToUndo }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard last.pid == nil || last.pid == front else { return .otherApp }
        lastInsertion = nil
        inserter.postUndo()
        onChange?()
        return .undone
    }

    // MARK: Recent

    /// Paste Last Again (⌃⌥V by default): the newest Recent item, where the cursor is.
    func pasteLastAgain() {
        guard let last = recent.items.first else {
            flash("Nothing dictated yet")
            return
        }
        let insertion = config.insertion
        Task { [weak self] in
            guard let self else { return }
            // The shortcut's ⌃⌥ are still down when it fires; paste once they are let go.
            await self.inserter.waitForModifiersReleased()
            let outcome = await self.inserter.insert(last.text, config: insertion)
            if let message = Self.insertionMessage(for: outcome) { self.flash(message) }
        }
    }

    var pasteLastShortcutName: String? {
        (try? HotkeySpec.parse(config.insertion.pasteLastShortcut))?.displayName
    }

    /// From the menu's Recent list.
    func copyRecent(_ id: UUID) {
        guard let item = recent.items.first(where: { $0.id == id }) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.text, forType: .string)
        flash("Copied")
    }

    // MARK: Links

    /// murmur:// links, which the desktop widget's buttons open.
    func open(_ url: URL) {
        switch MurmurLink.parse(url) {
        case .startMeeting?:
            if meeting == nil { startMeeting() }
            showLiveMeeting()
        case .stopMeeting?:
            stopMeeting()
        case .meeting?:
            if meeting != nil || meetingStatus != nil { showLiveMeeting() } else { showLibrary(section: .meetings) }
        case let .library(meetings)?:
            showLibrary(section: meetings ? .meetings : .compose)
        case let .settings(page)?:
            showSettings(tab: page.flatMap { name in SettingsTab.allCases.first { $0.rawValue.lowercased() == name } })
        case nil:
            NSLog("Murmur: ignored link %@", url.absoluteString)
        }
    }
}
#endif
