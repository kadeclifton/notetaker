#if os(macOS)
import AVFoundation
import CoreAudio
import MurmurCore

/// Where a meeting's "Others" audio comes from: a Core Audio tap on macOS 14.2 and later, and
/// ScreenCaptureKit before that.
protocol CallAudioSource: AnyObject, Sendable {
    func start() async throws
    func stop() async
    /// Everything captured since the last call.
    func takeRecorded() -> [Float]
    /// Seconds since any audio arrived, silence included; nil for a source that skips silence,
    /// where a pause says nothing.
    var secondsSinceAudio: Double? { get }
    /// Audio stopped arriving: set capture up again on the current sound output, if the source can.
    /// Cheap to call often; the source decides when to try.
    func recover()
    /// Called on a background queue if capture stops by itself.
    var onStop: (@Sendable (Error) -> Void)? { get set }
}

extension SystemAudioCapture: CallAudioSource {}

enum SystemAudioTapError: Error, CustomStringConvertible {
    case failed(String, OSStatus)

    var description: String {
        switch self {
        case let .failed(step, status):
            return "Call audio could not start (\(step), error \(status)). Allow Murmur in System Settings → Privacy & "
                + "Security → Screen & System Audio Recording, then restart it."
        }
    }
}

/// Records everything this Mac plays, except Murmur's own sounds, through a Core Audio process tap,
/// as 16 kHz mono. Unlike ScreenCaptureKit, a tap hears calls whose audio comes from a system
/// service rather than an app window: FaceTime (avconferenced) and iPhone calls taken on the Mac.
/// macOS asks once for System Audio Recording; if it is refused, the tap delivers silence, which the
/// meeting notes then point out.
///
/// The tap's private aggregate device is clocked by the sound output in use when it starts. If that
/// output goes away mid-call (headphones removed), audio stops arriving; `recover()` then builds the
/// tap again on the current output, at most every 5 s and less often while it keeps failing, and the
/// gap is filled with silence so the times stay right.
@available(macOS 14.2, *)
final class SystemAudioTap: CallAudioSource, @unchecked Sendable {
    /// Start and stop run here; the audio callback runs on `ioQueue`, so stopping never waits on itself.
    private let queue = DispatchQueue(label: "Murmur.SystemAudioTap")
    private let ioQueue = DispatchQueue(label: "Murmur.SystemAudioTap.io", qos: .userInitiated)
    private let resampler = Resampler()
    private let buffer = SampleBuffer()
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?

    // Rebuilding after audio stopped. All only touched on `queue`.
    /// Between a successful start and stop.
    private var running = false
    /// Bumped by stop, so a rebuild scheduled before it does nothing.
    private var generation = 0
    private var lastRebuild: DispatchTime?
    /// How long after `lastRebuild` the next rebuild may come.
    private var rebuildInterval = SystemAudioTap.shortestRebuildInterval
    private var rebuildPending = false

    private static let shortestRebuildInterval: Double = 5
    private static let longestRebuildInterval: Double = 30
    /// A rebuild this long after the one before means capture ran fine in between, so the waits
    /// start over. Longer than the longest wait, so a tap that keeps failing never counts as fine.
    private static let steadySeconds: Double = 60
    /// Audio missing this long counts as stopped: a running tap delivers silence too.
    private static let stalledSeconds: Double = 5

    var onStop: (@Sendable (Error) -> Void)?

    func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.startOnQueue(fresh: true)
                    self.running = true
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stop() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                self.running = false
                self.generation += 1
                self.rebuildPending = false
                self.tearDown()
                continuation.resume()
            }
        }
    }

    deinit {
        // A backstop: a tap dropped without stop() would keep its aggregate device running, filling
        // a buffer nobody reads, until Murmur quits.
        tearDown()
    }

    func takeRecorded() -> [Float] { buffer.drain() }

    /// A running tap delivers buffers all the time, silent ones included, so a long gap means it
    /// stopped: for example when the sound output it was clocked by went away mid-call. Silence
    /// added to fill such a gap does not count as audio.
    var secondsSinceAudio: Double? { buffer.secondsSinceAudio }

    func recover() {
        queue.async {
            guard self.running, self.buffer.secondsSinceAudio > SystemAudioTap.stalledSeconds else { return }
            if self.rebuildPending {
                // Waiting before the next try: count the time without audio as silence as it passes.
                self.buffer.padGap()
            } else {
                self.requestRebuild()
            }
        }
    }

    /// Rebuilds now, or once the wait after the last rebuild is over.
    private func requestRebuild() {
        guard running, !rebuildPending else { return }
        let now = DispatchTime.now()
        let wait = lastRebuild.map { rebuildInterval - Self.seconds(from: $0, to: now) } ?? 0
        guard wait > 0 else {
            rebuildOnQueue()
            return
        }
        rebuildPending = true
        let generation = self.generation
        queue.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.generation == generation else { return }
            self.rebuildPending = false
            // Audio may have come back by itself meanwhile.
            if self.buffer.secondsSinceAudio > SystemAudioTap.stalledSeconds { self.requestRebuild() }
        }
    }

    /// Builds the tap and its aggregate device again on the sound output in use now, keeping what was
    /// recorded and filling the gap with silence.
    private func rebuildOnQueue() {
        guard running else { return }
        let now = DispatchTime.now()
        if let lastRebuild, Self.seconds(from: lastRebuild, to: now) < Self.steadySeconds {
            rebuildInterval = min(rebuildInterval * 2, Self.longestRebuildInterval)
        } else {
            rebuildInterval = Self.shortestRebuildInterval
        }
        lastRebuild = now
        tearDown()
        buffer.padGap()
        do {
            try startOnQueue(fresh: false)
        } catch {
            // The next call to recover() tries again, after the wait.
            NSLog("Murmur: could not set up call audio again: %@", "\(error)")
        }
    }

    /// `fresh` starts the recording over; a rebuild keeps what was recorded.
    private func startOnQueue(fresh: Bool) throws {
        guard procID == nil else { return }
        do {
            let description = CATapDescription(stereoGlobalTapButExcludeProcesses: Self.ownProcessObject().map { [$0] } ?? [])
            description.uuid = UUID()
            description.name = "Murmur call audio"
            description.isPrivate = true
            try check(AudioHardwareCreateProcessTap(description, &tapID), "tap")

            var formatAddress = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat,
                                                           mScope: kAudioObjectPropertyScopeGlobal,
                                                           mElement: kAudioObjectPropertyElementMain)
            var streamDescription = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            try check(AudioObjectGetPropertyData(tapID, &formatAddress, 0, nil, &size, &streamDescription), "tap format")
            guard let format = AVAudioFormat(streamDescription: &streamDescription) else {
                throw SystemAudioTapError.failed("tap format", -1)
            }

            // A private aggregate device clocked by the current output, with the tap as its input.
            // Its UID marks it as Murmur's, so the microphone list leaves it out.
            var device: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Murmur Call Audio",
                kAudioAggregateDeviceUIDKey: AudioDevices.callAudioUIDPrefix + UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                ]],
            ]
            if let output = Self.defaultOutputUID() {
                device[kAudioAggregateDeviceMainSubDeviceKey] = output
                device[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: output]]
            }
            try check(AudioHardwareCreateAggregateDevice(device as CFDictionary, &aggregateID), "aggregate device")

            let resampler = self.resampler
            let sink = buffer
            try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, ioQueue) { _, input, _, _, _ in
                guard let pcm = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input, deallocator: nil) else { return }
                let samples = resampler.convert(pcm)
                samples.withUnsafeBufferPointer { sink.append($0) }
            }, "audio callback")
            // Counts the time without audio (`secondsSinceAudio`) from now.
            if fresh { buffer.reset() }
            try check(AudioDeviceStart(aggregateID, procID), "start")
        } catch {
            tearDown()
            throw error
        }
    }

    private func tearDown() {
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    private func check(_ status: OSStatus, _ step: String) throws {
        if status != noErr { throw SystemAudioTapError.failed(step, status) }
    }

    private static func seconds(from start: DispatchTime, to end: DispatchTime) -> Double {
        end.uptimeNanoseconds > start.uptimeNanoseconds ? Double(end.uptimeNanoseconds - start.uptimeNanoseconds) / 1e9 : 0
    }

    /// Murmur's own Core Audio process object, so its sounds stay out of the recording.
    private static func ownProcessObject() -> AudioObjectID? {
        var pid = ProcessInfo.processInfo.processIdentifier
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                                UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }

    private static func defaultOutputUID() -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr
        else { return nil }
        var uidAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID,
                                                    mScope: kAudioObjectPropertyScopeGlobal,
                                                    mElement: kAudioObjectPropertyElementMain)
        var uid: Unmanaged<CFString>?
        var uidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &uidAddress, 0, nil, &uidSize, &uid) == noErr, let uid else { return nil }
        return uid.takeRetainedValue() as String
    }
}
#endif
