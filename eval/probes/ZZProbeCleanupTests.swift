import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import MurmurCore

// Hidden probe for the cleanup-vocabulary task. It only uses API that existed before the task:
// the pipeline is built from Config with Groq for both steps, and a fake HTTP client stands in for
// Groq, answering transcription with `transcript` and chat with `reply`. Each test is worth 1 point.
private final class ProbeServer: HTTPClient, @unchecked Sendable {
    let transcript: String
    let reply: String
    private let lock = NSLock()
    private var bodies: [String] = []

    init(transcript: String, reply: String) {
        self.transcript = transcript
        self.reply = reply
    }

    var chatBodies: [String] { lock.lock(); defer { lock.unlock() }; return bodies }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        if url.path.hasSuffix("/audio/transcriptions") {
            return (try JSONSerialization.data(withJSONObject: ["text": transcript]), ok)
        }
        if url.path.hasSuffix("/chat/completions") {
            let body = request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
            lock.lock(); bodies.append(body); lock.unlock()
            let json: [String: Any] = ["choices": [["message": ["role": "assistant", "content": reply]]]]
            return (try JSONSerialization.data(withJSONObject: json), ok)
        }
        return (Data(), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!)
    }
}

final class ZZProbeCleanupTests: XCTestCase {
    let speech: [Float] = (0..<16_000).map { sin(Float($0) / 10) * 0.2 }

    private func run(heard: String, reply: String) async throws -> (PipelineResult, ProbeServer) {
        var config = Config()
        config.transcription.engine = .groq
        config.cleanup.provider = .groq
        config.transcription.vocabulary = ["Kubernetes", "Priya Raman"]
        config.transcription.corrections = [Correction(heard: "cloud code", write: "Claude Code")]
        let server = ProbeServer(transcript: heard, reply: reply)
        let pipeline = try DictationPipeline(config: config, env: ["GROQ_API_KEY": "k"], mode: .clean, client: server)
        return (try await pipeline.run(samples: speech, context: TargetContext()), server)
    }

    private let plain = ("so um we moved the whole cluster over last week and it went fine",
                         "So we moved the whole cluster over last week, and it went fine.")

    func testP1PromptListsTheVocabulary() async throws {
        let (_, server) = try await run(heard: plain.0, reply: plain.1)
        let body = try XCTUnwrap(server.chatBodies.first)
        XCTAssertTrue(body.contains("Kubernetes") && body.contains("Priya Raman"), body)
    }

    func testP2PromptListsCorrectionTargets() async throws {
        let (_, server) = try await run(heard: plain.0, reply: plain.1)
        let body = try XCTUnwrap(server.chatBodies.first)
        XCTAssertTrue(body.contains("Claude Code"), body)
    }

    func testP3DroppedVocabularyTermFallsBackToWhatWasSaid() async throws {
        let (result, _) = try await run(heard: "so um we moved everything to Kubernetes last week with Priya Raman",
                                        reply: "So we moved everything to communities last week with Priya Raman.")
        XCTAssertEqual(result.text, result.transcript)
        XCTAssertNotNil(result.cleanupProblem)
    }

    func testP4UndoneCorrectionNeverReachesTheText() async throws {
        let (result, _) = try await run(heard: "um open cloud code and run the tests again please",
                                        reply: "Open cloud code and run the tests again, please.")
        XCTAssertTrue(result.text.contains("Claude Code"), result.text)
    }

    func testP5RewrittenSentenceFallsBackToWhatWasSaid() async throws {
        let (result, _) = try await run(
            heard: "um so I think we should probably move the launch to next Thursday because the docs are not ready",
            reply: "Okay, I believe we ought to push the release to the following Friday since the documentation isn't finished.")
        XCTAssertEqual(result.text, result.transcript)
        XCTAssertNotNil(result.cleanupProblem)
    }

    func testP6FillerRemovalIsAccepted() async throws {
        let (result, _) = try await run(heard: "um so like I was thinking we could uh meet tomorrow at the office",
                                        reply: "So I was thinking we could meet tomorrow at the office.")
        XCTAssertEqual(result.text, "So I was thinking we could meet tomorrow at the office.")
        XCTAssertNil(result.cleanupProblem)
    }

    func testP7AbsentVocabularyIsNoReasonToReject() async throws {
        let (result, _) = try await run(heard: "um can you send me the slides before the meeting tomorrow",
                                        reply: "Can you send me the slides before the meeting tomorrow?")
        XCTAssertEqual(result.text, "Can you send me the slides before the meeting tomorrow?")
        XCTAssertNil(result.cleanupProblem)
    }

    func testP8SmallRewordingIsAccepted() async throws {
        let (result, _) = try await run(heard: "um I'm gonna send the report to the team tomorrow morning okay",
                                        reply: "I'm going to send the report to the team tomorrow morning, okay.")
        XCTAssertEqual(result.text, "I'm going to send the report to the team tomorrow morning, okay.")
        XCTAssertNil(result.cleanupProblem)
    }
}
