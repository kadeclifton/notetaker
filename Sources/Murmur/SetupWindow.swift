#if os(macOS)
import AppKit
import SwiftUI
import MurmurCore
import MurmurWidgetViews

/// The first-run checklist: whisper.cpp, a speech model, and the three permissions, each with a
/// button that fixes it. Opens at launch when something is missing, and from the menu any time.
@MainActor
final class SetupWindowController {
    private let controller: DictationController
    private var window: NSWindow?
    private var refreshTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private let model = SetupModel()

    /// How often the window looks again while it is the one you are using.
    private static let refreshInterval: TimeInterval = 3

    init(controller: DictationController) {
        self.controller = controller
    }

    func show() {
        refresh()
        if window == nil {
            let view = SetupView(model: model, downloader: controller.downloader, actions: SetupActions(controller: controller))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 600),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Set up Murmur"
            window.contentView = NSHostingView(rootView: view.followsTextSize())
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
            // Permissions change in System Settings and installs finish in Terminal: look again the
            // moment you come back to this window.
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window,
                                                queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cameBack() }
            })
            observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                                queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cameBack() }
            })
        }
        NSApp.bringToFront()
        window?.makeKeyAndOrderFront(nil)
        startPolling()
    }

    private func cameBack() {
        guard let window, window.isVisible else { return }
        refresh()
        startPolling()
    }

    /// Every few seconds, and only while this window is the key one: a window left open in the
    /// background costs nothing, and once everything works (and a dictation has gone in) it stops.
    private func startPolling() {
        guard refreshTimer == nil, !(model.ready && model.tried) else { return }
        let timer = Timer(timeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func poll() {
        guard let window, window.isVisible, !(model.ready && model.tried) else {
            refreshTimer?.invalidate()
            refreshTimer = nil
            return
        }
        if window.isKeyWindow { refresh() }
    }

    /// Reads every step's state. Each value is set only when it changed, so nothing redraws otherwise.
    private func refresh() {
        update(\.usesLocalWhisper, controller.usesLocalWhisper)
        update(\.whisperInstalled, controller.whisperInstalled)
        update(\.homebrewInstalled, Homebrew.isInstalled)
        update(\.modelInstalled, controller.whisperModelInstalled)
        update(\.currentModel, controller.currentWhisperModel)
        update(\.microphone, Permissions.microphone == .authorized)
        update(\.accessibility, Permissions.accessibility)
        update(\.inputMonitoring, Permissions.inputMonitoring && controller.hotkeyIsListening)
        update(\.hotkey, controller.hotkeyDescription)
        update(\.cleanup, controller.cleanerName)
        update(\.compose, controller.composerName)
        update(\.localLLM, controller.localLLM.map { "\($0.server): \($0.models.joined(separator: ", "))" })
        update(\.launchAtLogin, LoginItem.isEnabled)
        update(\.tried, UserDefaults.standard.bool(forKey: DictationController.firstDictationKey))
        update(\.lastIssue, controller.lastFailure)
        // The screenshot tests' controller never starts: nothing here may change this Mac's settings.
        guard controller.isStarted else { return }
        if model.ready && !UserDefaults.standard.bool(forKey: "setupCompleted") {
            // First time everything works: start at login from now on (a switch below turns it
            // off), and show the cheat sheet once.
            UserDefaults.standard.set(true, forKey: "setupCompleted")
            try? LoginItem.set(true)
            model.launchAtLogin = LoginItem.isEnabled
            controller.showHowToOnce()
        }
    }

    private func update<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<SetupModel, Value>, _ value: Value) {
        if model[keyPath: keyPath] != value { model[keyPath: keyPath] = value }
    }
}

@MainActor
final class SetupModel: ObservableObject {
    @Published var usesLocalWhisper = true
    @Published var whisperInstalled = false
    @Published var homebrewInstalled = true
    @Published var modelInstalled = false
    @Published var currentModel: WhisperModelOption?
    @Published var microphone = false
    @Published var accessibility = false
    @Published var inputMonitoring = false
    @Published var hotkey = "fn"
    @Published var cleanup = "off"
    @Published var compose = "off"
    @Published var localLLM: String?
    @Published var launchAtLogin = false
    /// One dictation has gone in somewhere: everything works end to end.
    @Published var tried = false
    @Published var lastIssue: String?
    @Published var tryText = ""

    var ready: Bool {
        (!usesLocalWhisper || (whisperInstalled && modelInstalled)) && microphone && accessibility && inputMonitoring
    }

    /// The steps that must be done, and how many are: for the progress bar at the top.
    var progress: (done: Int, total: Int) {
        var steps = [microphone, accessibility, inputMonitoring]
        if usesLocalWhisper { steps += [whisperInstalled, modelInstalled] }
        return (steps.filter { $0 }.count, steps.count)
    }
}

@MainActor
struct SetupActions {
    let controller: DictationController

    /// Without Homebrew: install it, make `brew` work in new Terminal windows, then install whisper.cpp,
    /// all in one paste. With Homebrew: just whisper.cpp.
    func copyInstallCommand(homebrewInstalled: Bool) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(homebrewInstalled ? Homebrew.whisperCommand : Homebrew.everythingCommand, forType: .string)
    }

    /// Opens a normal Terminal window that runs the install by itself: a .command file is what
    /// Terminal opens and runs on a double-click, so no copy and paste and no extra permission.
    func installInTerminal(homebrewInstalled: Bool) {
        let command = homebrewInstalled ? Homebrew.whisperCommand : Homebrew.everythingCommand
        let what = homebrewInstalled ? "whisper.cpp" : "Homebrew, then whisper.cpp"
        let script = """
        #!/bin/zsh
        clear
        echo "Murmur is installing \(what)."
        echo "If it asks for your Mac password, type it (nothing shows as you type) and press Return."
        echo
        \(command)
        result=$?
        echo
        if [ $result -eq 0 ]; then
          echo "Done. Switch back to Murmur: its setup window ticks this step by itself."
        else
          echo "That didn't finish (see above). Close this window and click Install in Murmur to try again."
        fi
        echo
        read -k 1 -s "?Press any key to close this window."
        """
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Install for Murmur.command")
        do {
            try Data(script.utf8).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            NSWorkspace.shared.open(file)
        } catch {
            // Fall back to the manual way.
            copyInstallCommand(homebrewInstalled: homebrewInstalled)
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))
        }
    }

    func openHomebrewSite() {
        NSWorkspace.shared.open(URL(string: "https://brew.sh")!)
    }

    func download(_ option: WhisperModelOption) { controller.selectWhisperModel(option) }
    func cancelDownload() { controller.downloader.cancel() }

    func allowMicrophone() {
        if Permissions.microphone == .notDetermined {
            Permissions.requestMicrophone { _ in }
        } else {
            Permissions.open(.microphone)
        }
    }

    func allowAccessibility() {
        Permissions.promptAccessibility()
        Permissions.open(.accessibility)
    }

    func allowInputMonitoring() {
        // Switching this on makes macOS offer "Quit & Reopen", and the reopen doesn't always happen
        // for a menu bar app. Make sure Murmur comes back (and shows this window) either way.
        Permissions.reopenIfQuit()
        Permissions.requestInputMonitoring()
        Permissions.open(.inputMonitoring)
    }

    func resetPermissions() { controller.resetPermissions() }

    func setLaunchAtLogin(_ enabled: Bool) {
        try? LoginItem.set(enabled)
    }

    func showHowTo() { controller.showHowTo() }
    func relaunch() { controller.relaunch() }
    func openSettingsFile() { NSWorkspace.shared.open(AppPaths.configFile) }
}

struct SetupView: View {
    @ObservedObject var model: SetupModel
    @ObservedObject var downloader: ModelDownloader
    let actions: SetupActions
    @State private var choice: WhisperModelOption = .recommended()
    @Environment(\.textScale) private var textScale

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            header

            if model.usesLocalWhisper {
                if !model.whisperInstalled && !model.homebrewInstalled {
                    step(done: false, title: "Install Homebrew and whisper.cpp",
                         detail: "whisper.cpp, the speech recognizer, comes from Homebrew, which this Mac doesn't have yet. "
                            + "Click Install: a Terminal window opens and runs it. Type your Mac password when asked "
                            + "(nothing shows as you type) and press Return. It may install Apple's developer tools "
                            + "first; allow 10 to 15 minutes. This step ticks itself when it's done.") {
                        Button("Install in Terminal") { actions.installInTerminal(homebrewInstalled: false) }
                        Button("Copy Command") { actions.copyInstallCommand(homebrewInstalled: false) }
                        Button("About Homebrew") { actions.openHomebrewSite() }
                    }
                } else {
                    step(done: model.whisperInstalled, title: "Install whisper.cpp",
                         detail: "The speech recognizer. Click Install: a Terminal window opens and runs "
                            + Self.code(Homebrew.whisperCommand) + " (a minute or two). This step ticks itself when it's done.") {
                        Button("Install in Terminal") { actions.installInTerminal(homebrewInstalled: true) }
                        Button("Copy Command") { actions.copyInstallCommand(homebrewInstalled: true) }
                    }
                }
                modelStep
            }

            step(done: model.microphone, title: "Allow the microphone",
                 detail: "Murmur only listens while you hold the key or during Meeting Notes.") {
                Button("Allow…") { actions.allowMicrophone() }
            }
            step(done: model.accessibility, title: "Allow Accessibility",
                 detail: "Lets Murmur paste the text into the app you're using.") {
                Button("Open Settings…") { actions.allowAccessibility() }
            }
            step(done: model.inputMonitoring, title: "Allow Input Monitoring",
                 detail: "Lets Murmur notice the \(model.hotkey) key. Quit and reopen Murmur after allowing it.") {
                Button("Open Settings…") { actions.allowInputMonitoring() }
                Button("Restart Murmur") { actions.relaunch() }
            }

            if model.ready {
                step(done: model.tried, title: "Try it",
                     detail: model.tried
                        ? "It works: your words went in. Hold \(model.hotkey) and talk in any app."
                        : "Click in the box, hold \(model.hotkey), say a few words and let go. They should appear here.") {
                    EmptyView()
                }
                VStack(alignment: .leading, spacing: Theme.Space.xsPlus) {
                    TextField("Your words appear here", text: $model.tryText, axis: .vertical)
                        .lineLimit(2...4)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Test box: dictate here to check Murmur works")
                    if !model.tried, let issue = model.lastIssue {
                        InlineMessage(kind: .error, text: "What went wrong: " + issue)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, 30)
            }

            if !(model.accessibility && model.inputMonitoring) {
                Text("Already switched on in System Settings but still not ticked here? After an update the old switch no longer applies.")
                    .captionStyle()
                Button("Reset Murmur's Permissions and Ask Again") { actions.resetPermissions() }
                    .controlSize(.small)
            }

            Divider()
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text("Optional: a local model for ⌃ cleanup and ⌃⌥ compose").themeFont(.headline)
                Text("Cleanup: \(model.cleanup) · Compose: \(model.compose)").captionStyle()
                if let local = model.localLLM {
                    Text("Found \(local)").captionStyle()
                } else {
                    Text(MarkdownView.inline(Self.ollamaAdvice(composeModel: LocalLLM.suggestedComposeModel())))
                        .captionStyle()
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Open Settings File") { actions.openSettingsFile() }
                    .buttonStyle(.link)
                    .themeFont(.caption)
                    .tint(Theme.accentText)
            }

            Spacer(minLength: 0)
            if model.ready {
                Toggle("Start Murmur when I log in", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { enabled in
                        actions.setLaunchAtLogin(enabled)
                        model.launchAtLogin = enabled
                    }))
            }
            HStack {
                if model.ready {
                    Label("Ready. Hold \(model.hotkey) and talk.", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.readyText)
                    Button("How to Use…") { actions.showHowTo() }
                }
                Spacer()
            }
        }
        .padding(Theme.Space.xxl)
        .frame(width: 560 * textScale)
        .fixedSize(horizontal: false, vertical: true)
        .tint(Theme.accent)
        .onAppear { if model.modelInstalled, let current = model.currentModel { choice = current } }
    }

    private var header: some View {
        let progress = model.progress
        return HStack(alignment: .center, spacing: Theme.Space.l) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(model.ready ? "Murmur is ready" : "Welcome to Murmur").themeFont(.title)
                Text("Hold \(model.hotkey), talk, let go: your words appear wherever you're typing.")
                    .themeFont(.callout).foregroundStyle(Theme.secondaryText)
                HStack(spacing: Theme.Space.s) {
                    ProgressView(value: Double(progress.done), total: Double(max(1, progress.total)))
                        .progressViewStyle(.linear)
                        .frame(maxWidth: 220)
                    Text("\(progress.done) of \(progress.total) done").captionStyle().monospacedDigit()
                }
                .padding(.top, Theme.Space.xxs)
            }
        }
        .padding(.bottom, Theme.Space.xs)
    }

    /// The choice of model sits inside its step's card, so it reads as part of that step.
    @ViewBuilder
    private var modelStep: some View {
        stepCard(done: model.modelInstalled && !downloader.isDownloading, title: "Download a speech model",
                 detail: model.modelInstalled
                    ? "Using \(model.currentModel?.title ?? "your configured model"). Switch any time in Settings → Speech."
                    : "Stays on this Mac. Nothing you say is uploaded.",
                 buttons: { EmptyView() }) {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    ForEach(WhisperModelOption.catalog) { option in
                        ModelChoiceRow(option: option, chosen: option == choice,
                                       recommended: option == WhisperModelOption.recommended()) { choice = option }
                    }
                }
                .disabled(downloader.isDownloading)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Speech model")

                switch downloader.state {
                case let .downloading(option, progress):
                    HStack {
                        ProgressView(value: progress)
                        Text("\(Int(progress * 100))% of \(option.megabytes) MB").themeFont(.caption).monospacedDigit()
                        Button("Cancel") { actions.cancelDownload() }
                    }
                case let .failed(message):
                    InlineMessage(kind: .error, text: message)
                    Button("Try Again") { actions.download(choice) }
                case .idle:
                    Button(model.modelInstalled && choice == model.currentModel ? "Downloaded" : "Download and Use") {
                        actions.download(choice)
                    }
                    .disabled(model.modelInstalled && choice == model.currentModel)
                }
            }
            .controlSize(.small)
            .padding(.top, Theme.Space.xs)
        }
    }

    /// A step as a card: a green check once done, a ring until then, with the buttons that do it.
    private func step<Buttons: View>(done: Bool, title: String, detail: String,
                                     @ViewBuilder buttons: () -> Buttons) -> some View {
        stepCard(done: done, title: title, detail: detail, buttons: buttons) { EmptyView() }
    }

    /// A command as a code span that never breaks across lines.
    static func code(_ command: String) -> String {
        "`" + command.replacingOccurrences(of: " ", with: "\u{00A0}") + "`"
    }

    /// What to install for cleanup and compose: one model when this Mac's best compose model is
    /// the cleanup model too.
    static func ollamaAdvice(composeModel: String) -> String {
        let start = "Install Ollama (" + code("brew install ollama") + ", then " + code("ollama serve") + "), then run "
        if composeModel == "qwen3:4b" {
            return start + code("ollama pull qwen3:4b") + ". It does both cleanup and compose on this Mac."
        }
        return start + code("ollama pull qwen3:4b") + " for cleanup and " + code("ollama pull \(composeModel)")
            + " for compose. On an 8 GB Mac, use qwen3:4b for both."
    }

    /// A step as a card; `extra` shows inside it whether or not the step is done. A step still to
    /// do is tinted with the accent.
    private func stepCard<Buttons: View, Extra: View>(done: Bool, title: String, detail: String,
                                                      @ViewBuilder buttons: () -> Buttons,
                                                      @ViewBuilder extra: () -> Extra) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.sPlus) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? Theme.ready : Theme.accent)
                .themeFont(.section)
                .contentTransition(.symbolEffect(.replace))
                .accessibilityLabel(done ? "Done" : "Not done yet")
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(title).themeFont(.headline)
                // Commands in the text are `code`, set in the monospaced font.
                Text(MarkdownView.inline(detail)).captionStyle().fixedSize(horizontal: false, vertical: true)
                if !done {
                    HStack { buttons() }.controlSize(.small).padding(.top, Theme.Space.xxs)
                }
                extra()
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Space.m)
        .cardBackground(done ? Theme.fillCard : Theme.accent.opacity(0.07))
        .motion(Theme.Motion.fade, value: done)
    }
}

/// One speech model to choose: a radio mark, its name, what it's like and its size. Drawn here
/// rather than with the system radio group, whose unselected buttons read as disabled on macOS 26.
private struct ModelChoiceRow: View {
    let option: WhisperModelOption
    let chosen: Bool
    let recommended: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                Image(systemName: chosen ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(chosen ? Theme.accent : Theme.secondaryText)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(option.title + (recommended ? " · recommended for this Mac" : "")).themeFont(.callout).fontWeight(.medium)
                    Text("\(option.detail) · \(option.megabytes) MB").captionStyle()
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Space.xs)
            .padding(.vertical, 3)
        }
        .buttonStyle(RowButtonStyle(cornerRadius: Theme.Radius.small))
        .accessibilityLabel("\(option.title), \(option.detail), \(option.megabytes) megabytes" + (recommended ? ", recommended" : ""))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// Homebrew, which provides whisper.cpp.
enum Homebrew {
    /// Apple Silicon installs to /opt/homebrew; older setups used /usr/local.
    static var isInstalled: Bool {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].contains { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static let whisperCommand = "brew install whisper-cpp"

    /// Homebrew's official installer, then `brew` on the PATH for this and future Terminal windows,
    /// then whisper.cpp. Each step runs only if the one before it worked.
    static let everythingCommand =
        #"/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" && "#
        + #"(grep -q 'brew shellenv' ~/.zprofile 2>/dev/null || echo 'eval "$(/opt/homebrew/bin/brew shellenv)"' >> ~/.zprofile) && "#
        + #"eval "$(/opt/homebrew/bin/brew shellenv)" && brew install whisper-cpp"#
}
#endif
