#if os(macOS)
import AppKit
import QuartzCore
import SwiftUI
import MurmurCore
import MurmurWidgetViews

/// What the floating pill shows.
enum PillPhase: Equatable {
    case recording(RecordingMode)
    /// "Transcribing", then "Cleaning up"; Esc cancels.
    case processing(String)
    /// Something Murmur is busy with that Esc does not cancel ("Writing the summary…").
    case status(String)
    case message(String, isError: Bool)
    /// A dictation went in: "42 words".
    case done(String)

    /// Changes only when the pill's layout changes, not with the text in it; drives the transitions.
    var kind: String {
        switch self {
        case .recording(.hold): return "hold"
        case .recording(.handsFree): return "handsFree"
        case .processing, .status: return "busy"
        case .message: return "message"
        case .done: return "done"
        }
    }
}

@MainActor
final class PillModel: ObservableObject {
    /// How many recent loudness readings the waveform shows: 1.2 s at the recording tick of 20 a second.
    static let historyCount = 24

    @Published var phase: PillPhase = .processing("Transcribing")
    @Published var elapsed: TimeInterval = 0
    @Published var remaining: TimeInterval = 300
    /// Recent loudness, roughly 0...1. Each reading also scrolls the waveform.
    @Published var level: Float = 0 {
        didSet { levels = Array(levels.dropFirst()) + [level] }
    }
    @Published private(set) var levels = [Float](repeating: 0, count: PillModel.historyCount)
    @Published var hotkeyName = "fn"
    /// What this recording will become; changes when ⌃ or ⌃⌥ joins the hotkey.
    @Published var mode: DictationMode = .dictate
    /// Words transcribed so far in a long dictation (Apple's engine shows them within seconds).
    @Published var liveText = ""
    /// False while the pill fades in or out.
    @Published var visible = false

    func clearLevels() {
        levels = [Float](repeating: 0, count: Self.historyCount)
    }
}

/// A small always-on-top capsule, under the menu bar by default. It never takes focus, so the app
/// you are dictating into stays active, but it can be dragged anywhere; the spot is remembered.
/// It fades in, glides to its new size as its content changes, and fades out.
@MainActor
final class PillController {
    let model = PillModel()
    private let panel: NSPanel
    private let hosting: NSHostingView<PillRoot>
    private var flashTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    /// True while Murmur itself moves the pill, so only the user's drags are saved.
    private var positioning = false
    /// Resize animations still running; their moves are not the user's either.
    private var frameAnimations = 0
    /// The size the pill was last laid out at, so the 20-a-second ticks only resize when it changes.
    private var laidOutSize: CGSize?
    private var moveObserver: NSObjectProtocol?

    static let positionKey = "pillPosition"
    static let customXKey = "pillCustomX"
    static let customYKey = "pillCustomY"
    /// Long enough for SwiftUI's fade and spring to finish before the panel goes away.
    private static let fadeSeconds = 0.2

    /// Where the pill goes. Set from the menu; dragging it sets `.custom`.
    var position: PillPosition {
        get { PillPosition(rawValue: UserDefaults.standard.string(forKey: Self.positionKey) ?? "") ?? .default }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.positionKey)
            if panel.isVisible { layout(animated: false) }
        }
    }

    private var customAnchor: CGPoint? {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: Self.customXKey) != nil else { return nil }
        return CGPoint(x: defaults.double(forKey: Self.customXKey), y: defaults.double(forKey: Self.customYKey))
    }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init() {
        hosting = NSHostingView(rootView: PillRoot(model: model))
        // Report the pill's size without pinning the view to it, so the panel can glide between sizes.
        hosting.sizingOptions = [.intrinsicContentSize]
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 220, height: 48),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        // The capsule draws its own shadow; a window shadow would lag behind the resize animation.
        panel.hasShadow = false
        // Takes the mouse only so it can be dragged; a borderless panel never becomes key, so the
        // text field you are dictating into keeps the keyboard.
        panel.ignoresMouseEvents = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // The pill has no buttons, so a see-through layer on top takes every click and turns it into a drag.
        let container = NSView(frame: hosting.frame)
        hosting.autoresizingMask = [.width, .height]
        hosting.frame = container.bounds
        container.addSubview(hosting)
        let grip = DragOverlay(frame: container.bounds)
        grip.autoresizingMask = [.width, .height]
        grip.toolTip = "Drag to move"
        container.addSubview(grip)
        panel.contentView = container
        moveObserver = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel,
                                                              queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.userMoved() }
        }
    }

    func show(_ phase: PillPhase) {
        flashTask?.cancel()
        flashTask = nil
        hideTask?.cancel()
        hideTask = nil
        let appearing = !panel.isVisible
        if phase != model.phase || appearing { announce(phase) }
        if appearing, case .recording = phase { model.clearLevels() }
        model.phase = phase
        if appearing {
            layout(animated: false)
            panel.orderFrontRegardless()
        } else {
            relayout()
        }
        // Set after the panel is on screen, so SwiftUI animates the pill in rather than drawing it already there.
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.model.visible = true
            self.relayout()
        }
        // A phase change cross-fades; once the old content is gone the pill can shrink to the new one.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            self?.relayout()
        }
    }

    /// Shows a message, then runs `then` (default: hide) after `seconds`, unless something else is shown first.
    func flash(_ text: String, isError: Bool = false, seconds: TimeInterval = 1.4, then: (@MainActor () -> Void)? = nil) {
        flash(.message(text, isError: isError), seconds: seconds, then: then)
    }

    /// The check mark after a dictation goes in, briefly.
    func done(_ text: String, seconds: TimeInterval = 0.9, then: (@MainActor () -> Void)? = nil) {
        flash(.done(text), seconds: seconds, then: then)
    }

    private func flash(_ phase: PillPhase, seconds: TimeInterval, then: (@MainActor () -> Void)?) {
        show(phase)
        flashTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.flashTask = nil
            if let then { then() } else { self.hide() }
        }
    }

    var isFlashing: Bool { flashTask != nil }

    /// The panel itself, for the screenshot tests.
    var window: NSWindow { panel }

    /// The pill never takes VoiceOver focus, so VoiceOver users hear what it shows instead.
    private func announce(_ phase: PillPhase) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        let text: String
        switch phase {
        case .recording(.hold): text = model.mode == .dictate ? "Listening" : "Listening, \(model.mode.title)"
        case .recording(.handsFree): text = "Hands-free, listening. Tap \(model.hotkeyName) to finish."
        case let .processing(step): text = step
        case let .status(message): text = message
        case let .message(message, _): text = message
        case let .done(message): text = "Done, \(message)"
        }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func hide() {
        flashTask?.cancel()
        flashTask = nil
        guard panel.isVisible, hideTask == nil else { return }
        model.visible = false
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.fadeSeconds * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.hideTask = nil
            self.panel.orderOut(nil)
            self.laidOutSize = nil
        }
    }

    /// Resizes to fit the content (the text changes as the clock runs) and keeps it in place.
    func relayout() {
        guard panel.isVisible, hosting.fittingSize != laidOutSize else { return }
        layout(animated: true)
    }

    private func layout(animated: Bool) {
        let size = hosting.fittingSize
        guard let frame = screen()?.visibleFrame else { return }
        let origin = PillPlacement.origin(for: position, size: size, in: frame, custom: customAnchor)
        let target = NSRect(origin: origin, size: size)
        laidOutSize = size
        guard animated, !reduceMotion, panel.isVisible, panel.frame != target else {
            positioning = true
            panel.setFrame(target, display: true)
            positioning = false
            return
        }
        frameAnimations += 1
        let panel = panel
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(target, display: true)
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in self?.frameAnimations -= 1 }
        })
    }

    /// The screen with the mouse on it: where you are working.
    private func screen() -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
    }

    /// A drag: remember the spot, as a fraction of the screen so it carries over to other displays.
    private func userMoved() {
        guard !positioning, frameAnimations == 0, let frame = (panel.screen ?? screen())?.visibleFrame else { return }
        let anchor = PillPlacement.anchor(of: panel.frame, in: frame)
        let defaults = UserDefaults.standard
        defaults.set(Double(anchor.x), forKey: Self.customXKey)
        defaults.set(Double(anchor.y), forKey: Self.customYKey)
        defaults.set(PillPosition.custom.rawValue, forKey: Self.positionKey)
    }
}

/// Turns a press anywhere on the pill into a window drag, even though Murmur is not the active app.
private final class DragOverlay: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
}

/// The pill at the text size picked in Settings.
struct PillRoot: View {
    let model: PillModel

    var body: some View {
        PillView(model: model).followsTextSize()
    }
}

struct PillView: View {
    @ObservedObject var model: PillModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.textScale) private var textScale

    /// At the default text size; it grows with the text.
    static let height: CGFloat = 32
    /// Room around the capsule for its shadow.
    static let margin: CGFloat = 8
    /// Secondary text on the pill. The pill floats over any wallpaper, so this is the label color
    /// at 78% rather than the system gray: 4.9:1 or better on the dark HUD and on Liquid Glass over
    /// light, dark or mid-gray backgrounds.
    static let secondary = Color.primary.opacity(0.78)
    /// The waveform and the working bars: the pill is always dark, so white.
    static let ink = Color.white

    var body: some View {
        ZStack {
            content
                .id(model.phase.kind)
                .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.94)))
        }
        .font(.system(size: (12 * textScale).rounded(), weight: .medium, design: .rounded))
        .fixedSize()
        .padding(.horizontal, 14)
        // Fills the panel while it glides to a new size; the capsule clips what does not fit yet.
        .frame(minWidth: 0, maxWidth: .infinity)
        .frame(height: (Self.height * textScale).rounded())
        .clipShape(Capsule())
        .modifier(PillSurface(height: (Self.height * textScale).rounded()))
        .padding(Self.margin)
        .scaleEffect(model.visible || reduceMotion ? 1 : 0.88)
        .opacity(model.visible ? 1 : 0)
        .animation(.spring(response: 0.32, dampingFraction: 0.78), value: model.visible)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: model.phase.kind)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var content: some View {
        HStack(spacing: 8) {
            switch model.phase {
            case .recording(.hold):
                RecordingDot()
                listeningText
                ModeTag(mode: model.mode)
                Waveform(levels: model.levels)
                clock

            case .recording(.handsFree):
                Image(systemName: "lock.fill").font(.system(size: 9, weight: .semibold)).foregroundStyle(.orange)
                    .accessibilityHidden(true)
                if model.liveText.isEmpty { Text("Hands-free") } else { liveWords }
                ModeTag(mode: model.mode)
                Waveform(levels: model.levels)
                if model.remaining <= 30 {
                    Text("stops in \(Int(model.remaining.rounded(.up)))s").monospacedDigit().foregroundStyle(.orange)
                } else {
                    clock
                }
                HStack(spacing: 3) {
                    Text("tap")
                    KeyCap(model.hotkeyName)
                    Text("to finish")
                }
                .foregroundStyle(Self.secondary)

            case let .processing(step):
                ThinkingBars()
                Text(step).contentTransition(.opacity)
                HStack(spacing: 3) {
                    KeyCap("esc")
                    Text("to cancel")
                }
                .foregroundStyle(Self.secondary)

            case let .status(text):
                ThinkingBars()
                Text(text).lineLimit(1).frame(maxWidth: 440)

            case let .message(text, isError):
                Image(systemName: isError ? "exclamationmark.triangle.fill" : "xmark.circle.fill")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isError ? Color.yellow : Self.secondary)
                Text(text).lineLimit(1).truncationMode(.tail).frame(maxWidth: 440)

            case let .done(text):
                DoneMark()
                Text(text)
            }
        }
    }

    private var clock: some View {
        Text(Self.clock(model.elapsed))
            .monospacedDigit()
            .contentTransition(.numericText())
            .animation(.snappy, value: Int(model.elapsed))
            .foregroundStyle(Self.secondary)
    }

    @ViewBuilder
    private var listeningText: some View {
        if model.liveText.isEmpty { Text("Listening") } else { liveWords }
    }

    /// The end of what has been heard so far, cut at the front so the newest words show.
    private var liveWords: some View {
        Text(model.liveText)
            .lineLimit(1)
            .truncationMode(.head)
            .frame(maxWidth: 280, alignment: .trailing)
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Liquid Glass on macOS 26; before that, the dark frosted material of the system's own HUDs.
private struct PillSurface: ViewModifier {
    let height: CGFloat

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            // Dark glass, like the HUD before it: the same pill on every macOS, and the waveform,
            // the check and the warning keep their contrast over any wallpaper.
            content
                .glassEffect(.regular.tint(Color.black.opacity(0.5)), in: Capsule())
                .environment(\.colorScheme, .dark)
        } else {
            frosted(content)
        }
        #else
        frosted(content)
        #endif
    }

    private func frosted(_ content: Content) -> some View {
        content
            .background(HUDMaterial(height: height))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
            .environment(\.colorScheme, .dark)
    }
}

/// The blurred, dark material behind the system's volume and brightness HUDs, cut to a capsule.
private struct HUDMaterial: NSViewRepresentable {
    let height: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.maskImage = Self.capsuleMask(height: height)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        // The text size changed: round ends for the new height.
        if view.maskImage?.size.height != height { view.maskImage = Self.capsuleMask(height: height) }
    }

    /// Stretches to any width; the round ends keep their shape.
    static func capsuleMask(height: CGFloat) -> NSImage {
        let radius = height / 2
        let image = NSImage(size: NSSize(width: height + 1, height: height), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// The red recording light, breathing gently between full and 60% (still with Reduce Motion).
private struct RecordingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        Image(systemName: "circle.fill")
            .font(.system(size: 8))
            .foregroundStyle(Theme.recording)
            // Never below 60%, so it always reads as a red light.
            .opacity(dim ? 0.6 : 1)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: dim)
            .onAppear { if !reduceMotion { dim = true } }
            .accessibilityHidden(true)
    }
}

/// A green check that bounces once as it appears.
private struct DoneMark: View {
    @State private var landed = false

    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(.green)
            .font(.system(size: 14, weight: .semibold))
            .symbolEffect(.bounce, value: landed)
            .onAppear { landed = true }
            .accessibilityHidden(true)
    }
}

/// The last 1.2 seconds of your voice, newest on the right; older bars fade out to the left.
/// Drawn in one pass at each reading (20 a second while recording), not as 24 animated views.
private struct Waveform: View {
    var levels: [Float]

    static let bar: CGFloat = 2
    static let gap: CGFloat = 1.5

    var body: some View {
        Canvas { context, size in
            for (index, level) in levels.enumerated() {
                let height = Self.height(level)
                let rect = CGRect(x: CGFloat(index) * (Self.bar + Self.gap), y: (size.height - height) / 2,
                                  width: Self.bar, height: height)
                context.opacity = Self.fade(index: index, count: levels.count)
                context.fill(Path(roundedRect: rect, cornerRadius: Self.bar / 2), with: .color(PillView.ink))
            }
        }
        .frame(width: CGFloat(levels.count) * (Self.bar + Self.gap) - Self.gap, height: 16)
        .foregroundStyle(.primary)
        .accessibilityHidden(true)
    }

    /// A quiet room still shows a small line; speech fills the height. The square root makes soft
    /// speech visible without loud speech hitting the top all the time.
    static func height(_ level: Float) -> CGFloat {
        let clamped: Float = min(1, max(0, level))
        return 3 + 13 * CGFloat(clamped.squareRoot())
    }

    /// The oldest bar at 30%, the newest at full strength.
    static func fade(index: Int, count: Int) -> Double {
        let position: Double = Double(index) / Double(max(1, count - 1))
        return 0.3 + 0.7 * position
    }
}

/// Murmur's own 13 bars, a ripple running through them while it works. Still with Reduce Motion.
private struct ThinkingBars: View {
    var body: some View {
        BrandBars(height: 16, fill: .color(PillView.ink), animating: true)
            .foregroundStyle(.primary)
    }
}

/// "Clean Up" or "Compose" next to "Listening"; nothing for plain dictation.
private struct ModeTag: View {
    var mode: DictationMode

    static func color(_ mode: DictationMode) -> Color {
        switch mode {
        case .compose: return Theme.violet
        case .edit: return Theme.attention
        case .dictate, .clean: return Theme.accent
        }
    }

    var body: some View {
        switch mode {
        case .dictate:
            EmptyView()
        case .clean, .compose, .edit:
            Text(mode.title)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(Self.color(mode).gradient))
                .transition(.scale.combined(with: .opacity))
        }
    }
}
#endif
