import XCTest
@testable import MurmurCore

/// Hears the given texts in turn, and records the prompts it was sent.
final class ScriptedTranscriber: Transcriber, @unchecked Sendable {
    private let lock = NSLock()
    private var texts: [String]
    private var _prompts: [String?] = []
    var name: String { "scripted" }

    init(_ texts: [String]) { self.texts = texts }

    func transcribe(wav: Data, language: String?, prompt: String?) async throws -> String {
        lock.withLock {
            _prompts.append(prompt)
            return texts.isEmpty ? "" : texts.removeFirst()
        }
    }

    var prompts: [String?] { lock.withLock { _prompts } }
}

final class IncrementalTests: XCTestCase {
    private func speech(seconds: Double) -> [Float] {
        (0..<Int(seconds * Double(Audio.sampleRate))).map { Float(sin(Double($0) * 0.05)) * 0.2 }
    }

    func testShortRecordingIsLeftToTheCaller() async throws {
        let transcriber = CountingTranscriber()
        let incremental = IncrementalTranscription(transcriber: transcriber, language: "en", prompt: nil, chunkSeconds: 10)
        await incremental.append(speech(seconds: 4))
        let early = try await incremental.finish()
        XCTAssertNil(early)
        XCTAssertEqual(transcriber.calls, 0)
    }

    func testLongRecordingIsTranscribedInOrderWithContext() async throws {
        let transcriber = CountingTranscriber()
        let incremental = IncrementalTranscription(transcriber: transcriber, language: "en", prompt: "Kubernetes.", chunkSeconds: 10)
        for _ in 0..<5 { await incremental.append(speech(seconds: 5)) }  // 25 s: two cuts, then the rest
        let text = try await incremental.finish()
        XCTAssertEqual(text, "piece1. piece2. piece3.")
        XCTAssertEqual(transcriber.prompts.first!, "Kubernetes.")
        XCTAssertEqual(transcriber.prompts.last!, "Kubernetes. piece1. piece2.")
    }

    func testCarriedWordsAreCorrected() async throws {
        let transcriber = ScriptedTranscriber(["We tried cloud code today.", "It worked."])
        let incremental = IncrementalTranscription(transcriber: transcriber, language: "en", prompt: nil, chunkSeconds: 10,
                                                   corrections: [Correction(heard: "cloud code", write: "Claude Code")])
        await incremental.append(speech(seconds: 15))
        let text = try await incremental.finish()
        XCTAssertEqual(transcriber.prompts, [nil, "We tried Claude Code today."], "the fixed spelling is passed on")
        XCTAssertEqual(text, "We tried cloud code today. It worked.", "the pipeline applies corrections to the result")
    }

    func testAPieceThatOnlyRepeatsThePromptIsDropped() async throws {
        let transcriber = ScriptedTranscriber(["The plan for the launch is ready.", "The plan for the launch is ready.", "Ship it."])
        let incremental = IncrementalTranscription(transcriber: transcriber, language: "en", prompt: nil, chunkSeconds: 10)
        await incremental.append(speech(seconds: 25))
        let text = try await incremental.finish()
        XCTAssertEqual(text, "The plan for the launch is ready. Ship it.")
    }

    func testPipelineUsesTheEarlyTranscript() async throws {
        let transcriber = CountingTranscriber()
        let incremental = IncrementalTranscription(transcriber: transcriber, language: nil, prompt: nil, chunkSeconds: 10)
        let audio = speech(seconds: 22)
        await incremental.append(audio)
        let pipeline = DictationPipeline(transcriber: transcriber, cleaner: nil, language: nil, prompt: nil)
        let result = try await pipeline.run(samples: audio, incremental: incremental, context: TargetContext())
        XCTAssertEqual(result.text, "piece1. piece2. piece3.")
        XCTAssertEqual(transcriber.calls, 3, "the whole clip is not transcribed again")
    }

    func testShortPhrasesSkipCleanup() async throws {
        let cleaner = FakeCleaner { _ in "Cleaned up text here." }
        let short = DictationPipeline(transcriber: FakeTranscriber(text: "Sounds good."), cleaner: cleaner, language: nil, prompt: nil)
        let result = try await short.run(samples: speech(seconds: 1), context: TargetContext())
        XCTAssertEqual(result.text, "Sounds good.")
        XCTAssertNil(result.cleanupSeconds)
        let long = DictationPipeline(transcriber: FakeTranscriber(text: "so um I think we should ship it"), cleaner: cleaner,
                                     language: nil, prompt: nil)
        let cleaned = try await long.run(samples: speech(seconds: 1), context: TargetContext())
        XCTAssertNotNil(cleaned.cleanupSeconds)
    }
}
