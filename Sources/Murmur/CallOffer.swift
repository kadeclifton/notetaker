#if os(macOS)
import AppKit
import QuartzCore
import SwiftUI
import MurmurCore
import MurmurWidgetViews

/// Watches for a call starting (another app holding the microphone while Zoom, Teams, FaceTime or a
/// browser runs) and offers to take meeting notes; and, while notes are being taken, for the call
/// ending, to offer to stop. Only asks; never starts or stops anything on its own.
@MainActor
final class CallWatcher {
    /// Whether Murmur is recording (dictation or a meeting), so its own microphone use is ignored.
    var isMurmurRecording: () -> Bool = { false }
    var onAccept: (() -> Void)?
    var onNeverAsk: (() -> Void)?
    /// Seconds since anyone was heard in the meeting being recorded; nil when none is.
    var secondsSinceSpeech: () -> TimeInterval? = { nil }
    var onStopMeeting: (() -> Void)?
    var onNeverOfferStop: (() -> Void)?

    /// The banner on screen, if any: an offer to start notes or to stop them.
    private var showing: CallOfferContent.Kind?
    private var endDetector = CallEndDetector()
    private var meetingTimer: Timer?

    /// Looks every 10 s while meeting notes record, if `enabled`.
    func watchMeeting(_ enabled: Bool) {
        meetingTimer?.invalidate()
        meetingTimer = nil
        endDetector = CallEndDetector()
        if showing == .stop { dismiss() }
        guard enabled else { return }
        meetingTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.checkMeeting() }
        }
    }

    private func checkMeeting() {
        guard let since = secondsSinceSpeech() else { watchMeeting(false); return }
        let others = AudioDevices.otherAppsUsingInput()
        if others == true, showing == .stop { dismiss() }
        if endDetector.update(othersUsingMic: others, sinceSpeech: since) {
            present(CallOfferContent.stop(callOver: others == false, icon: NSApp.applicationIconImage),
                    accept: { [weak self] in self?.onStopMeeting?() },
                    neverAction: { [weak self] in self?.onNeverOfferStop?() })
        }
    }

    private var detector = CallDetector()
    /// Only runs for the few seconds a newly busy microphone takes to settle; after that, macOS
    /// announces what could change the answer (the mic going quiet, an app launching).
    private var timer: Timer?
    private var stopObservingDevices: (() -> Void)?
    private var stopObservingUse: (() -> Void)?
    private var stopObservingApps: (() -> Void)?
    private var launchObserver: NSObjectProtocol?
    private var panel: NSPanel?
    private var closeTimer: Timer?

    /// Nothing runs while no microphone is in use: macOS tells Murmur when one starts.
    func setEnabled(_ enabled: Bool) {
        timer?.invalidate()
        timer = nil
        stopObservingDevices?()
        stopObservingDevices = nil
        stopObservingUse?()
        stopObservingUse = nil
        stopObservingApps?()
        stopObservingApps = nil
        if let launchObserver { NSWorkspace.shared.notificationCenter.removeObserver(launchObserver) }
        launchObserver = nil
        detector = CallDetector()
        guard enabled else {
            if showing == .start { dismiss() }
            return
        }
        stopObservingDevices = AudioDevices.observeChanges { [weak self] in self?.observeMicrophones() }
        // Where macOS names the app that records (14.2 and later): a call that starts recording from
        // a headset already busy playing sound changes nothing about the device itself.
        if #available(macOS 14.2, *) {
            stopObservingApps = AudioDevices.observeAppsRecording { [weak self] in self?.poll() }
        }
        // A call app opened while some other app already holds the mic.
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        observeMicrophones()
    }

    private func observeMicrophones() {
        stopObservingUse?()
        stopObservingUse = AudioDevices.observeInUse(AudioDevices.inputs()) { [weak self] in self?.poll() }
        poll()
    }

    private func poll() {
        let murmur = isMurmurRecording()
        let deviceRunning = AudioDevices.anyInputInUse()
        // Where macOS names the app that records (14.2 and later), only another app recording counts:
        // a headset's microphone device also runs while it merely plays sound, and Murmur's own
        // recording is not a call. Before that, any running microphone counts.
        let othersRecording = deviceRunning ? AudioDevices.otherAppsUsingInput() : false
        let busy = murmur || (othersRecording ?? deviceRunning)
        var apps = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        if let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier {
            apps.removeAll { $0 == front }
            apps.insert(front, at: 0)
        }
        if showing == .start, murmur || !busy { dismiss() }
        let offer = detector.update(micBusy: busy, runningApps: apps, murmurRecording: murmur)
        // Look again every 2 s only while that can still change the answer: for a call, the first
        // few seconds; never for the rest of it, nor while Murmur itself records.
        if detector.wantsAnotherLook() {
            if timer == nil {
                timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                    Task { @MainActor [weak self] in self?.poll() }
                }
            }
        } else {
            timer?.invalidate()
            timer = nil
        }
        if let app = offer {
            // The same app the detector named: the first running one it knows, frontmost first.
            let bundleID = apps.first { CallDetector.meetingApps[$0] != nil }
            present(CallOfferContent.start(app: app, icon: bundleID.flatMap(Self.icon(bundleID:))),
                    accept: { [weak self] in self?.onAccept?() },
                    neverAction: { [weak self] in self?.onNeverAsk?() })
        }
    }

    /// The call app's own icon, so the banner says at a glance which call it means.
    static func icon(bundleID: String) -> NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    /// Slides in at the top right, where notifications appear. It never takes focus, so the call
    /// app keeps the keyboard. An offer to start leaves after 45 s, or 10 s after the pointer
    /// leaves it, and stays while the pointer is on it; an offer to stop stays until answered, as
    /// the summary is worth not missing.
    private func present(_ content: CallOfferContent,
                         accept: @escaping () -> Void, neverAction: @escaping () -> Void) {
        dismiss()
        let panel = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: CallOfferView.width, height: 120),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Clicks reach the buttons, but the call app keeps the keyboard: the panel becomes key
        // only if a control needs it, and buttons alone never do.
        panel.becomesKeyOnlyIfNeeded = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let lifetime: TimeInterval? = content.kind == .start ? 45 : nil
        let view = CallOfferView(content: content,
                                 accept: { [weak self] in self?.dismiss(); accept() },
                                 later: { [weak self] in self?.dismiss() },
                                 neverAction: { [weak self] in self?.dismiss(); neverAction() },
                                 hovering: { [weak self] inside in self?.holdOpen(inside) })
        let hosting = NSHostingView(rootView: view.followsTextSize())
        panel.contentView = hosting
        let size = hosting.fittingSize
        if let screen = NSScreen.main {
            let area = screen.visibleFrame
            let final = NSRect(x: area.maxX - size.width - 12, y: area.maxY - size.height - 10, width: size.width, height: size.height)
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                panel.setFrame(final, display: true)
                panel.orderFrontRegardless()
            } else {
                panel.setFrame(final.offsetBy(dx: 40, dy: 0), display: true)
                panel.alphaValue = 0
                panel.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.28
                    context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
                    panel.animator().setFrame(final, display: true)
                    panel.animator().alphaValue = 1
                }
            }
        } else {
            panel.setContentSize(size)
            panel.orderFrontRegardless()
        }
        self.panel = panel
        showing = content.kind
        if let lifetime { scheduleClose(after: lifetime) }
        // The banner never takes focus, so VoiceOver users hear it instead.
        VoiceOverAnnouncer.announce("Murmur: \(content.title) \(content.message)")
    }

    private func scheduleClose(after seconds: TimeInterval) {
        closeTimer?.invalidate()
        closeTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in self?.dismiss() }
        }
    }

    /// The pointer on an offer to start: you are reading it, so it waits for your answer. Once the
    /// pointer leaves, it goes away by itself again a little later.
    private func holdOpen(_ inside: Bool) {
        guard showing == .start else { return }
        if inside {
            closeTimer?.invalidate()
            closeTimer = nil
        } else {
            scheduleClose(after: 10)
        }
    }

    func dismiss() {
        closeTimer?.invalidate()
        closeTimer = nil
        panel?.orderOut(nil)
        panel = nil
        showing = nil
    }
}

/// What a banner says.
struct CallOfferContent {
    enum Kind { case start, stop }
    var kind: Kind
    var title: String
    var message: String
    var primary: String
    var secondary: String
    var never: String
    var icon: NSImage?

    /// "Zoom is using the microphone…"
    static func start(app: String, icon: NSImage?) -> CallOfferContent {
        let named = app.prefix(1).uppercased() + app.dropFirst()
        return CallOfferContent(kind: .start, title: "Take notes for this call?",
                                message: "\(named) is using the microphone. Murmur can transcribe the call and write a summary when it ends.",
                                primary: "Take Notes", secondary: "Not Now", never: "Don't Ask Again", icon: icon)
    }

    /// While notes are taken: the call app let go of the microphone (`callOver`), or nobody has
    /// spoken for a while.
    static func stop(callOver: Bool, icon: NSImage?) -> CallOfferContent {
        CallOfferContent(kind: .stop,
                         title: callOver ? "The call seems to be over" : "Nobody has spoken for a while",
                         message: "Stop the meeting notes now and Murmur writes the summary.",
                         primary: "Stop and Summarize", secondary: "Keep Recording", never: "Don't Ask Again", icon: icon)
    }
}

/// A banner like a notification: the call app's icon with Murmur's bars on it, the question, and
/// the answers.
struct CallOfferView: View {
    let content: CallOfferContent
    let accept: () -> Void
    let later: () -> Void
    let neverAction: () -> Void
    var hovering: (Bool) -> Void = { _ in }
    @Environment(\.textScale) private var textScale

    static let width: CGFloat = 372

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack(alignment: .top, spacing: Theme.Space.m) {
                CallOfferIcon(icon: content.icon, kind: content.kind)
                VStack(alignment: .leading, spacing: 3) {
                    Text(content.title).themeFont(.headline)
                    Text(content.message)
                        .themeFont(.callout)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if content.kind == .start {
                        Label("Let the others know you're taking notes.", systemImage: "person.2")
                            .themeFont(.caption)
                            .foregroundStyle(Theme.secondaryText)
                            .padding(.top, Theme.Space.xxs)
                    }
                    Button(content.never, action: neverAction)
                        .buttonStyle(.link)
                        .themeFont(.caption)
                        .tint(Theme.accentText)
                        .padding(.top, Theme.Space.xxs)
                }
                Spacer(minLength: 0)
                Button(action: later) {
                    Image(systemName: "xmark")
                        .font(.system(size: (9 * textScale).rounded(), weight: .bold))
                        .frame(width: closeSide, height: closeSide)
                        .background(Circle().fill(Theme.fillCard))
                }
                .buttonStyle(RowButtonStyle(cornerRadius: closeSide / 2))
                .foregroundStyle(Theme.secondaryText)
                .help("Close")
                .accessibilityLabel("Close")
            }
            // The two real choices get the whole row, at their full width.
            HStack(spacing: Theme.Space.s) {
                Spacer(minLength: 0)
                Button(content.secondary, action: later)
                    .fixedSize()
                Button(content.primary, action: accept)
                    .buttonStyle(.borderedProminent)
                    .tint(content.kind == .stop ? Theme.destructive : Theme.accent)
                    .fixedSize()
            }
            // Lined up with the text, past the icon.
            .padding(.leading, CallOfferIcon.size + Theme.Space.m)
        }
        .padding(Theme.Space.l)
        .frame(width: Self.width * textScale)
        .panelSurface(material: .popover)
        .onHover(perform: hovering)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(content.title)
    }

    /// The close button's circle, growing with the text size.
    private var closeSide: CGFloat { (22 * textScale).rounded() }
}

/// The call app's icon with Murmur's mark in a corner, or Murmur's own icon.
private struct CallOfferIcon: View {
    let icon: NSImage?
    let kind: CallOfferContent.Kind

    static let size: CGFloat = 36

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let icon {
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: Self.size, height: Self.size)
            } else {
                IconTile(symbol: "waveform", color: Theme.accent, size: Self.size)
            }
            if kind == .start {
                Circle()
                    .fill(Theme.gradient)
                    .frame(width: 18, height: 18)
                    .overlay { BrandBars(height: 7, fill: .color(.white)) }
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1.5))
                    .offset(x: 4, y: 4)
            }
        }
        .frame(width: Self.size, height: Self.size)
        .accessibilityHidden(true)
    }
}
#endif
