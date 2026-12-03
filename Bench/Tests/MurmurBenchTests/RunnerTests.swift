import XCTest
import MurmurCore
@testable import MurmurBenchKit

/// Answers "piece1.", "piece2.", ... and remembers what it was sent.
private final class ScriptedTranscriber: Transcriber, @unchecked Sendable {
    let delay: Double
    let answer: ((Int) -> String)?
    private let lock = NSLock()
    private var _prompts: [String?] = []
    private var _seconds: [Double] = []

    init(delay: Double = 0, answer: ((Int) -> String)? = nil) {
        self.delay = delay
        self.answer = answer
    }

    var name: String { "scripted" }
    var prompts: [String?] { lock.withLock { _prompts } }
    /// The length of each clip it was sent.
    var seconds: [Double] { lock.withLock { _seconds } }

    func transcribe(wav: Data, language: String?, prompt: String?) async throws -> String {
        let count = lock.withLock { () -> Int in
            _prompts.append(prompt)
            _seconds.append(Double(wav.count - 44) / Double(2 * Audio.sampleRate))
            return _prompts.count
        }
        if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay * 1e9)) }
        return answer?(count) ?? "piece\(count)."
    }
}

final class RunnerTests: XCTestCase {
    private func tone(seconds: Double) -> [Float] {
        (0..<Int(seconds * Double(Audio.sampleRate))).map { Float(sin(Double($0) * 0.05)) * 0.2 }
    }

    private func clip(_ id: String, _ kind: Clip.Kind, _ samples: [Float], reference: String = "") -> LoadedClip {
        LoadedClip(clip: Clip(id: id, file: "\(id).wav", kind: kind, reference: reference), samples: samples)
    }

    func testWholeClipIsOneRequestThroughThePipeline() async throws {
        let transcriber = ScriptedTranscriber { _ in " Mr. Quilter is here. [BLANK_AUDIO]" }
        let runner = BenchRunner(transcriber: transcriber, vocabulary: ["Quilter"])
        let result = try await runner.run(Configuration(id: "whole", title: "Whole", mode: .whole),
                                          clips: [clip("a", .short, tone(seconds: 3), reference: "MISTER QUILTER IS HERE")])
        let only = try XCTUnwrap(result.clips?.first)
        XCTAssertEqual(only.text, "Mr. Quilter is here.", "the pipeline drops non-speech markers")
        XCTAssertEqual(only.requests, 1)
        XCTAssertEqual(only.words?.errors, 0)
        XCTAssertEqual(only.namesFound, 1)
        XCTAssertNotNil(only.releaseSeconds)
        XCTAssertNil(result.prompt)
        XCTAssertEqual(result.summary.wer, 0)
        XCTAssertEqual(transcriber.prompts, [nil])
    }

    func testVocabularyPromptIsBuiltByConfig() async throws {
        let transcriber = ScriptedTranscriber()
        let runner = BenchRunner(transcriber: transcriber, vocabulary: ["Quilter", "Birket Foster"])
        let configuration = Configuration(id: "v", title: "Vocabulary", mode: .whole, prompt: .vocabulary)
        let result = try await runner.run(configuration, clips: [clip("a", .short, tone(seconds: 2))])
        let prompt = try XCTUnwrap(result.prompt)
        XCTAssertTrue(prompt.contains("Quilter") && prompt.contains("Birket Foster"), prompt)
        XCTAssertEqual(transcriber.prompts, [prompt])
    }

    func testSilentClipsAreNotSent() async throws {
        // Loud enough that MurmurCore's own filters keep what the engine made up.
        let transcriber = ScriptedTranscriber { _ in "Purple elephants dance slowly." }
        let runner = BenchRunner(transcriber: transcriber)
        let result = try await runner.run(Configuration(id: "whole", title: "Whole", mode: .whole),
                                          clips: [clip("silence", .noise, [Float](repeating: 0, count: Audio.sampleRate * 3)),
                                                  clip("hum", .noise, tone(seconds: 3))])
        let clips = try XCTUnwrap(result.clips)
        XCTAssertEqual(clips[0].skipped, "silent")
        XCTAssertEqual(clips[0].requests, 0)
        XCTAssertEqual(clips[0].noiseWords, 0)
        XCTAssertEqual(clips[1].noiseWords, 4)
        XCTAssertEqual(result.summary.noiseWords, 4)
        XCTAssertEqual(result.summary.noiseClipsWithWords, 1)
        XCTAssertEqual(result.summary.noiseClips, 2)
        XCTAssertNil(result.summary.wer)
    }

    func testAudioVariantsReplaceThePreparedAudio() async throws {
        let silence = [Float](repeating: 0, count: Audio.sampleRate)
        let samples = silence + tone(seconds: 1) + silence
        let transcriber = ScriptedTranscriber()
        let runner = BenchRunner(transcriber: transcriber)
        for audio in [Configuration.AudioPreparation.prepared, .raw, .trim] {
            _ = try await runner.run(Configuration(id: audio.rawValue, title: "", mode: .whole, audio: audio),
                                     clips: [clip("a", .short, samples)])
        }
        let sent = transcriber.seconds
        XCTAssertEqual(sent.count, 3)
        XCTAssertEqual(sent[0], 1.6, accuracy: 0.05, "trimmed to the tone plus 0.3 s each side")
        XCTAssertEqual(sent[1], 3, accuracy: 0.001)
        XCTAssertEqual(sent[2], 1.6, accuracy: 0.05)
    }

    /// How many requests IncrementalTranscription makes for `samples` fed in 1 s blocks: one per cut,
    /// plus the rest when the key is let go.
    private func expectedPieces(_ samples: [Float], pieceSeconds: Double) -> Int {
        var chunker = AudioChunker(target: pieceSeconds)
        var cuts = 0
        var offset = 0
        while offset < samples.count {
            let end = min(samples.count, offset + Audio.sampleRate)
            cuts += chunker.append(Array(samples[offset..<end])).count
            offset = end
        }
        return cuts + (chunker.flush() == nil ? 0 : 1)
    }

    func testIncrementalSendsPiecesAndSkipsIdleTime() async throws {
        let transcriber = ScriptedTranscriber(delay: 0.05)
        let runner = BenchRunner(transcriber: transcriber, vocabulary: [])
        let configuration = Configuration(id: "p10", title: "Pieces of 10 s", mode: .incremental, pieceSeconds: 10)
        let long = tone(seconds: 25)
        let pieces = expectedPieces(long, pieceSeconds: 10)
        XCTAssertGreaterThanOrEqual(pieces, 3)
        let start = Date()
        let result = try await runner.run(configuration, clips: [clip("long", .long, long), clip("short", .short, tone(seconds: 4))])
        XCTAssertLessThan(Date().timeIntervalSince(start), 10, "29 s of audio must not take 29 s when nothing is in flight")
        let clips = try XCTUnwrap(result.clips)
        XCTAssertEqual(clips[0].text, (1...pieces).map { "piece\($0)." }.joined(separator: " "))
        XCTAssertEqual(clips[0].requests, pieces, "a request per cut while recording, then the rest")
        XCTAssertEqual(clips[0].realTimePacing, false)
        XCTAssertGreaterThanOrEqual(clips[0].busySeconds, 0.05 * Double(pieces))
        XCTAssertLessThan(clips[0].busySeconds, 2)
        XCTAssertLessThan(try XCTUnwrap(clips[0].releaseSeconds), 2, "only the last piece is left when the key is let go")
        XCTAssertEqual(clips[1].requests, 1, "a short recording is transcribed whole")
        XCTAssertEqual(clips[1].text, "piece\(pieces + 1).")
        XCTAssertEqual(result.summary.requests, pieces + 1)
        XCTAssertEqual(result.summary.realTimePacedClips, 0)
    }

    func testIncrementalWaitsInRealTimeWhileAPieceIsInFlight() async throws {
        // Each piece takes 1.5 s, longer than a block: the next blocks must wait for real time.
        let transcriber = ScriptedTranscriber(delay: 1.5)
        let runner = BenchRunner(transcriber: transcriber)
        let configuration = Configuration(id: "p5", title: "Pieces of 5 s", mode: .incremental, pieceSeconds: 5)
        let samples = tone(seconds: 10.5)
        XCTAssertEqual(expectedPieces(samples, pieceSeconds: 5), 3)
        let start = Date()
        let result = try await runner.run(configuration, clips: [clip("long", .long, samples)])
        let only = try XCTUnwrap(result.clips?.first)
        XCTAssertEqual(only.requests, 3)
        XCTAssertEqual(only.busySeconds, 4.5, accuracy: 0.5)
        // Two pieces go out while recording, 4 or 5 s apart, and each is done 1.5 s later; the key
        // is let go 1 or 2 s after the second. Left then: at most half a second of it, and the rest.
        // Without waiting for real time, all three pieces (4.5 s) would be left.
        let release = try XCTUnwrap(only.releaseSeconds)
        XCTAssertGreaterThan(release, 1.4)
        XCTAssertLessThan(release, 2.5)
        // Without skipping idle time, it would take the full 10.5 s plus the last piece.
        XCTAssertLessThan(Date().timeIntervalSince(start), 9)
    }

    func testFailuresAreCountedNotScored() async throws {
        struct Broken: Transcriber {
            var name: String { "broken" }
            func transcribe(wav: Data, language: String?, prompt: String?) async throws -> String {
                throw TranscriptionError.badResponse("no")
            }
        }
        let runner = BenchRunner(transcriber: Broken())
        let result = try await runner.run(Configuration(id: "whole", title: "Whole", mode: .whole),
                                          clips: [clip("a", .short, tone(seconds: 2), reference: "HELLO")])
        XCTAssertEqual(result.summary.failures, 1)
        XCTAssertNil(result.summary.wer)
        XCTAssertNotNil(result.clips?.first?.error)
    }
}
