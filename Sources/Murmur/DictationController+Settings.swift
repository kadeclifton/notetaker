#if os(macOS)
import AppKit
import MurmurCore

/// Changes made from the menu and Settings: each is written into the settings file (its comments
/// kept), then applied.
extension DictationController {
    /// Writes one change into the settings file. On failure, says so (`fallback` tells you what to
    /// edit by hand) and returns false.
    func writeSettings(_ fallback: String, _ edit: () throws -> Bool) -> Bool {
        do {
            _ = try Config.loadOrCreate(at: AppPaths.configFile)
            if try edit() { return true }
            fail(fallback)
        } catch {
            fail("Could not update the settings file: \(error)")
        }
        return false
    }

    /// Sections whose settings take effect without restarting anything (see `applyLiveSettings`).
    private static let liveSections: Set<String> = ["feedback", "meeting", "updates"]

    /// Changes one setting in the settings file and applies it. False if it could not be written.
    @discardableResult
    func editSettings(_ section: String, _ key: String, json: String, verify: (Config) -> Bool) -> Bool {
        let written = writeSettings("Could not change \(section).\(key) in the settings file. Edit it by hand, then Reload Settings.", {
            try ConfigFileEdit.set(section, key, json: json, in: AppPaths.configFile, verify: verify)
        })
        guard written else { return false }
        if Self.liveSections.contains(section), key != "shortcut" { applyLiveSettings() } else { reloadConfig() }
        return true
    }

    /// Sets what the hotkey does on its own (the menu offers dictate or clean).
    func setPlainMode(_ mode: DictationMode) {
        editSettings("modes", "hotkey", json: ConfigFileEdit.quoted(mode.rawValue)) { $0.modes.hotkey == mode }
    }

    // MARK: Compose model

    /// The compose model pinned in the settings, or "" for automatic.
    var composeModelSetting: String { config.compose.model }

    /// Local models that can write, for the Compose model picker. Empty without Ollama or LM Studio,
    /// or when compose uses a hosted API.
    var composeModelChoices: [String] {
        guard let local = localLLM, [.auto, .local].contains(config.compose.provider),
              config.compose.provider == .local || composerName.hasPrefix(local.server) else { return [] }
        return local.models.filter { name in
            let lower = name.lowercased()
            return !LocalLLM.nonChatMarkers.contains { lower.contains($0) }
        }
    }

    /// What Automatic picks on this Mac.
    var automaticComposeModel: String? { localLLM?.pickModel(for: .compose) }

    func composeModelSize(_ name: String) -> String? { localLLM?.sizeDescription(of: name) }

    /// A better model to pull for Compose, when Ollama is in use and this Mac could run one.
    var composeSuggestion: String? {
        guard let local = localLLM, local.isOllama, !composeModelChoices.isEmpty else { return nil }
        let suggested = LocalLLM.suggestedComposeModel()
        return local.models.contains(suggested) ? nil : suggested
    }

    func setComposeModel(_ model: String) {
        editSettings("compose", "model", json: ConfigFileEdit.quoted(model)) { $0.compose.model == model }
    }

    // MARK: Files

    /// The API keys file (.env in the settings folder), created from a template that explains each
    /// key the first time.
    func openAPIKeys() {
        let url = AppPaths.envFile
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.createFile(atPath: url.path, contents: Data(APIKeysFile.template.utf8),
                                               attributes: [.posixPermissions: 0o600]) {
                fail("Could not create \(url.path).")
                return
            }
        }
        _ = protectAPIKeysFile()
        // .env has no default app; open it as plain text.
        NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                configuration: NSWorkspace.OpenConfiguration())
    }

    /// The API keys file holds secrets, so it stays readable by you alone however it was made
    /// (copied from .env.example, written by hand). Returns what went wrong, if anything.
    func protectAPIKeysFile() -> String? {
        let path = AppPaths.envFile.path
        guard let mode = (try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions] as? Int,
              mode & 0o077 != 0 else { return nil }
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
            return nil
        } catch {
            return "\(path) can be read by other users of this Mac, and Murmur could not change that: \(error)"
        }
    }

    func openLibraryFolder() {
        let folder = LibraryStore(config: config.compose).folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    // MARK: Shortcuts

    /// Sets the paste-last-again shortcut ("ctrl+option+v"), or turns it off with "".
    func setPasteLastShortcut(_ name: String) {
        // A successful change reloads, which registers the shortcuts Settings paused; otherwise
        // register the old ones again.
        if !editSettings("insertion", "pasteLastShortcut", json: ConfigFileEdit.quoted(name),
                         verify: { $0.insertion.pasteLastShortcut == name }) {
            resumeShortcuts()
        }
    }

    /// Sets the Meeting Notes shortcut ("ctrl+option+m"), or turns it off with "".
    func setMeetingShortcut(_ name: String) {
        if !editSettings("meeting", "shortcut", json: ConfigFileEdit.quoted(name), verify: { $0.meeting.shortcut == name }) {
            resumeShortcuts()
        }
    }

    func setHotkey(_ name: String) {
        do {
            _ = try HotkeySpec.parse(name)
        } catch {
            resumeHotkey()
            fail("\(error)")
            return
        }
        let written = writeSettings("Could not change the hotkey in the settings file. Edit \"hotkey\" by hand.", {
            try ConfigFileEdit.setHotkey(name, in: AppPaths.configFile)
        })
        if written {
            reloadConfig()
            flash("Hotkey: \(hotkeyDescription)")
        } else {
            resumeHotkey()
        }
    }

    // MARK: Snippets

    var snippets: [Snippet] { config.snippets }

    func setSnippets(_ snippets: [Snippet]) {
        let clean = snippets
            .map { Snippet(say: $0.say.trimmingCharacters(in: .whitespacesAndNewlines), insert: $0.insert) }
            .filter { !$0.say.isEmpty }
        if writeSettings("Could not save snippets to the settings file. Edit \"snippets\" by hand.", {
            try ConfigFileEdit.setSnippets(clean, in: AppPaths.configFile)
        }) {
            reloadConfig()
        }
    }

    /// Nil when saved, else what is wrong with it.
    @discardableResult
    func addSnippet(_ snippet: Snippet) -> String? {
        if let problem = VoiceCommands.problem(with: snippet) { return problem }
        // Saying the same phrase again replaces its text.
        let key = VoiceCommands.normalize(snippet.say)
        setSnippets(snippets.filter { VoiceCommands.normalize($0.say) != key } + [snippet])
        return nil
    }

    /// From the menu: types the snippet into the app that was in front.
    func insertSnippet(_ snippet: Snippet) {
        let insertion = config.insertion
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        Task { [weak self] in
            guard let self else { return }
            let outcome = await self.inserter.insert(snippet.insert, config: insertion)
            if outcome == .inserted { self.noteInsertion(into: pid) }
            if let message = Self.insertionMessage(for: outcome) { self.flash(message) }
        }
    }

    // MARK: Vocabulary

    var vocabulary: [String] { config.transcription.vocabulary.filter { !$0.isEmpty } }

    func addVocabulary(_ word: String) {
        let clean = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !vocabulary.contains(clean) else { return }
        setVocabulary(vocabulary + [clean])
    }

    func removeVocabulary(_ word: String) {
        setVocabulary(vocabulary.filter { $0 != word })
    }

    private func setVocabulary(_ words: [String]) {
        if writeSettings("Could not change the vocabulary in the settings file. Edit transcription.vocabulary by hand.", {
            try ConfigFileEdit.setVocabulary(words, in: AppPaths.configFile)
        }) {
            reloadConfig()
        }
    }

    // MARK: Corrections

    /// "Always write X as Y" (transcription.corrections).
    var corrections: [Correction] { config.transcription.corrections }

    func addCorrection(heard: String, write: String) {
        let heard = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        let write = write.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !heard.isEmpty, !write.isEmpty, heard != write else { return }
        setCorrections(corrections.filter { $0.heard.caseInsensitiveCompare(heard) != .orderedSame }
                       + [Correction(heard: heard, write: write)])
    }

    func removeCorrection(_ correction: Correction) {
        setCorrections(corrections.filter { $0 != correction })
    }

    private func setCorrections(_ list: [Correction]) {
        if writeSettings("Could not change the corrections in the settings file. Edit transcription.corrections by hand.", {
            try ConfigFileEdit.setCorrections(list, in: AppPaths.configFile)
        }) {
            reloadConfig()
        }
    }

    // MARK: Language and engine

    /// transcription.language: "en", "auto" or another code.
    var speechLanguage: String { config.transcription.language.lowercased() }

    /// Picks the language. Whisper's Fastest and Balanced models only understand English, so another
    /// language switches to Most accurate (downloading it if needed); Apple's engine fetches it.
    func setSpeechLanguage(_ code: String) {
        editSettings("transcription", "language", json: ConfigFileEdit.quoted(code)) { $0.transcription.language == code }
        if SpeechLanguage.needsMultilingualModel(code), usesLocalWhisper, currentWhisperModel?.isEnglishOnly == true {
            selectWhisperModel(.turbo)
        }
        if config.transcription.engine == .apple { prepareAppleSpeech() }
    }

    var speechEngine: TranscriptionEngine { config.transcription.engine }

    func setSpeechEngine(_ engine: TranscriptionEngine) {
        editSettings("transcription", "engine", json: ConfigFileEdit.quoted(engine.rawValue)) { $0.transcription.engine == engine }
        if !usesLocalWhisper { WhisperServer.stopShared() }
        if engine == .apple { prepareAppleSpeech() }
    }

    /// The first time, macOS downloads the language's speech model; do it now rather than on the
    /// first dictation.
    private func prepareAppleSpeech() {
        let language = speechLanguage
        flash("Getting Apple's speech model ready…")
        Task { @MainActor [weak self] in
            do {
                try await AppleSpeech.prepare(language: language)
                self?.flash("Apple speech recognition is ready")
            } catch {
                self?.fail("\(error)")
            }
        }
    }
}
#endif
