#if os(macOS)
import AppKit
import SwiftUI
import MurmurCore
import MurmurWidgetViews

/// The meeting transcript as it is written, refreshed every couple of seconds while it is open and
/// a meeting is recording or finishing.
@MainActor
final class MeetingLiveWindowController {
    let model = MeetingLiveModel()
    private var window: NSWindow?
    private var timer: Timer?

    /// The smallest the window can be made, for the window and its content alike.
    static let minSize = CGSize(width: 380, height: 320)

    init() {
        model.onPin = { [weak self] pinned in self?.window?.level = pinned ? .floating : .normal }
    }

    func show(controller: DictationController) {
        model.controller = controller
        model.refresh()
        makeWindow()
        model.isShown = true
        NSApp.bringToFront()
        window?.makeKeyAndOrderFront(nil)
        startPolling()
    }

    /// A meeting started or ended: show it now if the window is open, and follow it while it runs.
    func refreshIfOpen() {
        guard let window, window.isVisible || window.isMiniaturized else { return }
        model.refresh()
        startPolling()
    }

    /// Only while the window is open and a meeting records or finishes: the transcript grows about
    /// every 30 s, the clock ticks by itself. A minimized window counts as open, so it is current
    /// when it comes back. After the meeting, one last refresh picks up the summary, then it stops.
    private func startPolling() {
        guard timer == nil, model.meetingInProgress else { return }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func poll() {
        if let window, window.isVisible || window.isMiniaturized {
            model.refresh()
            if model.meetingInProgress { return }
        }
        timer?.invalidate()
        timer = nil
    }

    /// Whether anyone can see the window: open, not minimized, and not covered or on another Space.
    /// Its looping animations (the recording light, the typing dots) run only then.
    private func updateShown(closing: Bool) {
        guard let window, !closing else {
            if model.isShown { model.isShown = false }
            return
        }
        let shown = window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
        if model.isShown != shown { model.isShown = shown }
    }

    /// Sample turns without a meeting, for the screenshot tests.
    func showPreview(turns: [MeetingSegment], elapsed: TimeInterval, pending: Int, warning: String? = nil) -> NSWindow? {
        model.preview(turns: turns, elapsed: elapsed, pending: pending, warning: warning)
        makeWindow()
        model.isShown = true
        window?.makeKeyAndOrderFront(nil)
        return window
    }

    private func makeWindow() {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 620),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.title = "Meeting Transcript"
            window.contentView = NSHostingView(rootView: MeetingLiveView(model: model))
            window.contentMinSize = Self.minSize
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("MurmurMeetingLive")
            if window.frame.origin == .zero { window.center() }
            window.level = model.pinned ? .floating : .normal
            self.window = window
            // The recording light and the typing dots stop while nobody can see them: closed,
            // minimized, or hidden behind other windows or on another Space.
            let center = NotificationCenter.default
            for name in [NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification,
                         NSWindow.didDeminiaturizeNotification, NSWindow.didChangeOcclusionStateNotification] {
                let closing = name == NSWindow.willCloseNotification
                center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.updateShown(closing: closing) }
                }
            }
        }
    }
}

@MainActor
final class MeetingLiveModel: ObservableObject {
    weak var controller: DictationController?
    /// Whether the window is open and not minimized; its animations run only then.
    @Published var isShown = false
    @Published private(set) var turns: [MeetingSegment] = []
    /// When the recording started: the clock counts from it, so it is right to the second.
    @Published private(set) var started: Date?
    @Published private(set) var pending = 0
    @Published private(set) var status: String?
    @Published private(set) var recording = false
    /// The latest problem with the recording ("Call audio stopped…"), so it is seen while it matters.
    @Published private(set) var warning: String?
    /// The finished meeting's summary to copy, once it is written.
    @Published private(set) var summary: String?
    /// Floats above other windows, to keep the transcript beside the call.
    @Published var pinned = UserDefaults.standard.bool(forKey: "meetingLivePinned") {
        didSet {
            UserDefaults.standard.set(pinned, forKey: "meetingLivePinned")
            onPin?(pinned)
        }
    }
    var onPin: ((Bool) -> Void)?
    private var summaryRead = false
    /// How many transcript segments `turns` was made from.
    private var segmentsShown = -1
    private(set) var fileURL: URL?

    /// A meeting is recording, or still finishing (transcribing the last pieces, writing the summary).
    var meetingInProgress: Bool { controller.map { $0.meeting != nil || $0.meetingStatus != nil } ?? false }

    /// Reads the meeting's state. Each value is set only when it changed, so an unchanged state
    /// redraws nothing.
    func refresh() {
        guard let controller else { return }
        let newStatus = controller.meetingStatus
        if status != newStatus { status = newStatus }
        if let meeting = controller.meeting {
            if meeting.fileURL != fileURL {
                if summary != nil { summary = nil }
                summaryRead = false
                segmentsShown = -1
            }
            if !recording { recording = true }
            // Grouping into turns reads the whole transcript: only when a piece has added to it.
            let transcript = meeting.liveTranscript
            if transcript.segments.count != segmentsShown {
                segmentsShown = transcript.segments.count
                let latest = transcript.turns()
                if latest != turns { turns = latest }
            }
            if started != meeting.startedAt { started = meeting.startedAt }
            if pending != meeting.piecesPending { pending = meeting.piecesPending }
            let latestWarning = meeting.warnings.last
            if warning != latestWarning { warning = latestWarning }
            fileURL = meeting.fileURL
        } else {
            if recording { recording = false }
            if started != nil { started = nil }
            if warning != nil { warning = nil }
            // Nothing is being transcribed any more, whatever the last look saw.
            if pending != 0 { pending = 0 }
            // Once the meeting has finished writing (no status left), read its summary once.
            if !summaryRead, status == nil, let fileURL, let text = try? String(contentsOf: fileURL, encoding: .utf8) {
                summaryRead = true
                summary = MeetingFile.parse(text, url: fileURL, fallbackDate: Date())?.shareableSummary
            }
        }
    }

    func stop() { controller?.stopMeeting() }

    /// A meeting in progress, made up: for the screenshot tests.
    func preview(turns: [MeetingSegment], elapsed: TimeInterval, pending: Int, warning: String?) {
        controller = nil
        self.turns = turns
        self.pending = pending
        self.warning = warning
        status = nil
        recording = true
        started = Date().addingTimeInterval(-elapsed)
    }

    func openFile() {
        if let fileURL { NSWorkspace.shared.open(fileURL) }
    }
}

private struct MeetingLiveView: View {
    @ObservedObject var model: MeetingLiveModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Space.m) {
                    ForEach(Array(model.turns.enumerated()), id: \.offset) { index, turn in
                        TranscriptBubble(speaker: turn.speaker.rawValue, time: MeetingTranscript.clock(turn.start), text: turn.text)
                            .id(index)
                            // New turns rise into place; with Reduce Motion they only fade in.
                            .transition(reduceMotion ? AnyTransition.opacity
                                                     : AnyTransition.opacity.combined(with: .move(edge: .bottom)))
                    }
                    if model.pending > 0 {
                        TypingIndicator().id("pending").transition(.opacity)
                    }
                }
                .padding(.horizontal, Theme.Space.l)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .motion(Theme.Motion.standard, value: model.turns.count)
                .motion(Theme.Motion.fade, value: model.pending > 0)
            }
            .overlay {
                if model.turns.isEmpty { emptyState }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    MeetingHeader(model: model)
                    if let warning = model.warning { WarningStrip(text: warning) }
                }
                .background(.bar)
                .overlay(alignment: .bottom) { Divider() }
            }
            .onChange(of: model.turns.count) { _, count in
                withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(count - 1, anchor: .bottom) }
            }
        }
        .frame(minWidth: MeetingLiveWindowController.minSize.width, minHeight: MeetingLiveWindowController.minSize.height)
        .tint(Theme.accent)
        .followsTextSize()
        .environment(\.animationsRunning, model.isShown)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(model.recording ? "Listening…" : "No meeting is being recorded",
                  systemImage: model.recording ? "waveform" : "person.2.wave.2")
        } description: {
            Text(model.recording
                 ? "Text appears here about every 30 seconds, as each piece is transcribed. Your words show on the right."
                 : "Start Meeting Notes from the menu bar or with its shortcut.")
        }
    }
}

/// Under the title bar: the recording light and clock, then the actions.
private struct MeetingHeader: View {
    @ObservedObject var model: MeetingLiveModel
    /// The clock ticks only while the window can be seen; otherwise it shows the time it was hidden.
    @Environment(\.animationsRunning) private var running

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            state
            Spacer(minLength: Theme.Space.s)
            Toggle(isOn: $model.pinned) { Label("Keep on Top", systemImage: model.pinned ? "pin.fill" : "pin").labelStyle(.iconOnly) }
                .toggleStyle(.button)
                .buttonStyle(.bordered)
                .help(model.pinned ? "Stop keeping this window on top" : "Keep this window on top, beside the call")
                .accessibilityLabel("Keep on top")
            if model.summary != nil { CopyButton(title: "Copy Summary", text: model.summary) }
            if model.fileURL != nil, !model.recording { Button("Open Notes") { model.openFile() } }
            if model.recording && model.status == nil {
                Button { model.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.destructive)
                    .help("Stop and write the summary")
            }
        }
        .padding(.leading, Theme.Space.l)
        .padding(.trailing, 14)
        .padding(.vertical, Theme.Space.sPlus)
    }

    @ViewBuilder
    private var state: some View {
        if let status = model.status {
            HStack(spacing: Theme.Space.s) {
                Spinner()
                Text(status).themeFont(.headline)
            }
        } else if model.recording, let started = model.started {
            HStack(spacing: Theme.Space.sPlus) {
                RecordingLight()
                VStack(alignment: .leading, spacing: 0) {
                    Text("Recording").themeFont(.captionStrong).foregroundStyle(Theme.recordingText)
                    Group {
                        if running {
                            Text(started, style: .timer)
                        } else {
                            Text(MeetingTranscript.clock(Date().timeIntervalSince(started)))
                        }
                    }
                    .themeFont(.display)
                    .monospacedDigit()
                }
                if model.pending > 0 {
                    Text("Transcribing…").captionStyle()
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            Label("Meeting ended", systemImage: "checkmark.circle.fill")
                .themeFont(.headline)
                .foregroundStyle(Theme.secondaryText)
        }
    }
}

/// A red light with a soft halo that breathes. Still with Reduce Motion.
private struct RecordingLight: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.animationsRunning) private var running
    @State private var on = false

    private var breathes: Bool { running && !reduceMotion }

    var body: some View {
        ZStack {
            Circle().fill(Theme.recording.opacity(0.25)).frame(width: 20, height: 20)
                .scaleEffect(on ? 1 : 0.6)
                .opacity(on ? 0.4 : 1)
            Circle().fill(Theme.recording).frame(width: 9, height: 9)
        }
        .animation(breathes ? .easeInOut(duration: 1.1).repeatForever(autoreverses: true) : nil, value: on)
        // Setting `on` without an animation is what ends the endless one.
        .onAppear { on = breathes }
        .onChange(of: breathes) { on = breathes }
        .accessibilityHidden(true)
    }
}

/// The latest problem with the recording, in orange, under the header.
private struct WarningStrip: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .themeFont(.callout)
            .foregroundStyle(Theme.attentionText)
            .lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Space.l)
            .padding(.vertical, Theme.Space.s)
            .background(Theme.attention.opacity(0.1))
    }
}
#endif
