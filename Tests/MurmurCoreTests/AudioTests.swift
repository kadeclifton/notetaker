import XCTest
@testable import MurmurCore

final class AudioTests: XCTestCase {
    func testWavHeader() {
        let data = Audio.wav(samples: [0, 1, -1, 0.5])
        XCTAssertEqual(data.count, 44 + 8)
        XCTAssertEqual(String(decoding: data[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: data[8..<16], as: UTF8.self), "WAVEfmt ")
        func u32(_ at: Int) -> UInt32 { data[at..<at + 4].reversed().reduce(0) { $0 << 8 | UInt32($1) } }
        func i16(_ at: Int) -> Int16 { Int16(bitPattern: UInt16(data[at + 1]) << 8 | UInt16(data[at])) }
        XCTAssertEqual(u32(4), 36 + 8)
        XCTAssertEqual(u32(24), 16_000)
        XCTAssertEqual(u32(40), 8)
        XCTAssertEqual([i16(44), i16(46), i16(48), i16(50)], [0, 32767, -32767, 16384])
        XCTAssertEqual(Audio.duration(ofWAV: Audio.wav(samples: [Float](repeating: 0, count: 8_000))), 0.5)
    }

    func testSilence() {
        XCTAssertTrue(Audio.isSilent([Float](repeating: 0.001, count: 16_000)))
        var samples = [Float](repeating: 0, count: 16_000)
        for i in 8_000..<8_800 { samples[i] = i.isMultiple(of: 2) ? 0.05 : -0.05 }
        XCTAssertFalse(Audio.isSilent(samples))
        XCTAssertEqual(Audio.duration(of: samples), 1)
        XCTAssertTrue(Audio.isSilent([]))
    }

    func testQuietMicIsNotSilence() {
        // A webcam mic across a desk: speech around -52 dBFS.
        let quiet = (0..<16_000).map { sin(Float($0) / 5) * 0.0035 }
        XCTAssertFalse(Audio.isSilent(quiet))
        XCTAssertTrue(Audio.isSilent([Float](repeating: 0.0008, count: 16_000)), "hiss stays silent")
    }

    func testBoostRaisesQuietSpeechOnly() {
        let quiet = (0..<16_000).map { sin(Float($0) / 5) * 0.004 }
        let boosted = Audio.boosted(quiet)
        let gain = Audio.rms(boosted) / Audio.rms(quiet)
        XCTAssertEqual(gain, 20, accuracy: 0.01, "capped at 20×")
        XCTAssertLessThanOrEqual(boosted.map(abs).max()!, 1)

        let normal = (0..<16_000).map { sin(Float($0) / 5) * 0.2 }
        XCTAssertEqual(Audio.boosted(normal), normal, "loud enough already")

        // A quiet recording with one loud click is not pushed into clipping.
        var clicky = quiet
        clicky[100] = 0.9
        XCTAssertLessThanOrEqual(Audio.boosted(clicky).map(abs).max()!, 0.99)
        XCTAssertEqual(Audio.boosted([]), [])
    }

    func testLoudest() {
        let quietThenLoud = [Float](repeating: 0.001, count: 16_000) + [Float](repeating: 0.2, count: 800)
        XCTAssertEqual(Audio.loudest(quietThenLoud), 0.2, accuracy: 0.001)
        XCTAssertEqual(Audio.loudest([]), 0)
    }

    func testTrimsLeadingAndTrailingSilenceWithPadding() {
        let rate = Audio.sampleRate
        let silence = [Float](repeating: 0, count: rate * 2)
        let speech = (0..<rate).map { Float(sin(Double($0) * 0.1)) * 0.2 }
        let trimmed = Audio.trimmingSilence(silence + speech + silence)
        XCTAssertEqual(Double(trimmed.count) / Double(rate), 1.6, accuracy: 0.05)
        XCTAssertEqual(Audio.trimmingSilence(silence), silence, "all silence stays as is")
        XCTAssertEqual(Audio.trimmingSilence(speech), speech)
    }

    func testNoiseFloorIsTheBackground() {
        let room = noise(seconds: 1, rms: 0.004)
        let speech = tone(seconds: 2) // louder than the room throughout
        XCTAssertEqual(Audio.noiseFloor(room + speech + room), 0.004, accuracy: 0.0005)
        XCTAssertEqual(Audio.noiseFloor([]), 0)
        XCTAssertEqual(Audio.noiseFloor([0.5, -0.5]), 0.5, accuracy: 0.001, "a few samples: their level")
    }

    func testTrimsARoomFullOfFanNoise() {
        let rate = Audio.sampleRate
        // A fan at about -46 dBFS, which the old fixed -56 dBFS line counted as sound.
        let fan = noise(seconds: 2, rms: 0.005)
        let speech = tone(seconds: 1)
        let trimmed = Audio.trimmingSilence(fan + speech + noise(seconds: 2, rms: 0.005, seed: 7))
        XCTAssertEqual(Double(trimmed.count) / Double(rate), 1.6, accuracy: 0.05)
        XCTAssertEqual(Audio.trimmingSilence(fan + speech, threshold: 0.0015).count, 3 * rate,
                       "a threshold given by the caller is used as it is")
    }

    func testQuietSpeechIsNeverTrimmedAway() {
        // A webcam across the room: speech around -46 dBFS over a quieter room.
        let room = noise(seconds: 1, rms: 0.0004)
        let speech = tone(seconds: 1, level: 0.007)
        let trimmed = Audio.trimmingSilence(room + speech + room)
        XCTAssertEqual(Double(trimmed.count) / Double(Audio.sampleRate), 1.6, accuracy: 0.05)
        // Speech the whole way through stays whole, however quiet its quietest part.
        let varying = tone(seconds: 1, level: 0.02) + tone(seconds: 1, level: 0.3) + tone(seconds: 1, level: 0.02)
        XCTAssertEqual(Audio.trimmingSilence(varying), varying)
    }

    func testLevelsTellNoiseFromSpeech() {
        XCTAssertTrue(AudioLevels(noise(seconds: 2, rms: 0.005)).heardNothing, "a fan alone")
        XCTAssertFalse(AudioLevels(noise(seconds: 1, rms: 0.0004) + tone(seconds: 1, level: 0.004)).heardNothing,
                       "quiet speech stands out from a quiet room")
        XCTAssertFalse(AudioLevels(noise(seconds: 1, rms: 0.005) + tone(seconds: 1)).heardNothing, "speech over a fan")
        XCTAssertFalse(AudioLevels(noise(seconds: 2, rms: 0.05)).heardNothing, "a loud clip is never nothing")
    }

    func testPreparedWAVIsTrimmed() {
        let rate = Audio.sampleRate
        let silence = [Float](repeating: 0, count: rate * 2)
        let speech = (0..<rate).map { Float(sin(Double($0) * 0.1)) * 0.2 }
        XCTAssertEqual(Audio.duration(ofWAV: Audio.preparedWAV(silence + speech + silence)), 1.6, accuracy: 0.05)
    }
}
