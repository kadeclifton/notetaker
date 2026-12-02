#if os(macOS)
import AppKit
import SwiftUI
import MurmurCore
import MurmurWidgetViews

/// One Compose run: what was said, what is being written, and how.
@MainActor
final class ComposeSession: ObservableObject {
    enum Phase: Equatable {
        case transcribing
        case writing
        case done
        case failed(String)
    }

    @Published var phase: Phase = .transcribing
    @Published var transcript = ""
    @Published var text = ""
    @Published var style: ComposeStyle = .auto
    /// Why this style: "you said so", "for Slack".
    @Published var styleNote = ""
    @Published var modelName = ""
    @Published var showTranscript = false
    @Published var editing = false
    /// "Written in 8.2 s".
    @Published var timing: String?

    let context: TargetContext
    /// The app to insert into: the one in front when the recording ended.
    let target: NSRunningApplication?
    var entry: LibraryEntry?

    init(context: TargetContext, target: NSRunningApplication?) {
        self.context = context
        self.target = target
    }

    var isBusy: Bool { phase == .transcribing || phase == .writing }
    /// What Insert and Copy use: the writing, or what was said if nothing got written.
    var output: String { text.isEmpty ? transcript : text }
}

/// Runs Compose after a hotkey+⌃⌥ recording: transcribes, streams the writing into a preview
/// panel, and inserts it only when asked. Every piece is saved to the library as it goes.
@MainActor
final class ComposeController: NSObject, NSWindowDelegate {
    struct Setup {
        var pipeline: DictationPipeline
        var composer: Composer?
        var store: LibraryStore
        var insertion: InsertionConfig
        var defaultStyle: ComposeStyle
    }

    private let inserter: TextInserter
    private var panel: NSPanel?
    private(set) var session: ComposeSession?
    private var setup: Setup?
    private var task: Task<Void, Never>?

    /// Called after something was saved to the library.
    var onSaved: (() -> Void)?
    /// Short messages for the pill ("Copied").
    var onMessage: ((String) -> Void)?
    /// "2.1 s transcribe + 9.4 s compose (Ollama qwen3:30b)", for Settings → Speech ("Last
    /// dictation") and the diagnostics.
    var onTiming: ((String) -> Void)?
    /// Text that was inserted (with how) or copied (nil), for the Recent list.
    var onDelivered: ((String, TextInserter.Outcome?) -> Void)?
    /// The panel appeared (true) or went away (false).
    var onVisibilityChange: ((Bool) -> Void)?

    init(inserter: TextInserter) {
        self.inserter = inserter
    }

    var isShowing: Bool { panel?.isVisible ?? false }

    func start(samples: [Float], early: Task<IncrementalTranscription?, Never>? = nil, setup: Setup,
               context: TargetContext, target: NSRunningApplication?) {
        dismiss()
        let session = ComposeSession(context: context, target: target)
        session.modelName = setup.composer?.name ?? "no model"
        self.session = session
        self.setup = setup
        show(session)
        task = Task { [weak self] in
            do {
                let result = try await setup.pipeline.run(samples: samples, incremental: await early?.value, context: context)
                guard let self, self.session === session, !Task.isCancelled else { return }
                guard !result.transcript.isEmpty else {
                    session.phase = .failed("No speech heard.")
                    return
                }
                session.transcript = result.transcript
                // Keep the ramble even if the writing fails or the panel is closed.
                self.save(session)
                await self.write(session, chosen: nil, temperature: 0.3, transcribeSeconds: result.transcribeSeconds)
            } catch {
                guard let self, self.session === session, !Self.isCancellation(error) else { return }
                session.phase = .failed("\(error)")
            }
        }
    }

    private func write(_ session: ComposeSession, chosen: ComposeStyle?, temperature: Double,
                       transcribeSeconds: TimeInterval? = nil) async {
        guard let setup else { return }
        let (style, source) = ComposeStyle.resolve(chosen: chosen, transcript: session.transcript,
                                                   context: session.context, defaultStyle: setup.defaultStyle)
        session.style = style
        session.styleNote = Self.describe(source)
        session.editing = false
        session.timing = nil
        guard let composer = setup.composer else {
            session.phase = .failed(ComposeError.noModel.description)
            return
        }
        session.phase = .writing
        session.text = ""
        let started = Date()
        do {
            for try await text in composer.write(session.transcript, style: style, context: session.context,
                                                 temperature: temperature) {
                guard self.session === session else { return }
                session.text = text
            }
            guard self.session === session, !Task.isCancelled else { return }
            let seconds = Date().timeIntervalSince(started)
            session.phase = .done
            session.timing = String(format: "Written in %.1f s", seconds)
            save(session)
            var timing = String(format: "%.1f s compose (%@)", seconds, composer.name)
            if let transcribeSeconds { timing = String(format: "%.1f s transcribe + ", transcribeSeconds) + timing }
            onTiming?(timing)
        } catch {
            guard self.session === session, !Self.isCancellation(error) else { return }
            let reason = (error as? URLError)?.code == .timedOut
                ? "The model took longer than compose.timeoutSeconds. A smaller Compose model (Settings → Writing) is quicker."
                : "\(error)"
            session.phase = .failed(reason)
        }
    }

    // MARK: Panel actions

    func retry() { rewrite(chosen: session?.style, temperature: 0.8) }

    func restyle(_ style: ComposeStyle) { rewrite(chosen: style, temperature: 0.3) }

    private func rewrite(chosen: ComposeStyle?, temperature: Double) {
        guard let session, !session.transcript.isEmpty else { return }
        task?.cancel()
        task = Task { [weak self] in await self?.write(session, chosen: chosen, temperature: temperature) }
    }

    func insert() {
        guard let session, let setup else { return }
        let text = session.output
        guard !text.isEmpty else { return }
        dismiss()
        Task { [inserter, weak self] in
            // Hand focus back to the app the text is for, then paste as usual.
            _ = session.target?.activate()
            try? await Task.sleep(nanoseconds: 250_000_000)
            let outcome = await inserter.insert(text, config: setup.insertion)
            self?.onDelivered?(text, outcome)
        }
    }

    func copy() {
        guard let session else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(session.output, forType: .string)
        onDelivered?(session.output, nil)
        dismiss()
        onMessage?("Copied")
    }

    /// Insert, Copy, Esc, Close, or a new recording: stop writing, save, and put the panel away.
    /// Nothing is lost: what was said (and anything written) is in the library.
    func dismiss() {
        task?.cancel()
        task = nil
        if let session { save(session) }
        session = nil
        setup = nil
        panel?.orderOut(nil)
        // Let go of the old session's view, so a spinner from a piece that was still being
        // written doesn't keep turning in the hidden panel. The next session brings its own.
        panel?.contentView = nil
        onVisibilityChange?(false)
    }

    func windowWillClose(_ notification: Notification) {
        dismiss()
    }

    // MARK: Library

    private func save(_ session: ComposeSession) {
        guard let setup, !session.transcript.isEmpty else { return }
        var entry = session.entry ?? LibraryEntry(style: session.style, app: session.context.appName,
                                                  text: "", transcript: session.transcript)
        entry.style = session.style
        entry.transcript = session.transcript
        // Half-written text is not worth keeping; finished (and edited) text is.
        if session.phase == .done {
            entry.text = session.text
            entry.model = session.modelName
        }
        guard entry != session.entry else { return }
        do {
            session.entry = try setup.store.save(entry)
            onSaved?()
        } catch {
            NSLog("Murmur: could not save to the library: %@", "\(error)")
        }
    }

    // MARK: Window

    private func show(_ session: ComposeSession) {
        let view = ComposeView(session: session, controller: self)
        if panel == nil {
            let panel = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 460),
                                     styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            // The material shows through: the panel floats over your work like a sheet of glass.
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.isMovableByWindowBackground = true
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.becomesKeyOnlyIfNeeded = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.minSize = Self.minSize
            panel.delegate = self
            self.panel = panel
        }
        guard let panel else { return }
        panel.contentView = NSHostingView(rootView: view)
        if !panel.isVisible {
            let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
            if let frame = screen?.visibleFrame {
                let size = panel.frame.size
                panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2 + frame.height * 0.08))
            }
        }
        // Takes the keyboard (⏎, Esc) without activating Murmur, so the app underneath stays in front.
        panel.makeKeyAndOrderFront(nil)
        onVisibilityChange?(true)
    }

    private static func describe(_ source: ComposeStyle.Source) -> String {
        switch source {
        case .chosen: return ""
        case .spoken: return "you asked for it"
        case let .app(name): return "for \(name)"
        case .setting: return "your default"
        case .fallback: return ""
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    /// The smallest the panel can be made, for the panel and its content alike.
    static let minSize = CGSize(width: 480, height: 320)
}

struct ComposeView: View {
    @ObservedObject var session: ComposeSession
    let controller: ComposeController

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            ComposeHeader(session: session)
            StylePicker(session: session, restyle: controller.restyle)
            writing
            if !session.transcript.isEmpty {
                DisclosureGroup("What I said", isExpanded: $session.showTranscript) {
                    ScrollView {
                        Text(session.transcript)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 110)
                    .padding(.top, Theme.Space.xs)
                }
                .themeFont(.callout)
                .foregroundStyle(Theme.secondaryText)
            }
            buttons
        }
        .padding(.horizontal, Theme.Space.xl)
        .padding(.top, Theme.Space.xxxl)
        .padding(.bottom, Theme.Space.l)
        .frame(minWidth: ComposeController.minSize.width, minHeight: ComposeController.minSize.height)
        .background(VisualEffectBackground(material: .popover, cornerRadius: 0).ignoresSafeArea())
        .tint(Theme.accent)
        .followsTextSize()
    }

    /// The writing on a card; a caret at its end while the model is still writing.
    @ViewBuilder
    private var writing: some View {
        if case let .failed(message) = session.phase {
            InlineMessage(kind: .warning, text: message)
        }
        Group {
            if session.editing {
                TextEditor(text: $session.text)
                    .themeFont(.reading)
                    .scrollContentBackground(.hidden)
                    .padding(Theme.Space.s)
            } else {
                ScrollView {
                    Text(Self.rendered(shownText, caret: session.phase == .writing))
                        .themeFont(.reading)
                        .lineSpacing(2)
                        .foregroundStyle(session.text.isEmpty ? Theme.secondaryText : Color.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Theme.Space.l)
                }
            }
        }
        .frame(maxHeight: .infinity)
        .cardBackground()
        // Editing looks like a focused field: the focus ring around the card.
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            .strokeBorder(Theme.focusRing, lineWidth: 2)
            .opacity(session.editing ? 1 : 0))
        .motion(Theme.Motion.quick, value: session.editing)
    }

    private var shownText: String {
        if !session.text.isEmpty { return session.text }
        switch session.phase {
        case .transcribing: return "Listening back to what you said…"
        case .writing: return "Thinking it through…"
        case .done, .failed: return session.transcript
        }
    }

    private var buttons: some View {
        HStack(spacing: Theme.Space.s) {
            Button { controller.retry() } label: { Label("Try Again", systemImage: "arrow.clockwise") }
                .keyboardShortcut("r", modifiers: .command)
                .help("Write it again (⌘R)")
                .disabled(session.isBusy || session.transcript.isEmpty)
            Button { session.editing.toggle() } label: {
                Label(session.editing ? "Done" : "Edit", systemImage: session.editing ? "checkmark" : "pencil")
            }
            .keyboardShortcut("e", modifiers: .command)
            .help(session.editing ? "Done editing (⌘E)" : "Edit it before it goes in (⌘E)")
            .disabled(session.isBusy)
            Spacer(minLength: Theme.Space.s)
            if session.entry != nil {
                Label("In your Library", systemImage: "checkmark.circle")
                    .themeFont(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .help("Every piece is kept in the Library with what you said")
            }
            Button("Close") { controller.dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Copy") { controller.copy() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .help("Copy it and close (⇧⌘C)")
                .disabled(session.output.isEmpty)
            Button("Insert") { controller.insert() }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .help("Put it where you were typing (⏎)")
                .disabled(session.isBusy || session.output.isEmpty)
        }
        .controlSize(.regular)
    }

    /// Bold, italics and links show as such; line breaks and list markers stay as written. A caret
    /// in Murmur's blue follows the text while it streams in.
    static func rendered(_ text: String, caret: Bool = false) -> AttributedString {
        var result = MarkdownView.inline(text)
        if caret {
            var mark = AttributedString(" ▍")
            mark.foregroundColor = Theme.accent
            result.append(mark)
        }
        return result
    }
}

/// The mark, the title, and what it is doing or how long it took.
private struct ComposeHeader: View {
    @ObservedObject var session: ComposeSession

    var body: some View {
        HStack(spacing: Theme.Space.sPlus) {
            IconTile(symbol: "sparkles", fill: AnyShapeStyle(Theme.gradient), size: 26)
            VStack(alignment: .leading, spacing: 0) {
                Text("Compose").themeFont(.headline)
                if !session.styleNote.isEmpty {
                    Text(session.styleNote.prefix(1).uppercased() + session.styleNote.dropFirst())
                        .captionStyle()
                }
            }
            Spacer(minLength: Theme.Space.s)
            progress.themeFont(.callout).foregroundStyle(Theme.secondaryText).lineLimit(1)
        }
    }

    @ViewBuilder
    private var progress: some View {
        switch session.phase {
        case .transcribing:
            HStack(spacing: Theme.Space.xsPlus) { ProgressView().controlSize(.small); Text("Transcribing…") }
        case .writing:
            HStack(spacing: Theme.Space.xsPlus) { ProgressView().controlSize(.small); Text("Writing with \(session.modelName)…") }
        case .done:
            Text([session.timing, session.modelName].compactMap { $0 }.joined(separator: " · "))
        case .failed:
            EmptyView()
        }
    }
}

/// One chip per style; the chosen one filled with the accent. Picking another writes it again that
/// way. In a narrow window the row scrolls sideways rather than squeezing the chips.
private struct StylePicker: View {
    @ObservedObject var session: ComposeSession
    let restyle: (ComposeStyle) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            chips
            ScrollView(.horizontal, showsIndicators: false) { chips }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Style")
    }

    private var chips: some View {
        HStack(spacing: Theme.Space.xsPlus) {
            ForEach(ComposeStyle.allCases, id: \.self) { style in
                Button(style.title) { restyle(style) }
                    .buttonStyle(ChipButtonStyle(chosen: style == session.style))
                    .disabled(session.transcript.isEmpty)
                    .accessibilityAddTraits(style == session.style ? .isSelected : [])
                    .help(style == session.style ? "Written as \(style.title.lowercased())" : "Write it again as \(style.title.lowercased())")
            }
        }
        .fixedSize()
    }
}
#endif
