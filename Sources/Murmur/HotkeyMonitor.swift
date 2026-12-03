#if os(macOS)
import AppKit
import CoreGraphics
import MurmurCore

/// Watches the keyboard with a CGEventTap on its own thread.
///
/// Esc and modifier-only hotkeys (fn, right option, ...) are observed and always passed
/// through, so Esc still reaches the app you are typing in. A shortcut hotkey such as
/// ctrl+option+space is swallowed so it does not type a space.
///
/// The tap runs off the main thread and hands events to the main thread asynchronously,
/// so slow work there (starting a Bluetooth mic) never stalls typing or trips macOS's
/// tap timeout.
final class HotkeyMonitor: @unchecked Sendable {
    /// Marks events Murmur posts itself (Cmd-V, typed text) so the tap ignores them.
    static let syntheticEventMarker: Int64 = 0x4D55_524D // "MURM"

    /// Called on the main thread with the input and the uptime at which the key event happened.
    var onInput: (@MainActor (DictationInput, TimeInterval) -> Void)?
    /// Called on the main thread with the other modifiers (⌃, ⌥, …) held while a modifier-only
    /// hotkey is down: at the press, and whenever they change. They pick the dictation mode.
    var onModifiers: (@MainActor (ShortcutModifiers) -> Void)?

    private var current: TapContext?

    var isRunning: Bool { current != nil }

    /// With a modifier hotkey (fn), whether to watch every key press: needed for Esc and for keys
    /// pressed with the hotkey only while Murmur records or works. Off, typing in other apps does
    /// not wake Murmur at all. Key presses are always watched while the hotkey is held.
    var watchKeys = false {
        didSet {
            guard watchKeys != oldValue else { return }
            current?.setWatchKeys(watchKeys)
        }
    }

    /// Installs the event tap. Returns false if macOS refused (permission not granted yet).
    func start(spec: HotkeySpec) -> Bool {
        stop()
        let context = TapContext(spec: spec, emit: { [weak self] input, time in
            let monitor = self
            DispatchQueue.main.async {
                MainActor.assumeIsolated { monitor?.onInput?(input, time) }
            }
        }, emitModifiers: { [weak self] modifiers in
            let monitor = self
            DispatchQueue.main.async {
                MainActor.assumeIsolated { monitor?.onModifiers?(modifiers) }
            }
        })
        guard context.run() else { return false }
        context.setWatchKeys(watchKeys)
        current = context
        return true
    }

    func stop() {
        current?.stop()
        current = nil
    }
}

/// One installed tap and the state it owns. Everything except `stop()` and `setWatchKeys(_:)`, which
/// the main thread calls, runs on the tap's thread.
private final class TapContext: @unchecked Sendable {
    /// Esc's virtual key code (Carbon's kVK_Escape).
    private static let escapeKeyCode: Int64 = 0x35

    let spec: HotkeySpec
    private let emit: (DictationInput, TimeInterval) -> Void
    private let emitModifiers: (ShortcutModifiers) -> Void
    private var tap: CFMachPort?
    /// Modifier hotkeys only: key presses, in a tap of their own that is off unless they matter.
    private var keysTap: CFMachPort?
    private var runLoop: CFRunLoop?
    private var hotkeyIsDown = false
    /// Tap thread only: when the taps were last turned back on after a "tap disabled" event, how long
    /// to wait before doing it again, and the one pending retry, so that turning them back on can
    /// never become a loop.
    private var lastRestore: TimeInterval = 0
    private var restoreDelay = TapContext.shortestRestoreDelay
    private var restoreTimer: CFRunLoopTimer?
    /// The wait doubles each time macOS turns a tap off again soon after it was turned back on (as it
    /// can while Secure Keyboard Entry is on): 1 s, 2 s, 4 s … up to a minute.
    private static let shortestRestoreDelay: TimeInterval = 1
    private static let longestRestoreDelay: TimeInterval = 60
    /// A tap that stayed on this long since it was last turned back on starts over at the shortest wait.
    private static let steadySeconds: TimeInterval = 10
    private let lock = NSLock()
    private var stopped = false
    /// Under `lock`: what the keys tap needs to be on for.
    private var watchKeys = false
    private var hotkeyHeld = false

    init(spec: HotkeySpec, emit: @escaping (DictationInput, TimeInterval) -> Void,
         emitModifiers: @escaping (ShortcutModifiers) -> Void) {
        self.spec = spec
        self.emit = emit
        self.emitModifiers = emitModifiers
    }

    /// Starts the tap thread and waits until the tap exists (or failed to).
    func run() -> Bool {
        let ready = DispatchSemaphore(value: 0)
        let created = Flag()
        let thread = Thread { [self] in
            // A modifier hotkey only needs modifier changes all the time; key presses get their own
            // tap, switched on when they matter. If that tap cannot be made, one tap does both.
            let keys = spec.isModifierOnly ? makeTap(mask: Self.mask(.keyDown)) : nil
            let mask: UInt64
            switch spec {
            case .modifier: mask = Self.mask(.flagsChanged) | (keys == nil ? Self.mask(.keyDown) : 0)
            case .shortcut: mask = Self.mask(.keyDown) | Self.mask(.keyUp)
            }
            guard let tap = makeTap(mask: mask) else {
                if let keys { CFMachPortInvalidate(keys) }
                ready.signal()
                return
            }
            let loop = CFRunLoopGetCurrent()
            var sources: [CFRunLoopSource] = []
            for port in [tap, keys].compactMap({ $0 }) {
                guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else { continue }
                CFRunLoopAddSource(loop, source, .commonModes)
                sources.append(source)
            }
            CGEvent.tapEnable(tap: tap, enable: true)
            if let keys { CGEvent.tapEnable(tap: keys, enable: false) }
            lock.withLock {
                self.tap = tap
                self.keysTap = keys
                self.runLoop = loop
            }
            updateKeysTap()
            created.value = true
            ready.signal()
            // Sleeps until stop() stops this run loop. The timeout only matters if stop() came
            // between storing the loop above and running it, so it can be long: the thread must
            // not wake every second for nothing.
            while !lock.withLock({ stopped }) {
                CFRunLoopRunInMode(.defaultMode, 60, false)
            }
            if let restoreTimer { CFRunLoopTimerInvalidate(restoreTimer) }
            for port in [tap, keys].compactMap({ $0 }) {
                CGEvent.tapEnable(tap: port, enable: false)
                CFMachPortInvalidate(port)
            }
            for source in sources { CFRunLoopRemoveSource(loop, source, .commonModes) }
        }
        thread.name = "Murmur hotkey tap"
        thread.qualityOfService = QualityOfService.userInteractive
        thread.start()
        ready.wait()
        return created.value
    }

    func stop() {
        let (taps, loop) = lock.withLock { () -> ([CFMachPort], CFRunLoop?) in
            stopped = true
            return ([tap, keysTap].compactMap { $0 }, runLoop)
        }
        // Disable right away so the old taps cannot deliver events while the thread winds down.
        for tap in taps { CGEvent.tapEnable(tap: tap, enable: false) }
        if let loop { CFRunLoopStop(loop) }
    }

    /// From the main thread: Murmur is recording or working (or not any more).
    func setWatchKeys(_ on: Bool) {
        lock.withLock { watchKeys = on }
        updateKeysTap()
    }

    /// The keys tap is on while the hotkey is held or Murmur wants Esc; off otherwise. Only a real
    /// change is sent: switching a tap off makes macOS send it a "tap disabled" event, so switching
    /// it off again in answer would go round forever (it did, at about 40% of a CPU core).
    private func updateKeysTap() {
        let (keys, on) = lock.withLock { (keysTap, !stopped && (watchKeys || hotkeyHeld)) }
        guard let keys, CGEvent.tapIsEnabled(tap: keys) != on else { return }
        CGEvent.tapEnable(tap: keys, enable: on)
    }

    private static func mask(_ type: CGEventType) -> UInt64 { 1 << UInt64(type.rawValue) }

    private func makeTap(mask: UInt64) -> CFMachPort? {
        // Listening needs Input Monitoring; swallowing a shortcut needs an active tap (Accessibility).
        let options: CGEventTapOptions = spec.isModifierOnly ? .listenOnly : .defaultTap
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let context = Unmanaged<TapContext>.fromOpaque(userInfo).takeUnretainedValue()
            return context.handle(type: type, event: event)
        }
        return CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: options,
            eventsOfInterest: CGEventMask(mask),
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let passThrough = Unmanaged.passUnretained(event)
        if lock.withLock({ stopped }) { return passThrough }

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // A tap was turned off: by macOS (so key-ups may have been missed), or by Murmur itself
            // switching the keys tap off, which sends this too. Turn back on what should be on, and
            // ask the hardware whether the hotkey is really still down.
            restoreTaps(afterDisable: true)
            if hotkeyIsDown && !hotkeyPhysicallyDown() { setHotkey(down: false) }
            return passThrough
        }
        if event.getIntegerValueField(.eventSourceUserData) == HotkeyMonitor.syntheticEventMarker {
            return passThrough
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags.rawValue
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        switch spec {
        case let .modifier(key):
            if type == .flagsChanged {
                if keyCode == key.keyCode {
                    let down = key.isDown(flags: flags)
                    // A press while the hotkey still counts as held means its release was missed
                    // (the controller may already have ended that hold): start over, so this
                    // press counts as a new one rather than being lost.
                    if down && hotkeyIsDown { setHotkey(down: false) }
                    setHotkey(down: down)
                } else if hotkeyIsDown && !key.isDown(flags: flags) {
                    setHotkey(down: false)
                }
                // Sent after hotkeyDown, so the recording it belongs to has already started.
                if hotkeyIsDown { emitModifiers(key.extraModifiers(flags: flags)) }
                return passThrough
            }
            if type == .keyDown {
                // A lost key-up shows up as the flag missing on the next key press.
                if hotkeyIsDown && !key.isDown(flags: flags) { setHotkey(down: false) }
                if keyCode == Self.escapeKeyCode {
                    send(.escape)
                } else if hotkeyIsDown && !isRepeat {
                    send(.otherKeyDown)
                }
            }
            return passThrough

        case let .shortcut(code, modifiers, _):
            guard type == .keyDown || type == .keyUp else { return passThrough }
            if keyCode == Self.escapeKeyCode {
                if type == .keyDown { send(.escape) }
                return passThrough
            }
            guard keyCode == code else { return passThrough }
            if type == .keyUp {
                // Modifiers may already be released, so match on the key alone.
                guard hotkeyIsDown else { return passThrough }
                setHotkey(down: false)
                return nil
            }
            if isRepeat {
                return hotkeyIsDown ? nil : passThrough
            }
            if ShortcutModifiers(eventFlags: flags) == modifiers {
                setHotkey(down: true)
                return nil
            }
            // The bare key (e.g. Space without ctrl+option): it is typing, never the hotkey.
            // If we still think the hotkey is held, a key-up was lost; resync.
            if hotkeyIsDown { setHotkey(down: false) }
            return passThrough
        }
    }

    /// Turns back on whichever tap should be on but is not. If the taps were turned back on only a
    /// moment ago, the next try waits for a timer instead of answering at once, and each such wait
    /// is twice the last (up to a minute), so this can never spin even when macOS keeps turning
    /// them off. Tap thread only.
    private func restoreTaps(afterDisable: Bool) {
        // Murmur switching the keys tap off itself also sends "tap disabled"; that needs nothing
        // turned back on, only the keys tap matched to what it is wanted for (a no-op unless it differs).
        guard tapsNeedRestoring() else {
            updateKeysTap()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        // The taps stayed on for a good while since they were last turned back on: start over.
        if afterDisable, now - lastRestore >= Self.steadySeconds { restoreDelay = Self.shortestRestoreDelay }
        guard now - lastRestore >= restoreDelay else {
            scheduleRestore(after: restoreDelay - (now - lastRestore))
            return
        }
        lastRestore = now
        restoreDelay = min(restoreDelay * 2, Self.longestRestoreDelay)
        if let tap = lock.withLock({ self.tap }), !CGEvent.tapIsEnabled(tap: tap) {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        updateKeysTap()
    }

    /// The main tap is off, or the keys tap is off while it is wanted.
    private func tapsNeedRestoring() -> Bool {
        let (tap, keys, keysWanted) = lock.withLock { (self.tap, keysTap, !stopped && (watchKeys || hotkeyHeld)) }
        if let tap, !CGEvent.tapIsEnabled(tap: tap) { return true }
        if let keys, keysWanted, !CGEvent.tapIsEnabled(tap: keys) { return true }
        return false
    }

    private func scheduleRestore(after seconds: TimeInterval) {
        guard restoreTimer == nil, let loop = lock.withLock({ runLoop }) else { return }
        let timer = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + seconds, 0, 0, 0) { [weak self] _ in
            guard let self else { return }
            self.restoreTimer = nil
            guard !self.lock.withLock({ self.stopped }) else { return }
            self.restoreTaps(afterDisable: false)
        }
        restoreTimer = timer
        CFRunLoopAddTimer(loop, timer, .commonModes)
    }

    private func hotkeyPhysicallyDown() -> Bool {
        switch spec {
        case let .modifier(key):
            return key.isDown(flags: CGEventSource.flagsState(.combinedSessionState).rawValue)
        case let .shortcut(code, _, _):
            return CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(code))
        }
    }

    private func setHotkey(down: Bool) {
        guard down != hotkeyIsDown else { return }
        hotkeyIsDown = down
        // Keys pressed with the hotkey (fn+F5, fn+←) must be seen from the very next event, before
        // the main thread has heard of the press, so the tap switches itself on here.
        lock.withLock { hotkeyHeld = down }
        updateKeysTap()
        send(down ? .hotkeyDown : .hotkeyUp)
    }

    private func send(_ input: DictationInput) {
        emit(input, ProcessInfo.processInfo.systemUptime)
    }
}

private final class Flag: @unchecked Sendable {
    var value = false
}
#endif
