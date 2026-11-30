#if os(macOS)
import AppKit
import MurmurCore

/// Owns the whole flow: hotkey → microphone → transcription → cleanup → insertion.
@MainActor
final class DictationController {
    private(set) var config = Config()
    private var env: [String: String] = [:]
    private var machine = DictationStateMachine() {
        didSet { updateKeyWatching() }
    }
    private let hotkeys = HotkeyMonitor()
    private let recorder = AudioRecorder()
    private let inserter = TextInserter()
    private let pill = PillController()
    private var tickTimer: Timer?
    private var tapRetryTimer: Timer?
    private var hotkeySpec: HotkeySpec = .modifier(.fn)

    /// ⌃ / ⌃⌥ held with the hotkey during this recording; picks dictate, clean or compose.
    private var modeKeys: ModeKeys = .plain
    private var currentMode: DictationMode { config.modes.mode(for: modeKeys) }
    /// The last few insertions, for the menu's Recent list. Memory only.
    private(set) var recent = RecentDictations()
    /// "Transcribing" or "Cleaning up", for the pill while jobs run.
    private var processingStep = "Transcribing"
    /// Stops whisper-server after a stretch without dictation (transcription.whisperCpp.unloadAfterMinutes).
    private var idleTimer: Timer?

    private lazy var compose: ComposeController = {
        let compose = ComposeController(inserter: inserter)
        compose.onDelivered = { [weak self] text, outcome in
            self?.remember(text, mode: .compose)
            if outcome == .inserted { self?.noteInsertion(into: NSWorkspace.shared.frontmostApplication?.processIdentifier) }
            if outcome == .copiedOnly { self?.flash("Copied: no text field to paste into. Press ⌘V where you want it.") }
            if outcome == .passwordField { self?.flash(DictationController.passwordFieldMessage) }
        }
        compose.onSaved = { [weak self] in self?.library.refresh() }
        compose.onVisibilityChange = { [weak self] showing in self?.composeShowing = showing }
        compose.onMessage = { [weak self] message in self?.flash(message) }
        compose.onTiming = { [weak self] timing in
            self?.lastTiming = timing
            self?.onChange?()
        }
        return compose
    }()
    private let library = LibraryWindowController()
    private let widget = WidgetBridge()
    /// The newest meeting's notes, for the widget; read again when a meeting ends.
    private var widgetMeeting: MeetingFile?
    private var widgetMeetingRead = false
    private let callWatcher = CallWatcher()
    private let pasteLastShortcut = GlobalShortcut()
    private let meetingShortcut = GlobalShortcut()

    /// Transcriptions in flight. Each waits for the one before it before inserting, so text
    /// lands in the order it was dictated even when a later, shorter clip finishes first.
    private var jobs: [UUID: Task<Void, Never>] = [:] {
        didSet { updateKeyWatching() }
    }
    private var composeShowing = false {
        didSet { updateKeyWatching() }
    }
    private var lastJob: Task<Void, Never>?

    /// Sound and pill wait until a press has lasted longer than a tap, so fn+arrow and
    /// single taps stay silent. The microphone itself starts at once so no word is clipped.
    private var recordingAnnounced = false

    /// Problems worth showing in the menu (bad settings, missing model, last failure).
    var problems: [String] { setupProblems + (pipelineProblem.map { [$0] } ?? []) }
    private var setupProblems: [String] = []
    private var pipelineProblem: String?
    private(set) var lastFailure: String? {
        didSet { if let lastFailure, lastFailure != oldValue { recordError(lastFailure) } }
    }
    /// "0.4 s transcribe + 0.9 s cleanup (Ollama llama3.2:3b)", for the menu.
    private(set) var lastTiming: String?
    private(set) var transcriberName = "checking…"
    private(set) var cleanerName = "off"
    private(set) var composerName = "off"
    private(set) var summaryName = "off"

    /// Ollama or LM Studio, if one is running. Checked on launch, on reload and when the menu opens.
    private(set) var localLLM: LocalLLM?
    /// The Ollama model cleanup uses, if cleanup runs on Ollama. Kept loaded per `keepAlive`.
    private(set) var cleanupOllamaModel: String?

    /// How long Ollama keeps the cleanup model loaded. Set from the menu.
    var keepAlive: KeepAlive {
        get { KeepAlive(rawValue: UserDefaults.standard.string(forKey: "ollamaKeepAlive") ?? "") ?? .default }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "ollamaKeepAlive")
            keepCleanupModelLoaded()
            onChange?()
        }
    }

    /// The meeting being recorded, if any.
    private(set) var meeting: MeetingRecorder?
    /// "Starting…", "Summarizing…": shown in the menu while a meeting starts or wraps up.
    private(set) var meetingStatus: String?

    /// Called whenever something the menu shows has changed.
    var onChange: (() -> Void)?

    /// Downloads Whisper models for the setup window and Settings.
    let downloader = ModelDownloader()
    /// Offers and installs newer releases from GitHub.
    let updater = Updater()
    private lazy var setupWindow = SetupWindowController(controller: self)

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "enabled") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "enabled")
            if !newValue { cancelEverything() }
            onChange?()
        }
    }

    var isRecording: Bool { machine.isRecording }
    /// Transcribing, cleaning up or composing: the menu bar wave pulses.
    var isWorking: Bool { !jobs.isEmpty || compose.session?.isBusy == true }
    var hotkeyIsListening: Bool { hotkeys.isRunning }
    var hotkeyDescription: String { hotkeySpec.displayName }

    func start() {
        AppleSpeech.register()
        hotkeys.onInput = { [weak self] input, time in self?.handle(input, at: time) }
        hotkeys.onModifiers = { [weak self] modifiers in self?.modifiersChanged(modifiers) }
        downloader.onFinished = { [weak self] option in self?.useWhisperModel(option) }
        updater.onChange = { [weak self] in self?.onChange?() }
        callWatcher.isMurmurRecording = { [weak self] in
            guard let self else { return false }
            return self.machine.isRecording || self.meeting != nil || self.meetingStatus != nil
        }
        callWatcher.onAccept = { [weak self] in
            self?.startMeeting()
            self?.showLiveMeeting()
        }
        callWatcher.secondsSinceSpeech = { [weak self] in
            self?.meeting.map { Date().timeIntervalSince($0.lastSpeech) }
        }
        callWatcher.onStopMeeting = { [weak self] in self?.stopMeeting() }
        callWatcher.onNeverOfferStop = { [weak self] in
            self?.editSettings("meeting", "offerToStopWhenCallEnds", json: "false") { !$0.meeting.offerToStopWhenCallEnds }
            self?.flash("Won't ask again. Turn it back on in Settings → Meetings.")
        }
        callWatcher.onNeverAsk = { [weak self] in
            self?.editSettings("meeting", "offerWhenCallStarts", json: "false") { !$0.meeting.offerWhenCallStarts }
            self?.flash("Won't ask again. Turn it back on in Settings → Meetings.")
        }
        if Permissions.microphone == .notDetermined {
            Permissions.requestMicrophone { _ in
                Task { @MainActor [weak self] in self?.onChange?() }
            }
        }
        if !Permissions.accessibility { Permissions.promptAccessibility() }
        reloadConfig()
        if needsSetup { showSetup() } else { showHowToOnce() }
        updateWidget(urgent: true)
    }

    /// For the screenshot tests (`--snapshots`): these settings, with nothing started (no hotkey,
    /// whisper-server, update checks, model detection or shortcuts).
    func loadForSnapshots(_ config: Config) {
        self.config = config
        env = [:]
        machine = DictationStateMachine(timing: .init(config))
        hotkeySpec = (try? HotkeySpec.parse(config.hotkey)) ?? .modifier(.fn)
        pill.model.hotkeyName = hotkeySpec.displayName
        refreshModels()
    }

    /// Re-reads config.json and .env and re-installs the hotkey.
    func reloadConfig() {
        cancelEverything()
        setupProblems = []
        lastFailure = nil
        do {
            config = try Config.loadOrCreate(at: AppPaths.configFile)
        } catch {
            config = Config()
            setupProblems.append("\(error) Using defaults.")
        }
        env = DotEnv.load(from: AppPaths.envFile)
        machine = DictationStateMachine(timing: .init(config))

        do {
            hotkeySpec = try HotkeySpec.parse(config.hotkey)
        } catch {
            hotkeySpec = .modifier(.fn)
            setupProblems.append("Hotkey: \(error) Using fn.")
        }
        pill.model.hotkeyName = hotkeySpec.displayName

        refreshModels()
        // Load the Whisper model now, so the first dictation does not wait for it.
        if let server = (try? config.makeTranscriber(env: env) as? WhisperServerTranscriber)?.server {
            Task.detached { try? await server.ensureRunning() }
        }
        detectLocalLLM()
        installHotkey()
        scheduleIdleUnload()
        updater.configure(config.updates)
        callWatcher.setEnabled(config.meeting.offerWhenCallStarts)
        let shortcut = config.insertion.pasteLastShortcut
        if !pasteLastShortcut.register(shortcut, action: { [weak self] in self?.pasteLastAgain() }), !shortcut.isEmpty {
            setupProblems.append("insertion.pasteLastShortcut \"\(shortcut)\" is not a shortcut Murmur can use (it needs ⌃, ⌥ or ⌘ and a key, and no other app may own it).")
        }
        let meetingKeys = config.meeting.shortcut
        if !meetingShortcut.register(meetingKeys, action: { [weak self] in self?.toggleMeeting() }), !meetingKeys.isEmpty {
            setupProblems.append("meeting.shortcut \"\(meetingKeys)\" is not a shortcut Murmur can use (it needs ⌃, ⌥ or ⌘ and a key, and no other app may own it).")
        }
        onChange?()
    }

    /// Looks for Ollama / LM Studio again (they may have been started since).
    func detectLocalLLM() {
        Task { [weak self] in
            let found = await LocalLLM.detect()
            guard let self, found != self.localLLM else { return }
            self.localLLM = found
            self.refreshModels()
            self.onChange?()
        }
    }

    /// Builds the pipeline once so the menu shows what will be used and any setup problem.
    private func refreshModels() {
        pipelineProblem = nil
        let previousOllamaModel = cleanupOllamaModel
        cleanupOllamaModel = nil
        do {
            let pipeline = try DictationPipeline(config: config, env: env, local: localLLM)
            transcriberName = pipeline.transcriber.name
            cleanerName = pipeline.cleaner?.name
                ?? (config.cleanup.enabled ? "off (no API key or small local model)" : "off")
            cleanupOllamaModel = Self.ollamaModel(of: pipeline.cleaner)
        } catch {
            transcriberName = "not ready"
            // The same pipeline builds cleanup, so it waits on speech; say so rather than a bare dash.
            cleanerName = config.cleanup.enabled ? "not ready (set up speech first)" : "off"
            pipelineProblem = "\(error)"
        }
        do {
            composerName = try config.makeComposer(env: env, local: localLLM)?.name ?? "off (no API key or local model)"
        } catch {
            composerName = "not ready: \(error)"
        }
        let m = config.meeting
        let summary = m.summarize
            ? try? config.makeChatModel(provider: m.summaryProvider, model: m.summaryModel, baseURL: config.cleanup.baseURL,
                                        env: env, local: localLLM, purpose: .summary)
            : nil
        summaryName = summary?.name ?? (m.summarize ? "off (no API key or local model)" : "off")
        // A newly chosen cleanup model: load it now so the first dictation does not wait.
        if cleanupOllamaModel != previousOllamaModel { keepCleanupModelLoaded() }
    }

    private static func ollamaModel(of cleaner: TextCleaner?) -> String? {
        ((cleaner as? LLMCleaner)?.chat as? OllamaChat)?.model
    }

    /// Loads the cleanup model (if needed) and restarts its keep-loaded timer.
    private func keepCleanupModelLoaded() {
        guard let model = cleanupOllamaModel else { return }
        let keepAlive = self.keepAlive
        Task.detached { await LocalLLM.keepLoaded(model: model, for: keepAlive) }
    }

    // MARK: Meetings

    func startMeeting() {
        guard meeting == nil, meetingStatus == nil else { return }
        meetingStatus = "Starting…"
        onChange?()
        Task { [weak self] in
            guard let self else { return }
            // A local model may have been started since launch. Look while the recording starts
            // rather than before: only the summary at the end needs it.
            async let detected = LocalLLM.detect()
            do {
                let language = self.config.transcription.language.lowercased()
                let vocabulary = self.config.transcription.vocabulary.filter { !$0.isEmpty }
                let setup = MeetingRecorder.Setup(
                    config: self.config.meeting,
                    transcriber: try self.config.makeTranscriber(env: self.env),
                    language: language.isEmpty || language == "auto" ? nil : language,
                    prompt: vocabulary.isEmpty ? nil : vocabulary.joined(separator: ", ") + ".",
                    summarizer: self.meetingSummarizer(),
                    corrections: self.config.transcription.corrections)
                let recorder = try await MeetingRecorder.start(setup)
                recorder.onChange = { [weak self] in self?.onChange?() }
                recorder.onTimeLimit = { [weak self] in self?.stopMeeting() }
                self.meeting = recorder
                self.updateWidget(urgent: true)
                self.callWatcher.watchMeeting(self.config.meeting.offerToStopWhenCallEnds)
                self.play("Tink")
                self.flash("Meeting notes are recording")
            } catch {
                self.fail("Could not start meeting notes: \(error)")
                if Permissions.microphone == .denied { Permissions.open(.microphone) }
            }
            self.meetingStatus = nil
            self.onChange?()
            let found = await detected
            guard found != self.localLLM else { return }
            self.localLLM = found
            self.refreshModels()
            self.meeting?.summarizer = self.meetingSummarizer()
            self.onChange?()
        }
    }

    /// The model that writes a meeting's summary, or nil when summaries are off or none is set up.
    private func meetingSummarizer() -> ChatModel? {
        let m = config.meeting
        guard m.summarize else { return nil }
        return try? config.makeChatModel(provider: m.summaryProvider, model: m.summaryModel, baseURL: config.cleanup.baseURL,
                                         env: env, local: localLLM, purpose: .summary)
    }

    /// The Meeting Notes shortcut: starts notes, or stops and summarizes the meeting being recorded.
    func toggleMeeting() {
        guard meetingStatus == nil else { return }
        if meeting != nil { stopMeeting() } else { startMeeting() }
    }

    /// "⌃⌥M", or nil when meeting.shortcut is off.
    var meetingShortcutName: String? {
        (try? HotkeySpec.parse(config.meeting.shortcut))?.displayName
    }

    func stopMeeting(summarize: Bool = true, then: (@MainActor () -> Void)? = nil) {
        guard let meeting, meetingStatus == nil else {
            // Nothing to stop, or it is already finishing (the transcript is saved as it goes).
            then?()
            return
        }
        meetingStatus = "Finishing…"
        play("Pop")
        onChange?()
        Task { [weak self] in
            let url = await meeting.stop(summarize: summarize) { message in
                self?.meetingStatus = message
                if self?.config.feedback.pill == true { self?.pill.show(.status(message)) }
                self?.onChange?()
            }
            guard let self else { return }
            self.meeting = nil
            self.callWatcher.watchMeeting(false)
            self.scheduleIdleUnload()
            self.meetingStatus = nil
            self.library.refresh()
            self.widgetMeetingRead = false
            self.updateWidget(urgent: true)
            if self.config.feedback.pill {
                self.pill.done("Meeting notes saved", seconds: 1.6) { [weak self] in self?.refreshPill() }
            }
            self.onChange?()
            if let then {
                then()
            } else {
                NSWorkspace.shared.open(url)
            }
        }
    }

    // MARK: Setup

    /// True when dictation goes through whisper.cpp on this Mac (no Groq/OpenAI key in use).
    var usesLocalWhisper: Bool {
        switch config.transcription.engine {
        case .local: return true
        case .groq, .openai, .apple: return false
        case .auto: return HostedAPI.groq.key(in: env) == nil && HostedAPI.openAI.key(in: env) == nil
        }
    }

    var whisperInstalled: Bool {
        let configured = config.transcription.whisperCpp.binary
        return WhisperCppTranscriber.locateServer(configuredCli: configured) != nil
            || WhisperCppTranscriber.locateBinary(configured: configured) != nil
    }

    var whisperModelPath: String { AppPaths.resolve(config.transcription.whisperCpp.model) }
    var whisperModelInstalled: Bool { FileManager.default.fileExists(atPath: whisperModelPath) }
    var currentWhisperModel: WhisperModelOption? { WhisperModelOption.matching(path: config.transcription.whisperCpp.model) }

    /// Anything missing that stops dictation from working.
    var needsSetup: Bool {
        (usesLocalWhisper && (!whisperInstalled || !whisperModelInstalled))
            || Permissions.microphone != .authorized
            || !Permissions.accessibility
            || !hotkeyIsListening
    }

    func showSetup() {
        setupWindow.show()
    }

    /// Switches dictation to a catalog model, downloading it first if needed.
    func selectWhisperModel(_ option: WhisperModelOption) {
        if FileManager.default.fileExists(atPath: option.localURL().path) {
            useWhisperModel(option)
        } else {
            downloader.download(option)
            onChange?()
        }
    }

    /// Points the settings file at a downloaded model and reloads.
    private func useWhisperModel(_ option: WhisperModelOption) {
        do {
            _ = try Config.loadOrCreate(at: AppPaths.configFile)
            if try ConfigFileEdit.setWhisperModel(option.configPath, in: AppPaths.configFile) {
                reloadConfig()
                flash("Speech model: \(option.title)")
                // The Neural Engine was on for the old model: fetch the new model's encoder too.
                if neuralEngineWanted && neuralEngineAvailable && !neuralEngineOn { setNeuralEngine(true) }
            } else {
                fail("Downloaded \(option.fileName). Set transcription.whisperCpp.model to \"\(option.configPath)\" in the settings file.")
            }
        } catch {
            fail("Could not update the settings file: \(error)")
        }
    }

    // MARK: Neural Engine

    let coreML = CoreMLInstaller()

    /// The whisper-server in use is the one shipped inside Murmur (built with Core ML), and the
    /// model is one whose Core ML encoder can be downloaded.
    var neuralEngineAvailable: Bool {
        guard usesLocalWhisper, config.transcription.whisperCpp.keepModelLoaded, currentWhisperModel != nil,
              let bundled = WhisperCppTranscriber.bundledDirectory,
              let server = WhisperCppTranscriber.locateServer(configuredCli: config.transcription.whisperCpp.binary) else { return false }
        return server.hasPrefix(bundled + "/")
    }

    /// The current model's Core ML encoder is in place, so its encoder runs on the Neural Engine.
    var neuralEngineOn: Bool { CoreMLEncoder.isInstalled(forModel: whisperModelPath) }

    /// Remembered so switching models keeps it on.
    private var neuralEngineWanted: Bool {
        get { UserDefaults.standard.bool(forKey: "neuralEngine") }
        set { UserDefaults.standard.set(newValue, forKey: "neuralEngine") }
    }

    func setNeuralEngine(_ on: Bool) {
        neuralEngineWanted = on
        let model = whisperModelPath
        if !on {
            coreML.cancel()
            do {
                try CoreMLInstaller.remove(forModel: model)
            } catch {
                fail("Could not remove the Core ML encoder: \(error)")
            }
            restartSpeechModel()
            flash("Neural Engine off: speech runs on the GPU")
            return
        }
        guard let option = currentWhisperModel else { return }
        coreML.install(option, forModel: model) { [weak self] ok in
            guard let self else { return }
            if ok {
                self.restartSpeechModel()
                self.flash("Neural Engine on. The first load takes a minute or two.")
            } else if case let .failed(message) = self.coreML.state {
                self.fail(message)
            }
            self.onChange?()
        }
        onChange?()
    }

    /// whisper-server only looks for the encoder when it loads the model.
    private func restartSpeechModel() {
        WhisperServer.stopShared()
        reloadConfig()
    }

    /// The modes only apply to a modifier-only hotkey like fn; a shortcut hotkey is always plain.
    var hasModes: Bool { hotkeySpec.isModifierOnly }

    /// "fn dictate · fn⌃ clean up · fn⌃⌥ compose", for the menu.
    var modesDescription: String {
        guard hasModes else { return "hold \(hotkeyDescription) to \(config.modes.hotkey.title.lowercased())" }
        return modeHints.map { "\($0.keys) \($0.action)" }.joined(separator: " · ")
    }

    /// The keys to hold and what each does, for the menu's key caps: ("fn⌃", "clean up").
    var modeHints: [(keys: String, action: String)] {
        guard hasModes else { return [(hotkeyDescription, config.modes.hotkey.title.lowercased())] }
        return ModeKeys.allCases.map { keys in
            (keys.label(hotkey: hotkeyDescription), config.modes.mode(for: keys).title.lowercased())
        }
    }

    var plainMode: DictationMode { config.modes.hotkey }

    /// Sets what the hotkey does on its own (the menu offers dictate or clean).
    func setPlainMode(_ mode: DictationMode) {
        editSettings("modes", "hotkey", json: ConfigFileEdit.quoted(mode.rawValue)) { $0.modes.hotkey == mode }
    }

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

    /// Changes one setting in the settings file (comments kept) and reloads.
    func editSettings(_ section: String, _ key: String, json: String, verify: (Config) -> Bool) {
        do {
            _ = try Config.loadOrCreate(at: AppPaths.configFile)
            if try ConfigFileEdit.set(section, key, json: json, in: AppPaths.configFile, verify: verify) {
                reloadConfig()
            } else {
                fail("Could not change \(section).\(key) in the settings file. Edit it by hand, then Reload Settings.")
            }
        } catch {
            fail("Could not update the settings file: \(error)")
        }
    }

    /// The API keys file (~/.config/murmur/.env), created with an explained template the first time.
    func openAPIKeys() {
        let url = AppPaths.envFile
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let template = """
            # API keys for Murmur. Leave all of these empty to stay fully local and offline.
            # Transcription (engine "auto" uses the first one present) and cleanup LLM:
            GROQ_API_KEY=
            OPENAI_API_KEY=
            # Cleanup only:
            ANTHROPIC_API_KEY=
            # Only for cleanup.provider "custom", if your server needs one:
            CLEANUP_API_KEY=

            """
            FileManager.default.createFile(atPath: url.path, contents: Data(template.utf8),
                                           attributes: [.posixPermissions: 0o600])
        }
        // .env has no default app; open it as plain text.
        NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                configuration: NSWorkspace.OpenConfiguration())
    }

    func openLibraryFolder() {
        let folder = LibraryStore(config: config.compose).folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    // MARK: Hotkey

    /// The hotkey as written in the settings file, e.g. "fn" or "ctrl+option+space".
    var hotkeySetting: String { config.hotkey }

    /// While the hotkey picker listens, the old hotkey must not start a dictation.
    func pauseHotkey() {
        cancelEverything()
        hotkeys.stop()
    }

    func resumeHotkey() {
        installHotkey()
        onChange?()
    }

    /// While Settings records a new shortcut, the current ones must not fire (pressing ⌃⌥V there
    /// would paste your last dictation instead of being recorded).
    func pauseShortcuts() {
        pasteLastShortcut.unregister()
        meetingShortcut.unregister()
    }

    func resumeShortcuts() {
        _ = pasteLastShortcut.register(config.insertion.pasteLastShortcut, action: { [weak self] in self?.pasteLastAgain() })
        _ = meetingShortcut.register(config.meeting.shortcut, action: { [weak self] in self?.toggleMeeting() })
    }

    /// Sets the paste-last-again shortcut ("ctrl+option+v"), or turns it off with "".
    func setPasteLastShortcut(_ name: String) {
        editSettings("insertion", "pasteLastShortcut", json: ConfigFileEdit.quoted(name)) { $0.insertion.pasteLastShortcut == name }
        resumeShortcuts()
    }

    /// Sets the Meeting Notes shortcut ("ctrl+option+m"), or turns it off with "".
    func setMeetingShortcut(_ name: String) {
        editSettings("meeting", "shortcut", json: ConfigFileEdit.quoted(name)) { $0.meeting.shortcut == name }
        resumeShortcuts()
    }

    func setHotkey(_ name: String) {
        do {
            _ = try HotkeySpec.parse(name)
            _ = try Config.loadOrCreate(at: AppPaths.configFile)
            if try ConfigFileEdit.setHotkey(name, in: AppPaths.configFile) {
                reloadConfig()
                flash("Hotkey: \(hotkeyDescription)")
            } else {
                resumeHotkey()
                fail("Could not change the hotkey in the settings file. Edit \"hotkey\" by hand.")
            }
        } catch {
            resumeHotkey()
            fail("\(error)")
        }
    }

    // MARK: Snippets

    var snippets: [Snippet] { config.snippets }

    func setSnippets(_ snippets: [Snippet]) {
        let clean = snippets
            .map { Snippet(say: $0.say.trimmingCharacters(in: .whitespacesAndNewlines), insert: $0.insert) }
            .filter { !$0.say.isEmpty }
        do {
            _ = try Config.loadOrCreate(at: AppPaths.configFile)
            if try ConfigFileEdit.setSnippets(clean, in: AppPaths.configFile) {
                reloadConfig()
            } else {
                fail("Could not save snippets to the settings file. Edit \"snippets\" by hand.")
            }
        } catch {
            fail("Could not update the settings file: \(error)")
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
            if outcome == .inserted {
                self.noteInsertion(into: pid)
            } else {
                self.flash("Copied: no text field to paste into. Press ⌘V where you want it.")
            }
        }
    }

    // MARK: Diagnostics

    /// Settings and state for a bug report. Nothing dictated, no API keys.
    func diagnostics() -> String {
        var d = Diagnostics()
        let info = ProcessInfo.processInfo
        d.add("Murmur", updater.currentVersion)
        d.add("macOS", info.operatingSystemVersionString)
        d.add("Mac", [Self.sysctl("hw.model"), Self.sysctl("machdep.cpu.brand_string")].compactMap { $0 }.joined(separator: ", "))
        d.add("Memory", "\(info.physicalMemory / 1_073_741_824) GB")
        d.add("Hotkey", "\(config.hotkey) (\(hotkeyIsListening ? "listening" : "NOT listening"))")
        d.add("Modes", modesDescription)
        d.add("Transcription", transcriberName)
        if usesLocalWhisper {
            d.add("Neural Engine", neuralEngineOn ? "on" : (neuralEngineAvailable ? "off" : "not available"))
            let binary = WhisperCppTranscriber.locateServer(configuredCli: config.transcription.whisperCpp.binary)
                ?? WhisperCppTranscriber.locateBinary(configured: config.transcription.whisperCpp.binary)
            d.add("whisper.cpp", binary ?? "not found")
            d.add("Speech model", whisperModelPath + (whisperModelInstalled ? "" : " (missing)"))
        }
        d.add("Cleanup", cleanerName)
        d.add("Compose", composerName)
        d.add("Summaries", summaryName)
        d.add("Local LLM", localLLM.map { "\($0.server), \($0.models.count) models" } ?? "none found")
        d.add("API keys", [HostedAPI.groq, .openAI, .anthropic].filter { $0.key(in: env) != nil }.map(\.name).joined(separator: ", "))
        d.add("Microphone", (AudioDevices.current()?.name ?? "none") + (microphoneUID == nil ? " (system default)" : " (picked)"))
        d.add("Permissions", [
            "microphone \(Permissions.microphone == .authorized ? "yes" : "no")",
            "accessibility \(Permissions.accessibility ? "yes" : "no")",
            "input monitoring \(Permissions.inputMonitoring ? "yes" : "no")",
        ].joined(separator: ", "))
        d.add("Insertion", config.insertion.method.rawValue)
        d.add("Pill", config.feedback.pill ? pillPosition.title : "off")
        d.add("Snippets", "\(config.snippets.count)")
        d.add("Last dictation", lastTiming)
        d.add("Problems", problems.joined(separator: " | "))
        d.add("Last issue", lastFailure)
        let errors = errorLog.lines()
        d.add("Recent errors", errors.isEmpty ? "none" : "\(errors.count), newest first")
        for (index, line) in errors.enumerated() { d.add("  \(index + 1)", line) }
        return d.text
    }

    func copyDiagnostics() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(diagnostics(), forType: .string)
        flash("Diagnostics copied")
    }

    private static func sysctl(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    // MARK: Pill

    /// Where the status pill sits. Dragging the pill sets `.custom`.
    var pillPosition: PillPosition {
        get { pill.position }
        set {
            pill.position = newValue
            if !isRecording && !isWorking { flash("The pill shows here") }
            onChange?()
        }
    }

    // MARK: Microphone

    /// Cached: Settings redraws often, and macOS says when microphones change.
    var microphones: [InputDevice] {
        if let cachedMicrophones { return cachedMicrophones }
        if stopObservingMicrophones == nil {
            stopObservingMicrophones = AudioDevices.observeChanges { [weak self] in
                self?.cachedMicrophones = nil
                self?.onChange?()
            }
        }
        let inputs = AudioDevices.inputs()
        cachedMicrophones = inputs
        return inputs
    }
    private var cachedMicrophones: [InputDevice]?
    private var stopObservingMicrophones: (() -> Void)?
    var microphoneUID: String? { AudioDevices.preferredUID }
    var defaultMicrophoneName: String? { AudioDevices.systemDefault()?.name }

    /// nil follows the system default.
    func setMicrophone(_ uid: String?) {
        AudioDevices.preferredUID = uid
        let name = uid.flatMap { id in microphones.first { $0.uid == id }?.name } ?? "System default"
        flash("Microphone: \(name)")
        onChange?()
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
        do {
            _ = try Config.loadOrCreate(at: AppPaths.configFile)
            if try ConfigFileEdit.setVocabulary(words, in: AppPaths.configFile) {
                reloadConfig()
            } else {
                fail("Could not change the vocabulary in the settings file. Edit transcription.vocabulary by hand.")
            }
        } catch {
            fail("Could not update the settings file: \(error)")
        }
    }

    // MARK: Corrections, language, engine

    static let passwordFieldMessage = "Not typed into a password field. It's on the clipboard if you meant it: press ⌘V."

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
        do {
            _ = try Config.loadOrCreate(at: AppPaths.configFile)
            if try ConfigFileEdit.setCorrections(list, in: AppPaths.configFile) {
                reloadConfig()
            } else {
                fail("Could not change the corrections in the settings file. Edit transcription.corrections by hand.")
            }
        } catch {
            fail("Could not update the settings file: \(error)")
        }
    }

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

    // MARK: Windows

    private lazy var howTo = HowToWindowController()

    func showHowTo() {
        UserDefaults.standard.set(true, forKey: "howToShown")
        howTo.show(howToContent)
    }

    /// The cheat sheet's keys, from the settings as they are now.
    var howToContent: HowToContent {
        let modes: [(keys: String, mode: DictationMode)] = hasModes
            ? ModeKeys.allCases.map { ($0.label(hotkey: hotkeyDescription), config.modes.mode(for: $0)) }
            : [(hotkeyDescription, config.modes.hotkey)]
        return HowToContent(hotkey: hotkeyDescription, modes: modes, hasModes: hasModes,
                            pasteLast: pasteLastShortcutName, meeting: meetingShortcutName)
    }

    /// Once, when Murmur is first ready to use.
    func showHowToOnce() {
        guard !UserDefaults.standard.bool(forKey: "howToShown") else { return }
        showHowTo()
    }

    func showLibrary(section: LibrarySection? = nil) {
        library.show(store: LibraryStore(config: config.compose), meetings: MeetingStore(config: config.meeting), section: section)
    }

    private(set) lazy var settingsWindow = SettingsWindowController(controller: self)
    private lazy var liveMeeting = MeetingLiveWindowController()

    func showSettings(tab: SettingsTab? = nil) {
        settingsWindow.show(tab: tab)
    }

    func showLiveMeeting() {
        liveMeeting.show(controller: self)
    }

    /// After an update, System Settings can show Murmur switched on while the grant belongs to the
    /// previous build. Clearing Murmur's entries lets macOS ask again for this build.
    func resetPermissions() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.github.kadeclifton.murmur"
        for service in ["Accessibility", "ListenEvent", "ScreenCapture", "AudioCapture"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = ["reset", service, bundleID]
            try? process.run()
            process.waitUntilExit()
        }
        Permissions.promptAccessibility()
        Permissions.requestInputMonitoring()
    }

    // MARK: Error log

    /// Recent problems for Copy Diagnostics, on this Mac only (never dictated text).
    private lazy var errorLog: ErrorLog = {
        guard let data = UserDefaults.standard.data(forKey: "recentErrors"),
              let log = try? JSONDecoder().decode(ErrorLog.self, from: data) else { return ErrorLog() }
        return log
    }()

    private func recordError(_ message: String) {
        errorLog.add(message)
        if let data = try? JSONEncoder().encode(errorLog) { UserDefaults.standard.set(data, forKey: "recentErrors") }
    }

    // MARK: Remove Murmur

    /// Everything Murmur put on this Mac, except what you made (the Library and meeting notes in
    /// Documents): settings, API keys, speech models, preferences, permissions, the login item. Then
    /// the app goes to the Trash and quits.
    func removeMurmur() {
        if meeting != nil {
            stopMeeting(summarize: false) { [weak self] in self?.removeMurmur() }
            return
        }
        cancelEverything()
        WhisperServer.stopShared()
        try? LoginItem.set(false)
        let bundleID = Bundle.main.bundleIdentifier ?? "com.github.kadeclifton.murmur"
        for service in ["Accessibility", "ListenEvent", "ScreenCapture", "AudioCapture", "Microphone"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = ["reset", service, bundleID]
            try? process.run()
            process.waitUntilExit()
        }
        try? FileManager.default.removeItem(at: AppPaths.directory)
        UserDefaults.standard.removePersistentDomain(forName: bundleID)
        Permissions.cancelReopen()
        NSWorkspace.shared.recycle([Bundle.main.bundleURL]) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    /// Input Monitoring only takes effect in a freshly started process.
    func relaunch() {
        let path = Bundle.main.bundleURL.path
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        try? process.run()
        NSApp.terminate(nil)
    }

    func openMeetingsFolder() {
        let folder = URL(fileURLWithPath: AppPaths.expandTilde(config.meeting.folder), isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    private func installHotkey() {
        tapRetryTimer?.invalidate()
        tapRetryTimer = nil
        if hotkeys.start(spec: hotkeySpec) { return }
        // No permission yet. Ask once, then keep trying quietly until it is granted.
        if hotkeySpec.isModifierOnly { Permissions.requestInputMonitoring() } else { Permissions.promptAccessibility() }
        tapRetryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.hotkeys.start(spec: self.hotkeySpec) {
                    self.tapRetryTimer?.invalidate()
                    self.tapRetryTimer = nil
                    self.onChange?()
                }
            }
        }
    }

    // MARK: Hotkey handling

    private func handle(_ input: DictationInput, at time: TimeInterval) {
        guard enabled else { return }
        run(machine.handle(input, at: time))
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Esc and keys pressed with the hotkey matter only while Murmur records, works, or shows
    /// Compose (Esc closes it). The rest of the time the keyboard tap watches modifier keys alone,
    /// so typing in other apps does not wake Murmur.
    private func updateKeyWatching() {
        hotkeys.watchKeys = machine.isRecording || !jobs.isEmpty || composeShowing
    }

    private func run(_ actions: [DictationAction]) {
        for action in actions {
            switch action {
            case .startRecording:
                startRecording()
            case .modeChanged:
                announceRecording()
            case let .finishRecording(reason):
                finishRecording(reason)
            case let .discardRecording(reason):
                discardRecording(reason)
            case .cancelProcessing:
                cancelJobs(showMessage: true)
                if compose.isShowing { compose.dismiss() }
            }
        }
        onChange?()
    }

    /// ⌃ or ⌃⌥ joined the hotkey: this recording becomes clean or compose. Never goes back down.
    private func modifiersChanged(_ modifiers: ShortcutModifiers) {
        guard machine.isRecording, hasModes else { return }
        let keys = ModeKeys(extraModifiers: modifiers)
        guard keys > modeKeys else { return }
        let before = currentMode
        modeKeys = keys
        if currentMode != before { applyMode() }
    }

    /// Mode-specific recording settings: the pill's tag, and Compose's longer time limit.
    private func applyMode() {
        let mode = currentMode
        let minutes = mode == .compose ? config.compose.maxMinutes : config.handsFree.maxMinutes
        machine.timing.maxDuration = max(10, minutes * 60)
        pill.model.mode = mode
        if recordingAnnounced, let recording = machine.mode { showRecordingPill(recording) }
        if mode == .compose { warmComposeModel() }
    }

    /// Starts loading a local compose model while you are still talking, so writing starts
    /// as soon as the transcript is ready rather than after a 10-20 s model load.
    private func warmComposeModel() {
        guard let chat = (try? config.makeComposer(env: env, local: localLLM))?.chat as? OllamaChat else { return }
        let model = chat.model
        Task.detached { await LocalLLM.keepLoaded(model: model, for: .fiveMinutes) }
    }

    private func startRecording() {
        recordingAnnounced = false
        modeKeys = .plain
        applyMode()
        // If the speech model was unloaded while idle, load it again while you talk.
        idleTimer?.invalidate()
        idleTimer = nil
        warmWhisperServer()
        startEarlyTranscription()
        recorder.start { [weak self] error in
            guard let self, let error else { return }
            if self.machine.isRecording {
                self.machine.reset()
                self.stopTicking()
            }
            self.fail("\(error)")
            if Permissions.microphone == .denied { Permissions.open(.microphone) }
        }
        tickTimer?.invalidate()
        tickTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
    }

    private func tick() {
        guard machine.isRecording else { stopTicking(); return }
        ticksSinceDrain += 1
        if let early, ticksSinceDrain >= 20 {
            ticksSinceDrain = 0
            feedEarly(recorder.takeRecorded())
            Task { @MainActor [weak self] in
                let text = await early.textSoFar
                guard let self, self.machine.isRecording, self.pill.model.liveText != text else { return }
                self.pill.model.liveText = text
            }
        }
        let actions = machine.handle(.tick, at: now)
        if !actions.isEmpty {
            run(actions)
            return
        }
        if !recordingAnnounced, case .holding = machine.state, machine.elapsed(at: now) >= machine.timing.tapMax {
            announceRecording()
        }
        guard recordingAnnounced else { return }
        pill.model.elapsed = machine.elapsed(at: now)
        pill.model.remaining = machine.remaining(at: now)
        pill.model.level = recorder.level
        if config.feedback.pill { pill.relayout() }
    }

    private func stopTicking() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    /// First sign the user gets that we are recording: a sound and the pill.
    private func announceRecording() {
        guard let mode = machine.mode else { return }
        if !recordingAnnounced { play("Tink") }
        recordingAnnounced = true
        showRecordingPill(mode)
    }

    private func showRecordingPill(_ mode: RecordingMode) {
        guard config.feedback.pill else { return }
        pill.model.elapsed = machine.elapsed(at: now)
        pill.model.remaining = machine.remaining(at: now)
        pill.show(.recording(mode))
    }

    private func discardRecording(_ reason: DiscardReason) {
        let wasAnnounced = recordingAnnounced
        recordingAnnounced = false
        stopTicking()
        recorder.stop { _ in }
        cancelEarly()
        switch reason {
        case .escape where wasAnnounced:
            play("Funk")
            flash("Cancelled")
        case .timeLimit:
            flash("Stopped at \(Int(machine.timing.maxDuration / 60)) min limit, discarded")
        case .escape, .singleTap, .chord:
            refreshPill()
        }
    }

    private func finishRecording(_ reason: FinishReason) {
        recordingAnnounced = false
        stopTicking()
        play("Pop")
        let mode = currentMode
        let target = NSWorkspace.shared.frontmostApplication
        // Compose adapts to the page too (Gmail vs. ChatGPT in the same browser).
        let context = CleanupContext(appName: target?.localizedName,
                                     windowTitle: mode == .compose ? FocusedWindow.title(of: target) : nil)
        recorder.stop { [weak self] rest in
            guard let self else { return }
            let (samples, early) = self.collectRecording(rest)
            self.transcribe(samples, early: early, reason: reason, context: context, mode: mode, target: target)
        }
        if config.feedback.pill {
            if mode == .compose {
                pill.hide()
            } else {
                processingStep = "Transcribing"
                pill.show(.processing(processingStep))
            }
        }
    }

    private func transcribe(_ samples: [Float], early: Task<IncrementalTranscription?, Never>?, reason: FinishReason,
                            context: CleanupContext, mode: DictationMode, target: NSRunningApplication?) {
        let tooShortOrSilent = Audio.duration(of: samples) < 0.2 || Audio.isSilent(samples)
        if tooShortOrSilent, let early {
            Task { await early.value?.cancel() }
        }
        if Audio.duration(of: samples) < 0.2 {
            refreshPill()
            return
        }
        if Audio.isSilent(samples) {
            let mic = recorder.deviceName.map { "“\($0)”" } ?? "the microphone"
            lastFailure = "No sound came from \(mic). Check its input level in System Settings → Sound → Input, "
                + "or pick another in Settings → Speech → Microphone."
            flash("No sound from \(recorder.deviceName ?? "the microphone")", isError: true)
            onChange?()
            return
        }
        let pipeline: DictationPipeline
        do {
            pipeline = try DictationPipeline(config: config, env: env, local: localLLM, mode: mode)
        } catch {
            fail("\(error)")
            return
        }
        if mode == .edit {
            editSelection(samples, early: early, pipeline: pipeline, context: context, target: target)
            return
        }
        if mode == .compose {
            let composer: Composer?
            do {
                composer = try config.makeComposer(env: env, local: localLLM)
            } catch {
                composer = nil
                lastFailure = "Compose: \(error)"
            }
            compose.start(samples: samples, early: early,
                          setup: .init(pipeline: pipeline, composer: composer, store: LibraryStore(config: config.compose),
                                       insertion: config.insertion, defaultStyle: config.compose.defaultStyle),
                          context: context, target: target)
            refreshPill()
            onChange?()
            return
        }
        let insertion = config.insertion
        let limitNote = reason == .timeLimit ? "Hands-free stopped at the time limit" : nil
        let previous = lastJob
        let targetPID = target?.processIdentifier

        let id = UUID()
        processingStep = "Transcribing"
        let job = Task { [weak self] in
            do {
                let result = try await pipeline.run(samples: samples, incremental: await early?.value, context: context) { stage in
                    guard stage == .cleaningUp else { return }
                    Task { @MainActor [weak self] in
                        guard let self, self.jobs[id] != nil else { return }
                        self.processingStep = "Cleaning up"
                        self.refreshPill()
                    }
                }
                // Insert in dictation order: wait for the job before this one to finish.
                await previous?.value
                try Task.checkCancellation()
                guard let self else { return }
                if let problem = result.cleanupProblem { self.lastFailure = problem }
                self.lastTiming = Self.describeTiming(result, cleaner: pipeline.cleaner?.name)
                // Each cleanup request resets Ollama's timer to its 5-minute default; set ours again.
                if result.cleanupSeconds != nil { self.keepCleanupModelLoaded() }
                switch result.command {
                case .undo?:
                    self.finishJob(id, message: self.undoLastDictation())
                    return
                case .scratched?:
                    self.finishJob(id, message: "Scratched")
                    return
                case .snippet?, nil:
                    break
                }
                if result.text.isEmpty {
                    self.finishJob(id, message: "No speech heard")
                    return
                }
                let outcome = await self.inserter.insert(result.text, config: insertion)
                if outcome == .passwordField {
                    // Never typed, and kept out of Recent: it may be a password said out loud.
                    self.finishJob(id, message: DictationController.passwordFieldMessage)
                    return
                }
                self.remember(result.text, mode: mode, spoken: Audio.duration(of: samples))
                if outcome == .inserted { self.noteInsertion(into: targetPID) }
                if outcome == .copiedOnly {
                    self.finishJob(id, message: "Copied: no text field to paste into. Press ⌘V where you want it.")
                } else {
                    self.finishJob(id, message: limitNote, done: Self.wordsTyped(result.text))
                }
            } catch {
                guard let self else { return }
                self.finishJob(id, message: nil)
                let cancelled = Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
                if !cancelled { self.fail("\(error)") }
            }
        }
        jobs[id] = job
        lastJob = job
        refreshPill()
        onChange?()
    }

    /// Hotkey + ⇧: what was said is an instruction for the selected text, which is replaced.
    private func editSelection(_ samples: [Float], early: Task<IncrementalTranscription?, Never>?, pipeline: DictationPipeline,
                               context: CleanupContext, target: NSRunningApplication?) {
        guard let chat = (try? config.makeComposer(env: env, local: localLLM))?.chat else {
            if let early { Task { await early.value?.cancel() } }
            fail(EditError.noModel.description)
            return
        }
        let editor = Editor(chat: chat, timeout: config.compose.timeoutSeconds)
        let insertion = config.insertion
        let targetPID = target?.processIdentifier
        let spoken = Audio.duration(of: samples)
        let id = UUID()
        processingStep = "Transcribing"
        let job = Task { [weak self] in
            guard let self else { return }
            do {
                // What you said is transcribed while the selection is read; neither needs the other.
                // (Without a selection, leaving this scope cancels the transcription.)
                async let transcribed = pipeline.run(samples: samples, incremental: await early?.value, context: context)
                // Read the selection before anything else can change it.
                guard let selection = await self.inserter.selectedText() else {
                    if let early { await early.value?.cancel() }
                    self.finishJob(id, message: nil)
                    self.fail(EditError.noSelection.description)
                    return
                }
                let result = try await transcribed
                try Task.checkCancellation()
                guard !result.transcript.isEmpty else {
                    self.finishJob(id, message: "No speech heard")
                    return
                }
                self.processingStep = "Editing"
                self.refreshPill()
                let started = Date()
                let edited = try await editor.edit(selection, instruction: result.transcript)
                try Task.checkCancellation()
                self.lastTiming = String(format: "%.1f s transcribe + %.1f s edit (%@)",
                                         result.transcribeSeconds, Date().timeIntervalSince(started), chat.name)
                // Moved to another app while the model worked: don't paste over something else.
                if let targetPID, NSWorkspace.shared.frontmostApplication?.processIdentifier != targetPID {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(edited, forType: .string)
                    self.remember(edited, mode: .edit, spoken: spoken)
                    self.finishJob(id, message: "Edited text copied: press ⌘V where you want it.")
                    return
                }
                let outcome = await self.inserter.insert(edited, config: insertion)
                self.remember(edited, mode: .edit, spoken: spoken)
                if outcome == .inserted { self.noteInsertion(into: targetPID) }
                if outcome == .copiedOnly {
                    self.finishJob(id, message: "Copied: the selection was gone. Press ⌘V where you want it.")
                } else {
                    self.finishJob(id, message: nil, done: "Edited")
                }
            } catch {
                self.finishJob(id, message: nil)
                let cancelled = Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
                if !cancelled { self.fail("\(error)") }
            }
        }
        jobs[id] = job
        refreshPill()
        onChange?()
    }

    /// `done` is the check mark's text ("42 words"), shown briefly when nothing else is going on.
    private func finishJob(_ id: UUID, message: String?, done: String? = nil) {
        jobs[id] = nil
        if jobs.isEmpty {
            lastJob = nil
            scheduleIdleUnload()
        }
        if let message {
            flash(message)
        } else if let done, jobs.isEmpty, !recordingAnnounced, config.feedback.pill {
            pill.done(done) { [weak self] in self?.refreshPill() }
        } else {
            refreshPill()
        }
        onChange?()
    }

    static func wordsTyped(_ text: String) -> String {
        let count = UsageStats.wordCount(text)
        return count == 1 ? "1 word" : "\(count.formatted()) words"
    }

    // MARK: Early transcription

    /// A long recording is transcribed in pieces while you talk (see `IncrementalTranscription`).
    private var early: IncrementalTranscription?
    /// Feeds the pieces in the order they were recorded.
    private var earlyFeed: Task<Void, Never>?
    /// Everything recorded so far; the recorder's own buffer is drained into this every second.
    private var earlyRecorded: [Float] = []
    private var ticksSinceDrain = 0

    private func startEarlyTranscription() {
        cancelEarly()
        guard let pipeline = try? DictationPipeline(config: config, env: env, local: localLLM, mode: .dictate) else { return }
        // Apple's engine is quick enough to take short pieces, so the words show in the pill as you talk.
        let pieceSeconds: TimeInterval = config.transcription.engine == .apple ? 5 : 20
        early = IncrementalTranscription(transcriber: pipeline.transcriber, language: pipeline.language, prompt: pipeline.prompt,
                                         chunkSeconds: pieceSeconds)
        pill.model.liveText = ""
    }

    private func feedEarly(_ samples: [Float]) {
        guard let early, !samples.isEmpty else { return }
        earlyRecorded += samples
        let previous = earlyFeed
        earlyFeed = Task { await previous?.value; await early.append(samples) }
    }

    /// The whole recording, and the early transcription once it has every sample.
    private func collectRecording(_ rest: [Float]) -> ([Float], Task<IncrementalTranscription?, Never>?) {
        guard let early else { return (rest, nil) }
        feedEarly(rest)
        let samples = earlyRecorded
        let feed = earlyFeed
        pill.model.liveText = ""
        self.early = nil
        earlyFeed = nil
        earlyRecorded = []
        return (samples, Task { await feed?.value; return early })
    }

    private func cancelEarly() {
        if let early { Task { await early.cancel() } }
        early = nil
        earlyFeed = nil
        earlyRecorded = []
        ticksSinceDrain = 0
        pill.model.liveText = ""
    }

    // MARK: Undo

    /// The app the last dictation went into, and when; "scratch that" undoes it only there, and not long after.
    private var lastInsertion: (pid: pid_t?, date: Date)?

    private func noteInsertion(into pid: pid_t?) {
        lastInsertion = (pid, Date())
        // The setup window's Try It step ticks once one dictation has gone in anywhere.
        UserDefaults.standard.set(true, forKey: Self.firstDictationKey)
        onChange?()
    }

    static let firstDictationKey = "firstDictationWorked"

    var canUndoLastDictation: Bool {
        guard let last = lastInsertion else { return false }
        return Date().timeIntervalSince(last.date) < 120
    }

    /// Sends ⌘Z to the app the last dictation was pasted into. Returns what to tell the user.
    @discardableResult
    func undoLastDictation() -> String {
        guard let last = lastInsertion, Date().timeIntervalSince(last.date) < 120 else {
            return "Nothing to undo"
        }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard last.pid == nil || last.pid == front else { return "Switch back to where you dictated to undo" }
        lastInsertion = nil
        inserter.postUndo()
        onChange?()
        return "Undone"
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
            if await self.inserter.insert(last.text, config: insertion) == .copiedOnly {
                self.flash("Copied: no text field to paste into. Press ⌘V where you want it.")
            }
        }
    }

    var pasteLastShortcutName: String? {
        (try? HotkeySpec.parse(config.insertion.pasteLastShortcut))?.displayName
    }

    // MARK: Stats

    /// Words dictated per day, on this Mac only.
    private(set) lazy var stats: UsageStats = {
        guard let data = UserDefaults.standard.data(forKey: "usageStats"),
              let stats = try? JSONDecoder().decode(UsageStats.self, from: data) else { return UsageStats() }
        return stats
    }()

    private func recordStats(_ text: String, spoken: TimeInterval) {
        stats.record(words: UsageStats.wordCount(text), spoken: spoken)
        if let data = try? JSONEncoder().encode(stats) { UserDefaults.standard.set(data, forKey: "usageStats") }
        updateWidget()
    }

    func resetStats() {
        stats = UsageStats()
        UserDefaults.standard.removeObject(forKey: "usageStats")
        updateWidget(urgent: true)
        onChange?()
    }

    /// Gives the desktop widget today's numbers, the meeting being recorded, and the latest notes.
    private func updateWidget(urgent: Bool = false) {
        guard widget.isAvailable else { return }
        if !widgetMeetingRead {
            widgetMeeting = MeetingStore(config: config.meeting).latest()
            widgetMeetingRead = true
        }
        let started = meeting.map { Date().addingTimeInterval(-$0.elapsed) }
        widget.publish(WidgetSnapshot.make(stats: stats, lastMeeting: widgetMeeting, meetingStarted: started,
                                           hotkey: hotkeyDescription), urgent: urgent)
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

    private func remember(_ text: String, mode: DictationMode, spoken: TimeInterval = 0) {
        recordStats(text, spoken: spoken)
        recent.add(text, mode: mode)
        onChange?()
    }

    /// From the menu's Recent list.
    func copyRecent(_ id: UUID) {
        guard let item = recent.items.first(where: { $0.id == id }) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.text, forType: .string)
        flash("Copied")
    }

    func clearRecent() {
        recent.clear()
        onChange?()
    }

    // MARK: Speech model memory

    /// The background whisper-server, when dictation uses one.
    private var whisperServer: WhisperServer? {
        guard let transcriber = try? config.makeTranscriber(env: env) as? WhisperServerTranscriber else { return nil }
        return transcriber.server as? WhisperServer
    }

    /// Minutes without dictation before the speech model's memory is freed; 0 keeps it loaded.
    var unloadAfterMinutes: Double { config.transcription.whisperCpp.unloadAfterMinutes }

    /// Whether the speech model is kept loaded in whisper-server (so the idle setting applies).
    var keepsSpeechModelLoaded: Bool { usesLocalWhisper && config.transcription.whisperCpp.keepModelLoaded }

    /// Changes how long the speech model stays loaded without a full reload, which would load the
    /// model again right away.
    func setUnloadAfterMinutes(_ minutes: Double) {
        do {
            _ = try Config.loadOrCreate(at: AppPaths.configFile)
            let json = minutes == minutes.rounded() ? String(Int(minutes)) : String(minutes)
            guard try ConfigFileEdit.set("whisperCpp", "unloadAfterMinutes", json: json, in: AppPaths.configFile,
                                         verify: { $0.transcription.whisperCpp.unloadAfterMinutes == minutes }) else {
                fail("Could not change transcription.whisperCpp.unloadAfterMinutes in the settings file. Edit it by hand, then Reload Settings.")
                return
            }
        } catch {
            fail("Could not update the settings file: \(error)")
            return
        }
        config.transcription.whisperCpp.unloadAfterMinutes = minutes
        scheduleIdleUnload()
        onChange?()
    }

    private func warmWhisperServer() {
        guard let server = whisperServer else { return }
        Task.detached { try? await server.ensureRunning() }
    }

    /// After a quiet stretch, stop whisper-server to give its memory back. The next hotkey press
    /// starts it again while you talk, so the first dictation after a break is about a second slower.
    private func scheduleIdleUnload() {
        idleTimer?.invalidate()
        idleTimer = nil
        let minutes = config.transcription.whisperCpp.unloadAfterMinutes
        guard minutes > 0, whisperServer != nil else { return }
        idleTimer = Timer.scheduledTimer(withTimeInterval: minutes * 60, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.idleTimer = nil
                if self.machine.isRecording || !self.jobs.isEmpty || self.meeting != nil || self.isWorking {
                    self.scheduleIdleUnload()
                } else {
                    self.whisperServer?.stop()
                }
            }
        }
    }

    private func cancelJobs(showMessage: Bool) {
        guard !jobs.isEmpty else { return }
        for job in jobs.values { job.cancel() }
        jobs.removeAll()
        lastJob = nil
        if showMessage {
            play("Funk")
            flash("Cancelled")
        }
    }

    private func cancelEverything() {
        if machine.isRecording {
            recorder.stop { _ in }
            machine.reset()
        }
        cancelEarly()
        recordingAnnounced = false
        stopTicking()
        cancelJobs(showMessage: false)
        compose.dismiss()
        pill.hide()
    }

    // MARK: Feedback

    /// Shows whatever is most relevant: recording beats processing beats nothing.
    private func refreshPill() {
        guard config.feedback.pill else { pill.hide(); return }
        if pill.isFlashing { return }
        if recordingAnnounced, let mode = machine.mode {
            showRecordingPill(mode)
        } else if !jobs.isEmpty {
            pill.show(.processing(processingStep))
        } else {
            pill.hide()
        }
    }

    private func flash(_ message: String, isError: Bool = false) {
        guard config.feedback.pill else { return }
        pill.flash(message, isError: isError, seconds: isError ? 3 : 1.4) { [weak self] in
            self?.refreshPill()
        }
    }

    private func fail(_ message: String) {
        lastFailure = message
        NSLog("Murmur: %@", message)
        play("Basso")
        flash(Self.shortError(message), isError: true)
        onChange?()
    }

    private static func describeTiming(_ result: PipelineResult, cleaner: String?) -> String {
        var text = String(format: "%.1f s transcribe", result.transcribeSeconds)
        if let cleanup = result.cleanupSeconds {
            text += String(format: " + %.1f s cleanup", cleanup)
            if let cleaner { text += " (\(cleaner))" }
        }
        return text
    }

    private static func shortError(_ message: String) -> String {
        let firstSentence = message.split(separator: ".", maxSplits: 1).first.map(String.init) ?? message
        return firstSentence.count > 70 ? String(firstSentence.prefix(67)) + "…" : firstSentence
    }

    private func play(_ sound: String) {
        guard config.feedback.sounds else { return }
        NSSound(named: NSSound.Name(sound))?.play()
    }
}
#endif
