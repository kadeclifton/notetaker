#if os(macOS)
import AppKit
import MurmurCore

/// Owns the whole flow: hotkey → microphone → transcription → cleanup → insertion, and the meeting
/// notes, settings and windows around it. This file holds its state, the hotkey and the recording;
/// the rest is split by concern: DictationController+Jobs (transcribing and inserting), +Meetings,
/// +Settings (changes to the settings file), +SpeechModel (the Whisper model and the Neural
/// Engine), +History (undo, Recent, links) and +Diagnostics.
@MainActor
final class DictationController {
    private(set) var config = Config()
    private(set) var env: [String: String] = [:]
    private var machine = DictationStateMachine() {
        didSet { updateKeyWatching() }
    }
    private let hotkeys = HotkeyMonitor()
    private let recorder = AudioRecorder()
    let inserter = TextInserter()
    let pill = PillController()
    private var tickTimer: Timer?
    private var tapRetryTimer: Timer?
    private var hotkeySpec: HotkeySpec = .modifier(.fn)

    /// ⌃, ⌃⌥ or ⇧ held with the hotkey during this recording; picks dictate, clean, compose or edit.
    private var modeKeys: ModeKeys = .plain
    private var currentMode: DictationMode { config.modes.mode(for: modeKeys) }
    /// The last few insertions, for the menu's Recent list. Memory only.
    private(set) var recent = RecentDictations()
    /// "Transcribing", "Cleaning up" or "Editing", for the pill while jobs run.
    var processingStep = "Transcribing"
    /// Stops whisper-server after a stretch without dictation (transcription.whisperCpp.unloadAfterMinutes).
    private var idleTimer: Timer?

    private(set) lazy var compose: ComposeController = {
        let compose = ComposeController(inserter: inserter)
        compose.onDelivered = { [weak self] text, outcome in
            guard let self else { return }
            self.remember(text, mode: .compose)
            guard let outcome else { return }
            if outcome == .inserted { self.noteInsertion(into: NSWorkspace.shared.frontmostApplication?.processIdentifier) }
            if let message = DictationController.insertionMessage(for: outcome) { self.flash(message) }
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
    let library = LibraryWindowController()
    private let widget = WidgetBridge()
    /// The newest meeting's notes, for the widget; read again when a meeting ends.
    private var widgetMeeting: MeetingFile?
    private var widgetMeetingRead = false
    let callWatcher = CallWatcher()
    private let pasteLastShortcut = GlobalShortcut()
    private let meetingShortcut = GlobalShortcut()

    /// Transcriptions in flight. Each waits for the one before it before inserting, so text
    /// lands in the order it was dictated even when a later, shorter clip finishes first.
    private(set) var jobs: [UUID: Task<Void, Never>] = [:] {
        didSet { updateKeyWatching() }
    }
    private var composeShowing = false {
        didSet { updateKeyWatching() }
    }
    /// The newest job; the next one waits for it before inserting.
    private(set) var lastJob: Task<Void, Never>?
    /// The app the last dictation went into, and when (see `noteInsertion`).
    var lastInsertion: (pid: pid_t?, date: Date)?

    /// Sound and pill wait until a press has lasted longer than a tap, so fn+arrow and
    /// single taps stay silent. The microphone itself starts at once so no word is clipped.
    private var recordingAnnounced = false

    /// Problems worth showing in the menu: bad settings, a missing model or key.
    var problems: [String] { setupProblems + (pipelineProblem.map { [$0] } ?? []) }
    private var setupProblems: [String] = []
    private var pipelineProblem: String?
    /// The last thing that went wrong, for Settings and Copy Diagnostics. Each new one is logged.
    var lastFailure: String? {
        didSet { if let lastFailure, lastFailure != oldValue { recordError(lastFailure) } }
    }
    /// "0.4 s transcribe + 0.9 s cleanup (Ollama llama3.2:3b)", for the menu.
    var lastTiming: String?
    private(set) var transcriberName = "–"
    private(set) var cleanerName = "off"
    private(set) var composerName = "off"
    private(set) var summaryName = "off"

    /// Ollama or LM Studio, if one is running. Checked on launch, on reload, when the menu opens
    /// and when a meeting starts.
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

    /// The meeting being recorded, if any. Started and stopped in DictationController+Meetings.
    var meeting: MeetingRecorder?
    /// "Starting…", "Finishing…", "Summarizing with …": shown in the menu while a meeting starts
    /// or wraps up.
    var meetingStatus: String?

    /// Called whenever something the menu shows has changed.
    var onChange: (() -> Void)?

    /// Downloads Whisper models for the setup window and Settings.
    let downloader = ModelDownloader()
    /// Offers and installs newer releases from GitHub.
    let updater = Updater()
    /// Puts the Core ML encoder in place that runs part of Whisper on the Neural Engine.
    let coreML = CoreMLInstaller()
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
        env = [:]
        _ = use(config)
        refreshModels()
    }

    /// Re-reads config.json and .env and re-installs the hotkey.
    func reloadConfig() {
        cancelEverything()
        setupProblems = []
        lastFailure = nil
        let loaded: Config
        do {
            loaded = try Config.loadOrCreate(at: AppPaths.configFile)
        } catch {
            loaded = Config()
            setupProblems.append("\(error) Using defaults.")
        }
        if let problem = protectAPIKeysFile() { setupProblems.append(problem) }
        env = DotEnv.load(from: AppPaths.envFile)
        if let problem = use(loaded) { setupProblems.append(problem) }

        refreshModels()
        // Load the Whisper model now, so the first dictation does not wait for it.
        warmWhisperServer()
        detectLocalLLM()
        installHotkey()
        scheduleIdleUnload()
        updater.configure(config.updates)
        callWatcher.setEnabled(config.meeting.offerWhenCallStarts)
        setupProblems += registerShortcuts()
        onChange?()
    }

    /// Re-reads the settings file after a change that needs nothing restarted: sounds and the pill,
    /// meeting options and update checks. A recording, a dictation being transcribed and Compose all
    /// carry on, which a full `reloadConfig()` would cancel.
    func applyLiveSettings() {
        // Anything else that changed in the file (edited by hand meanwhile, or the Meeting Notes
        // shortcut, which has to be registered again) takes the full reload.
        guard let fresh = try? Config.loadOrCreate(at: AppPaths.configFile) else {
            reloadConfig()
            return
        }
        var rest = fresh
        rest.feedback = config.feedback
        rest.meeting = config.meeting
        rest.updates = config.updates
        guard rest == config, fresh.meeting.shortcut == config.meeting.shortcut else {
            reloadConfig()
            return
        }
        config.feedback = fresh.feedback
        config.meeting = fresh.meeting
        config.updates = fresh.updates
        refreshModels()
        updater.configure(config.updates)
        callWatcher.setEnabled(config.meeting.offerWhenCallStarts)
        refreshPill()
        onChange?()
    }

    /// Takes these settings for recording and the pill. Returns what is wrong with the hotkey, if anything.
    private func use(_ config: Config) -> String? {
        self.config = config
        machine = DictationStateMachine(timing: .init(config))
        var problem: String?
        do {
            hotkeySpec = try HotkeySpec.parse(config.hotkey)
        } catch {
            hotkeySpec = .modifier(.fn)
            problem = "Hotkey: \(error) Using fn."
        }
        pill.model.hotkeyName = hotkeySpec.displayName
        return problem
    }

    /// Registers Paste Last Again and the Meeting Notes shortcut. Returns a problem for each one
    /// that is set but cannot be used.
    private func registerShortcuts() -> [String] {
        var problems: [String] = []
        let pasteKeys = config.insertion.pasteLastShortcut
        if !pasteLastShortcut.register(pasteKeys, action: { [weak self] in self?.pasteLastAgain() }), !pasteKeys.isEmpty {
            problems.append(Self.unusableShortcut("insertion.pasteLastShortcut", pasteKeys))
        }
        let meetingKeys = config.meeting.shortcut
        if !meetingShortcut.register(meetingKeys, action: { [weak self] in self?.toggleMeeting() }), !meetingKeys.isEmpty {
            problems.append(Self.unusableShortcut("meeting.shortcut", meetingKeys))
        }
        return problems
    }

    private static func unusableShortcut(_ setting: String, _ keys: String) -> String {
        "\(setting) \"\(keys)\" is not a shortcut Murmur can use (it needs ⌃, ⌥ or ⌘ and a key, and no other app may own it)."
    }

    /// Looks for Ollama / LM Studio again (they may have been started since).
    func detectLocalLLM() {
        Task { [weak self] in
            let found = await LocalLLM.detect()
            self?.useLocalLLM(found)
        }
    }

    /// Takes what a search for Ollama / LM Studio found. True when that changed anything.
    @discardableResult
    func useLocalLLM(_ found: LocalLLM?) -> Bool {
        guard found != localLLM else { return false }
        localLLM = found
        refreshModels()
        onChange?()
        return true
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
            cleanerName = "not ready (speech isn't set up yet)"
            pipelineProblem = "\(error)"
        }
        do {
            composerName = try config.makeComposer(env: env, local: localLLM)?.name ?? "off (no API key or local model)"
        } catch {
            composerName = "not ready: \(error)"
        }
        let summarize = config.meeting.summarize
        summaryName = meetingSummarizer()?.name ?? (summarize ? "off (no API key or local model)" : "off")
        // A newly chosen cleanup model: load it now so the first dictation does not wait.
        if cleanupOllamaModel != previousOllamaModel { keepCleanupModelLoaded() }
    }

    private static func ollamaModel(of cleaner: TextCleaner?) -> String? {
        ((cleaner as? LLMCleaner)?.chat as? OllamaChat)?.model
    }

    /// Loads the cleanup model (if needed) and restarts its keep-loaded timer.
    func keepCleanupModelLoaded() {
        guard let model = cleanupOllamaModel else { return }
        let keepAlive = self.keepAlive
        Task.detached { await LocalLLM.keepLoaded(model: model, for: keepAlive) }
    }

    // MARK: Modes

    /// The modes only apply to a modifier-only hotkey like fn; a shortcut hotkey is always plain.
    var hasModes: Bool { hotkeySpec.isModifierOnly }

    /// "fn dictate · fn⌃ clean up · fn⌃⌥ compose · fn⇧ edit", for the menu.
    var modesDescription: String {
        guard hasModes else { return "hold \(hotkeyDescription) to \(config.modes.hotkey.title.lowercased())" }
        return modeHints.map { "\($0.keys) \($0.action)" }.joined(separator: " · ")
    }

    /// The keys to hold and what each does, for the menu's key caps: ("fn⌃", "clean up").
    var modeHints: [(keys: String, action: String)] {
        modeKeyTable.map { ($0.keys, $0.mode.title.lowercased()) }
    }

    /// The keys to hold and the mode each picks, as they are set now.
    private var modeKeyTable: [(keys: String, mode: DictationMode)] {
        guard hasModes else { return [(hotkeyDescription, config.modes.hotkey)] }
        return ModeKeys.allCases.map { ($0.label(hotkey: hotkeyDescription), config.modes.mode(for: $0)) }
    }

    var plainMode: DictationMode { config.modes.hotkey }

    // MARK: Windows

    private lazy var howTo = HowToWindowController()
    private(set) lazy var settingsWindow = SettingsWindowController(controller: self)
    private lazy var liveMeeting = MeetingLiveWindowController()

    func showSetup() {
        setupWindow.show()
    }

    func showHowTo() {
        UserDefaults.standard.set(true, forKey: "howToShown")
        howTo.show(howToContent)
    }

    /// The cheat sheet's keys, from the settings as they are now.
    var howToContent: HowToContent {
        HowToContent(hotkey: hotkeyDescription, modes: modeKeyTable, hasModes: hasModes,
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

    func showSettings(tab: SettingsTab? = nil) {
        settingsWindow.show(tab: tab)
    }

    func showLiveMeeting() {
        liveMeeting.show(controller: self)
    }

    func openMeetingsFolder() {
        let folder = URL(fileURLWithPath: AppPaths.expandTilde(config.meeting.folder), isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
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

    // MARK: Saved on this Mac

    /// Recent problems for Copy Diagnostics, on this Mac only (never dictated text).
    @StoredInDefaults("recentErrors") private(set) var errorLog = ErrorLog()

    private func recordError(_ message: String) {
        errorLog.add(message)
    }

    /// Words dictated per day, on this Mac only.
    @StoredInDefaults("usageStats") private(set) var stats = UsageStats()

    func resetStats() {
        stats = UsageStats()
        updateWidget(urgent: true)
        onChange?()
    }

    /// The typing speed changed in Settings: the menu panel and the widget show the new time saved.
    func typingSpeedChanged() {
        updateWidget(urgent: true)
        onChange?()
    }

    /// Counts the words, adds the text to Recent and tells the widget.
    func remember(_ text: String, mode: DictationMode, spoken: TimeInterval = 0) {
        stats.record(words: UsageStats.wordCount(text), spoken: spoken)
        updateWidget()
        recent.add(text, mode: mode)
        onChange?()
    }

    /// Gives the desktop widget today's numbers, the meeting being recorded, and the latest notes.
    func updateWidget(urgent: Bool = false) {
        guard widget.isAvailable else { return }
        if !widgetMeetingRead {
            widgetMeeting = MeetingStore(config: config.meeting).latest()
            widgetMeetingRead = true
        }
        let started = meeting.map { Date().addingTimeInterval(-$0.elapsed) }
        widget.publish(WidgetSnapshot.make(stats: stats, lastMeeting: widgetMeeting, meetingStarted: started,
                                           hotkey: hotkeyDescription, typingSpeed: TypingSpeed.current()), urgent: urgent)
    }

    /// A meeting's notes were saved: the widget shows the newest at once.
    func meetingNotesSaved() {
        widgetMeetingRead = false
        updateWidget(urgent: true)
    }

    // MARK: Permissions, relaunch, removal

    /// After an update, System Settings can show Murmur switched on while the grant belongs to the
    /// previous build. Clearing Murmur's entries lets macOS ask again for this build.
    func resetPermissions() {
        let bundleID = Bundle.main.bundleIdentifier
        Task {
            if let bundleID {
                await AppMaintenance.resetPrivacy([AppMaintenance.accessibility, AppMaintenance.inputMonitoring,
                                                   AppMaintenance.screenRecording, AppMaintenance.systemAudio],
                                                  bundleID: bundleID)
            }
            Permissions.promptAccessibility()
            Permissions.requestInputMonitoring()
        }
    }

    /// Input Monitoring only takes effect in a freshly started process.
    func relaunch() {
        AppMaintenance.relaunch()
    }

    /// Everything Murmur put on this Mac, except what you made (the Library and meeting notes in
    /// Documents): settings, API keys, speech models, preferences, permissions, the widget's data
    /// and the login item. Then the app goes to the Trash and quits.
    func removeMurmur() {
        if meeting != nil {
            stopMeeting(summarize: false) { [weak self] in self?.removeMurmur() }
            return
        }
        cancelEverything()
        WhisperServer.stopShared()
        try? LoginItem.set(false)
        Permissions.cancelReopen()
        // Without a bundle ID (run outside its app bundle) there are no permissions or preferences of
        // Murmur's own to clear.
        let bundleID = Bundle.main.bundleIdentifier
        Task {
            if let bundleID {
                await AppMaintenance.resetPrivacy([AppMaintenance.accessibility, AppMaintenance.inputMonitoring,
                                                   AppMaintenance.screenRecording, AppMaintenance.systemAudio,
                                                   AppMaintenance.microphone], bundleID: bundleID)
                UserDefaults.standard.removePersistentDomain(forName: bundleID)
            }
            await AppMaintenance.removeSettingsFolder()
            WidgetBridge.removeData()
            NSWorkspace.shared.recycle([Bundle.main.bundleURL]) { _, _ in
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        }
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
        _ = registerShortcuts()
    }

    private func installHotkey() {
        tapRetryTimer?.invalidate()
        tapRetryTimer = nil
        if hotkeys.start(spec: hotkeySpec) { return }
        // No permission yet. Ask once, then keep trying quietly until it is granted.
        if hotkeySpec.isModifierOnly { Permissions.requestInputMonitoring() } else { Permissions.promptAccessibility() }
        tapRetryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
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

    /// ⌃, ⌃⌥ or ⇧ joined the hotkey: this recording becomes clean, compose or edit. Never goes back down.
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

    // MARK: Recording

    /// How often the recording ticks (the pill's clock and level meter, the time limit).
    private static let tickInterval: TimeInterval = 0.05
    /// Ticks between handing what the microphone recorded to the early transcription: one second.
    private static let ticksPerDrain = 20

    /// A long recording is transcribed in pieces while you talk. Each recording has its own, which
    /// `finishRecording` takes with it.
    private var early: EarlyTranscription?
    private var ticksSinceDrain = 0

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
        tickTimer = Timer.scheduledTimer(withTimeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        guard machine.isRecording else { stopTicking(); return }
        ticksSinceDrain += 1
        if let early, ticksSinceDrain >= Self.ticksPerDrain {
            ticksSinceDrain = 0
            early.append(recorder.takeRecorded())
            Task { @MainActor [weak self] in
                let text = await early.textSoFar()
                guard let self, self.machine.isRecording, self.early === early, self.pill.model.liveText != text else { return }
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
        let context = TargetContext(appName: target?.localizedName,
                                     windowTitle: mode == .compose ? FocusedWindow.title(of: target) : nil)
        // This recording's early transcription goes with it now: the next recording can start
        // before the microphone has finished stopping.
        let early = self.early
        self.early = nil
        pill.model.liveText = ""
        recorder.stop { [weak self] rest in
            var samples = rest
            var transcription: Task<IncrementalTranscription?, Never>?
            if let early {
                let finished = early.finish(with: rest)
                samples = finished.samples
                transcription = finished.transcription
            }
            guard let self else {
                early?.cancel()
                return
            }
            guard self.hasSpeech(samples) else {
                early?.cancel()
                return
            }
            self.transcribe(samples, early: transcription, reason: reason, context: context, mode: mode, target: target)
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

    /// False for a recording too short or too quiet to transcribe; a silent one says the microphone
    /// gave no sound.
    private func hasSpeech(_ samples: [Float]) -> Bool {
        if Audio.duration(of: samples) < 0.2 {
            refreshPill()
            return false
        }
        if Audio.isSilent(samples) {
            let mic = recorder.deviceName.map { "“\($0)”" } ?? "the microphone"
            lastFailure = "No sound came from \(mic). Check its input level in System Settings → Sound → Input, "
                + "or pick another in Settings → Speech → Microphone."
            flash("No sound from \(recorder.deviceName ?? "the microphone")", isError: true)
            onChange?()
            return false
        }
        return true
    }

    private func startEarlyTranscription() {
        cancelEarly()
        guard let pipeline = try? DictationPipeline(config: config, env: env, local: localLLM, mode: .dictate) else { return }
        // Apple's engine is quick enough to take short pieces, so the words show in the pill as you talk.
        let pieceSeconds: TimeInterval = config.transcription.engine == .apple ? 5 : 20
        early = EarlyTranscription(transcriber: pipeline.transcriber, language: pipeline.language, prompt: pipeline.prompt,
                                   pieceSeconds: pieceSeconds)
    }

    private func cancelEarly() {
        early?.cancel()
        early = nil
        ticksSinceDrain = 0
        pill.model.liveText = ""
    }

    // MARK: Jobs

    /// Starts tracking a job: Esc cancels it, the pill shows it working, and the next one waits for it.
    func track(_ job: Task<Void, Never>, id: UUID) {
        jobs[id] = job
        lastJob = job
        refreshPill()
        onChange?()
    }

    /// `done` is the check mark's text ("42 words"), shown briefly when nothing else is going on.
    func finishJob(_ id: UUID, message: String?, done: String? = nil) {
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
        let json = minutes == minutes.rounded() ? String(Int(minutes)) : String(minutes)
        let fallback = "Could not change transcription.whisperCpp.unloadAfterMinutes in the settings file. "
            + "Edit it by hand, then Reload Settings."
        guard writeSettings(fallback, {
            try ConfigFileEdit.set("whisperCpp", "unloadAfterMinutes", json: json, in: AppPaths.configFile,
                                   verify: { $0.transcription.whisperCpp.unloadAfterMinutes == minutes })
        }) else { return }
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
    func scheduleIdleUnload() {
        idleTimer?.invalidate()
        idleTimer = nil
        let minutes = config.transcription.whisperCpp.unloadAfterMinutes
        guard minutes > 0, whisperServer != nil else { return }
        idleTimer = Timer.scheduledTimer(withTimeInterval: minutes * 60, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.idleTimer = nil
                if self.machine.isRecording || self.meeting != nil || self.isWorking {
                    self.scheduleIdleUnload()
                } else {
                    self.whisperServer?.stop()
                }
            }
        }
    }

    // MARK: Feedback

    /// Shows whatever is most relevant: recording beats processing beats nothing.
    func refreshPill() {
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

    func flash(_ message: String, isError: Bool = false) {
        guard config.feedback.pill else { return }
        pill.flash(message, isError: isError, seconds: isError ? 3 : 1.4) { [weak self] in
            self?.refreshPill()
        }
    }

    func fail(_ message: String) {
        lastFailure = message
        NSLog("Murmur: %@", message)
        play("Basso")
        flash(Self.shortError(message), isError: true)
        onChange?()
    }

    private static func shortError(_ message: String) -> String {
        let firstSentence = message.split(separator: ".", maxSplits: 1).first.map(String.init) ?? message
        return firstSentence.count > 70 ? String(firstSentence.prefix(67)) + "…" : firstSentence
    }

    func play(_ sound: String) {
        guard config.feedback.sounds else { return }
        NSSound(named: NSSound.Name(sound))?.play()
    }
}
#endif
