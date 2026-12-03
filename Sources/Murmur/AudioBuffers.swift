#if os(macOS)
import AVFoundation
import MurmurCore

/// Converts whatever the device delivers (48 kHz stereo, 44.1 kHz, ...) to 16 kHz mono Float.
/// Keeps its converter between calls so the resampling stays continuous.
final class Resampler: @unchecked Sendable {
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Audio.sampleRate),
                                       channels: 1, interleaved: false)!
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?

    func convert(_ pcm: AVAudioPCMBuffer) -> [Float] {
        if inputFormat != pcm.format {
            converter = AVAudioConverter(from: pcm.format, to: target)
            converter?.downmix = true
            inputFormat = pcm.format
        }
        guard let converter, pcm.frameLength > 0 else { return [] }
        let ratio = target.sampleRate / pcm.format.sampleRate
        let capacity = AVAudioFrameCount(Double(pcm.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return [] }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return pcm
        }
        guard status != .error, let channel = out.floatChannelData?[0], out.frameLength > 0 else { return [] }
        return Array(UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))
    }
}

/// Thread-safe sample accumulator shared with the audio thread.
final class SampleBuffer: @unchecked Sendable {
    /// The longest gap `padGap` fills with silence. A longer one (a Mac asleep mid-meeting) is not
    /// worth minutes of zeros in memory.
    static let longestPad: Double = 60

    private let lock = NSLock()
    private var samples: [Float] = []
    private var _level: Float = 0
    /// When audio or padding was last added.
    private var lastAppend = DispatchTime.now()
    /// When real audio last arrived; padding does not count.
    private var lastAudio = DispatchTime.now()

    var level: Float { lock.withLock { _level } }

    /// Seconds since audio or padding was last added (or since `reset`).
    var secondsSinceAppend: Double {
        lock.withLock { Self.seconds(since: lastAppend) }
    }

    /// Seconds since real audio last arrived (or since `reset`). Silence from `padGap` does not count.
    var secondsSinceAudio: Double {
        lock.withLock { Self.seconds(since: lastAudio) }
    }

    func reset() {
        lock.withLock {
            samples = []
            samples.reserveCapacity(Audio.sampleRate * 60)
            _level = 0
            lastAppend = .now()
            lastAudio = .now()
        }
    }

    /// Fills the time since audio last arrived with silence (at most `longestPad`), so what follows
    /// lands at the right time.
    func padGap() {
        lock.withLock {
            let seconds = min(Self.seconds(since: lastAppend), Self.longestPad)
            if seconds > 0.1 {
                samples.append(contentsOf: repeatElement(0, count: Int(seconds * Double(Audio.sampleRate))))
            }
            lastAppend = .now()
        }
    }

    private static func seconds(since time: DispatchTime) -> Double {
        let now = DispatchTime.now().uptimeNanoseconds
        return now > time.uptimeNanoseconds ? Double(now - time.uptimeNanoseconds) / 1e9 : 0
    }

    func append(_ chunk: UnsafeBufferPointer<Float>) {
        let rms = Audio.rms(chunk)
        // Speech RMS sits around 0.02-0.2; map it onto 0...1 on a log-ish curve.
        let normalized = min(1, max(0, (20 * log10(max(rms, 1e-6)) + 50) / 40))
        lock.withLock {
            samples.append(contentsOf: chunk)
            _level = max(normalized, _level * 0.6)
            lastAppend = .now()
            lastAudio = lastAppend
        }
    }

    func drain() -> [Float] {
        lock.withLock {
            let out = samples
            samples = []
            _level = 0
            return out
        }
    }
}
#endif
