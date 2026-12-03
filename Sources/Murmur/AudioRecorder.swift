#if os(macOS)
import AudioToolbox
import AVFoundation
import MurmurCore

enum RecorderError: Error, CustomStringConvertible {
    case microphoneDenied
    case noInputDevice

    var description: String {
        switch self {
        case .microphoneDenied: return "Microphone access is off. Allow Murmur in System Settings → Privacy & Security → Microphone."
        case .noInputDevice: return "No microphone found."
        }
    }
}

/// Captures the microphone picked in the menu (or the system default) as 16 kHz mono Float samples.
/// A fresh AVAudioEngine per recording picks up whatever mic is current (AirPods, USB, built-in).
///
/// Starting an engine can take hundreds of milliseconds on Bluetooth or USB mics, so start and
/// stop run on a private serial queue (in the order they were called) and report back on main.
///
/// When the microphone is reconfigured mid-recording (headphones connected or removed, a USB mic
/// unplugged, a new sample rate), AVAudioEngine stops by itself. The recorder then starts a fresh
/// engine on the microphone that is current now and fills the gap with silence. Restarts are spaced
/// out (2 s, then longer each time one follows soon after another), so a restart that itself
/// reconfigures the device can never become a loop.
final class AudioRecorder: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Murmur.AudioRecorder", qos: .userInitiated)
    private var engine: AVAudioEngine? // only touched on `queue`
    private let buffer = SampleBuffer()

    /// Recent loudness, roughly 0...1, for the pill's level meter.
    var level: Float { buffer.level }

    private let nameLock = NSLock()
    private var _deviceName: String?
    /// The microphone the last recording used, for messages like "No sound from …".
    var deviceName: String? { nameLock.withLock { _deviceName } }

    /// Everything recorded since the last call, without stopping. Meeting notes read the mic this
    /// way, and so does a long dictation, which is transcribed in pieces while you talk.
    func takeRecorded() -> [Float] { buffer.drain() }

    /// For a whole meeting. When a call app switches the mic to voice processing (FaceTime does),
    /// macOS reconfigures it and this engine stops delivering audio without any error. With this on,
    /// the recorder also starts again when no audio has come for a few seconds, and after any
    /// reconfiguration even if the engine kept running, so it follows the current microphone.
    /// Set before `start`.
    var keepsRunning = false

    /// Called on a background queue when the microphone has been restarted several times in a row
    /// without staying up, so the owner can say so. Once per run of trouble. Set before `start`.
    var onTrouble: (@Sendable () -> Void)?

    private var wantsRunning = false // only touched on `queue`
    private var configObserver: NSObjectProtocol? // only touched on `queue`
    private var watchdog: DispatchSourceTimer? // only touched on `queue`

    // Restarts. All only touched on `queue`.
    /// Bumped by every start and stop, so a restart scheduled during an earlier recording does nothing.
    private var generation = 0
    private var lastRestart: DispatchTime?
    /// How long after `lastRestart` the next restart may come.
    private var restartInterval = AudioRecorder.shortestRestartInterval
    private var restartPending = false
    private var restartsInARow = 0
    private var troubleReported = false

    private static let shortestRestartInterval: Double = 2
    private static let longestRestartInterval: Double = 60
    /// A restart this long after the one before means the microphone ran fine in between, so the
    /// waits start over. Longer than the longest wait, so a microphone that keeps failing never
    /// counts as fine.
    private static let steadySeconds: Double = 120
    /// Restarts in a row, each soon after the one before, before `onTrouble` is called.
    private static let restartsBeforeTrouble = 5

    func start(completion: @escaping @MainActor (Error?) -> Void) {
        queue.async { [self] in
            // Reset on the queue, after any earlier stop() has drained its samples.
            buffer.reset()
            generation += 1
            resetRestarts()
            let error: Error?
            do {
                try startOnQueue()
                wantsRunning = true
                if keepsRunning { startWatchdog() }
                error = nil
            } catch let failure {
                error = failure
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(error) } }
        }
    }

    /// Stops the microphone and hands back everything recorded since `start`.
    func stop(completion: @escaping @MainActor ([Float]) -> Void) {
        queue.async { [self] in
            wantsRunning = false
            generation += 1
            resetRestarts()
            watchdog?.cancel()
            watchdog = nil
            stopEngine()
            let samples = buffer.drain()
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(samples) } }
        }
    }

    deinit {
        // A backstop for a recorder dropped without stop(): let go of the microphone.
        watchdog?.cancel()
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
    }

    private func resetRestarts() {
        lastRestart = nil
        restartInterval = Self.shortestRestartInterval
        restartPending = false
        restartsInARow = 0
        troubleReported = false
    }

    private func stopEngine() {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
        }
    }

    /// The engine's microphone was reconfigured. A dictation restarts only if the engine stopped
    /// (it usually does); a meeting also moves to whichever microphone is current now.
    private func configurationChanged(engine changed: ObjectIdentifier) {
        // A notification from an engine that has since been replaced says nothing about this one.
        guard let engine, ObjectIdentifier(engine) == changed else { return }
        if keepsRunning || !engine.isRunning { requestRestart() }
    }

    /// Restarts the microphone now, or once the wait after the last restart is over.
    private func requestRestart() {
        guard wantsRunning, !restartPending else { return }
        let now = DispatchTime.now()
        let wait = lastRestart.map { restartInterval - Self.seconds(from: $0, to: now) } ?? 0
        guard wait > 0 else {
            restartOnQueue()
            return
        }
        restartPending = true
        let generation = self.generation
        queue.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.generation == generation else { return }
            self.restartPending = false
            self.requestRestart()
        }
    }

    /// Starts a fresh engine after the mic went quiet or was reconfigured, padding the gap.
    private func restartOnQueue() {
        guard wantsRunning else { return }
        let now = DispatchTime.now()
        if let lastRestart, Self.seconds(from: lastRestart, to: now) < Self.steadySeconds {
            // Soon after the last restart: wait twice as long before the next one.
            restartInterval = min(restartInterval * 2, Self.longestRestartInterval)
            restartsInARow += 1
        } else {
            restartInterval = Self.shortestRestartInterval
            restartsInARow = 1
            troubleReported = false
        }
        lastRestart = now
        stopEngine()
        buffer.padGap()
        do {
            try startOnQueue()
        } catch {
            // The call app may still hold the mic, or the device is gone for now: try again after
            // the wait. (In a meeting the watchdog would too; a dictation has no watchdog.)
            requestRestart()
        }
        if restartsInARow >= Self.restartsBeforeTrouble, !troubleReported {
            troubleReported = true
            onTrouble?()
        }
    }

    private func startWatchdog() {
        guard watchdog == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in
            guard let self, self.wantsRunning else { return }
            if self.restartPending {
                // Waiting before the next try: count the time without audio as silence as it passes.
                self.buffer.padGap()
            } else if self.engine == nil || self.buffer.secondsSinceAppend > 3 {
                self.requestRestart()
            }
        }
        timer.resume()
        watchdog = timer
    }

    private func startOnQueue() throws {
        guard engine == nil else { return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw RecorderError.microphoneDenied
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        // Point the engine at the chosen mic before reading its format. With nothing picked it
        // follows the system default.
        var device = AudioDevices.current()
        if AudioDevices.preferredUID != nil, let picked = device, let unit = input.audioUnit {
            var id = picked.id
            let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                              &id, UInt32(MemoryLayout<AudioDeviceID>.size))
            if status != noErr {
                // The engine stays on the system default, so messages name that one.
                NSLog("Murmur: could not switch to the microphone %@ (error %d)", picked.name, status)
                device = AudioDevices.systemDefault()
            }
        }
        let used = device
        nameLock.withLock { _deviceName = used?.name }
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw RecorderError.noInputDevice
        }
        let resampler = Resampler()
        let sink = buffer
        input.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { pcm, _ in
            // Audio thread. Convert this chunk and append it.
            let samples = resampler.convert(pcm)
            samples.withUnsafeBufferPointer { sink.append($0) }
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        self.engine = engine
        let changed = ObjectIdentifier(engine)
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.queue.async { self.configurationChanged(engine: changed) }
        }
    }

    private static func seconds(from start: DispatchTime, to end: DispatchTime) -> Double {
        end.uptimeNanoseconds > start.uptimeNanoseconds ? Double(end.uptimeNanoseconds - start.uptimeNanoseconds) / 1e9 : 0
    }
}
#endif
