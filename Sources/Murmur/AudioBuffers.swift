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
    private let lock = NSLock()
    private var samples: [Float] = []
    private var _level: Float = 0
    private var lastAppend = DispatchTime.now()

    var level: Float { lock.withLock { _level } }

    /// Seconds since audio last arrived (or since `reset`).
    var secondsSinceAppend: Double {
        lock.withLock { Double(DispatchTime.now().uptimeNanoseconds - lastAppend.uptimeNanoseconds) / 1e9 }
    }

    func reset() {
        lock.withLock {
            samples = []
            samples.reserveCapacity(Audio.sampleRate * 60)
            _level = 0
            lastAppend = .now()
        }
    }

    /// Fills the time since audio last arrived with silence, so what follows lands at the right time.
    func padGap() {
        lock.withLock {
            let seconds = Double(DispatchTime.now().uptimeNanoseconds - lastAppend.uptimeNanoseconds) / 1e9
            if seconds > 0.1, seconds < 3600 {
                samples.append(contentsOf: repeatElement(0, count: Int(seconds * Double(Audio.sampleRate))))
            }
            lastAppend = .now()
        }
    }

    func append(_ chunk: UnsafeBufferPointer<Float>) {
        let rms = Audio.rms(chunk)
        // Speech RMS sits around 0.02-0.2; map it onto 0...1 on a log-ish curve.
        let normalized = min(1, max(0, (20 * log10(max(rms, 1e-6)) + 50) / 40))
        lock.withLock {
            samples.append(contentsOf: chunk)
            _level = max(normalized, _level * 0.6)
            lastAppend = .now()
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
