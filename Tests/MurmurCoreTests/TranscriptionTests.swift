import XCTest
@testable import MurmurCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class WhisperCppTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func script(_ body: String) throws -> String {
        try makeScript("whisper-cli", in: dir, body)
    }

    func model() throws -> String {
        let url = dir.appendingPathComponent("ggml-small.en.bin")
        try Data().write(to: url)
        return url.path
    }

    func testRunsCliAndJoinsLines() async throws {
        // Echo the arguments so we can check them, then print what whisper-cli would.
        let binary = try script("""
        echo "$@" > "$(dirname "$0")/args.txt"
        echo " Hello there."
        echo ""
        echo " How are you?"
        """)
        let transcriber = WhisperCppTranscriber(binary: binary, model: try model(), threads: 4)
        let text = try await transcriber.transcribe(wav: Audio.wav(samples: [0]), language: "en", prompt: "Murmur.")
        XCTAssertEqual(text, "Hello there. How are you?")
        let args = try String(contentsOf: dir.appendingPathComponent("args.txt"), encoding: .utf8)
        XCTAssertTrue(args.contains("-m \(dir.path)/ggml-small.en.bin -f "))
        XCTAssertTrue(args.contains("-t 4 --no-timestamps --no-prints -l en --prompt Murmur."))
    }

    func testFailureReportsStderr() async throws {
        let binary = try script("echo 'failed to load model' >&2; exit 3")
        let transcriber = WhisperCppTranscriber(binary: binary, model: try model())
        do {
            _ = try await transcriber.transcribe(wav: Data(), language: nil, prompt: nil)
            XCTFail("expected failure")
        } catch {
            XCTAssertEqual(error as? TranscriptionError, .whisperFailed(status: 3, output: "failed to load model"))
        }
    }

    func testMissingModel() async throws {
        let transcriber = WhisperCppTranscriber(binary: try script("exit 0"), model: dir.appendingPathComponent("nope.bin").path)
        do {
            _ = try await transcriber.transcribe(wav: Data(), language: nil, prompt: nil)
            XCTFail("expected failure")
        } catch {
            XCTAssertEqual(error as? TranscriptionError, .modelNotFound(dir.appendingPathComponent("nope.bin").path))
        }
    }

    func testCancelKillsTheProcess() async throws {
        let binary = try script("exec sleep 30")
        let transcriber = WhisperCppTranscriber(binary: binary, model: try model())
        let start = Date()
        let task = Task { try await transcriber.transcribe(wav: Data(), language: nil, prompt: nil) }
        try await Task.sleep(nanoseconds: 300_000_000)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "got \(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    func testLocateBinary() throws {
        let binary = try script("exit 0")
        XCTAssertEqual(WhisperCppTranscriber.locateBinary(configured: binary), binary)
        XCTAssertNil(WhisperCppTranscriber.locateBinary(configured: dir.appendingPathComponent("missing").path))
        // Nothing bundled and no usual places, so a whisper-cpp installed on this machine does not count.
        XCTAssertEqual(WhisperCppTranscriber.locateBinary(configured: "", environment: ["PATH": "/nowhere:\(dir.path)"],
                                                          bundled: nil, searchDirectories: []), binary)
    }

    func testLocateFindsTheOldNameLast() throws {
        let old = dir.appendingPathComponent("old")
        let new = dir.appendingPathComponent("new")
        for folder in [old, new] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let legacy = try makeScript("whisper-cpp", in: old, "exit 0")
        XCTAssertEqual(WhisperCppTranscriber.locateBinary(configured: "", environment: ["PATH": old.path],
                                                          bundled: nil, searchDirectories: []), legacy)
        let current = try makeScript("whisper-cli", in: new, "exit 0")
        XCTAssertEqual(WhisperCppTranscriber.locateBinary(configured: "", environment: ["PATH": "\(old.path):\(new.path)"],
                                                          bundled: nil, searchDirectories: []), current)
    }

    func testBundledWhisperWinsOverHomebrew() throws {
        let bundled = dir.appendingPathComponent("bundled")
        let path = bundled.appendingPathComponent("path")
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        for folder in [bundled, path] {
            for name in ["whisper-server", "whisper-cli"] { try makeScript(name, in: folder, "") }
        }
        let env = ["PATH": path.path]
        XCTAssertEqual(WhisperCppTranscriber.locateServer(configuredCli: "", environment: env, bundled: bundled.path),
                       bundled.appendingPathComponent("whisper-server").path)
        XCTAssertEqual(WhisperCppTranscriber.locateBinary(configured: "", environment: env, bundled: bundled.path),
                       bundled.appendingPathComponent("whisper-cli").path)
        XCTAssertEqual(WhisperCppTranscriber.locateServer(configuredCli: "", environment: env, bundled: nil, searchDirectories: []),
                       path.appendingPathComponent("whisper-server").path)
    }
}

final class TranscriptionTests: XCTestCase {
    func testTranscriptFilter() {
        XCTAssertEqual(TranscriptFilter.clean(" [BLANK_AUDIO] "), "")
        XCTAssertEqual(TranscriptFilter.clean("Hello [Music] world\n again"), "Hello world again")
        XCTAssertEqual(TranscriptFilter.clean("Thanks for watching!"), "")
        XCTAssertEqual(TranscriptFilter.clean("Thank you."), "Thank you.")
        // The captions the speech benchmark's noise clips got: dropped, wherever they are.
        XCTAssertEqual(TranscriptFilter.clean(" (water rushing)"), "")
        XCTAssertEqual(TranscriptFilter.clean("(clippers buzzing)"), "")
        XCTAssertEqual(TranscriptFilter.clean("So (laughs) that's the plan."), "So that's the plan.")
        XCTAssertEqual(TranscriptFilter.clean("♪ ♪"), "")
        // Parentheses with a capital or a digit are speech, kept as written.
        XCTAssertEqual(TranscriptFilter.clean("The API (Application Programming Interface) is down."),
                       "The API (Application Programming Interface) is down.")
        XCTAssertEqual(TranscriptFilter.clean("Version (2) ships."), "Version (2) ships.")
    }

    func testDefaultSegmentsIsTheWholeClip() async throws {
        let segments = try await FakeTranscriber(text: "hello").transcribeSegments(
            wav: Audio.wav(samples: [Float](repeating: 0, count: 32_000)), language: nil, prompt: nil)
        XCTAssertEqual(segments, [TimedText(start: 0, end: 2, text: "hello")])
    }

    func testWhisperAPIRequest() async throws {
        let client = FakeHTTPClient { _ in (200, #"{"text":" hello there "}"#) }
        let transcriber = WhisperAPITranscriber(service: "Groq", baseURL: HostedAPI.groq.baseURL, apiKey: "gsk",
                                                model: "whisper-large-v3-turbo", client: client)
        let text = try await transcriber.transcribe(wav: Data([1, 2, 3]), language: "en", prompt: "Kubernetes.")
        XCTAssertEqual(text, " hello there ")
        let request = try XCTUnwrap(client.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api.groq.com/openai/v1/audio/transcriptions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer gsk")
        XCTAssertTrue(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") ?? false)
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(body.contains("name=\"model\"\r\n\r\nwhisper-large-v3-turbo\r\n"))
        XCTAssertTrue(body.contains("name=\"language\"\r\n\r\nen\r\n"))
        XCTAssertTrue(body.contains("name=\"prompt\"\r\n\r\nKubernetes.\r\n"))
        XCTAssertTrue(body.contains("filename=\"audio.wav\""))
    }

    func testAPIErrorsCarryTheMessage() async {
        let client = FakeHTTPClient { _ in (401, #"{"error":{"message":"Invalid API Key"}}"#) }
        let transcriber = WhisperAPITranscriber(service: "Groq", baseURL: HostedAPI.groq.baseURL, apiKey: "bad",
                                                model: "m", client: client)
        do {
            _ = try await transcriber.transcribe(wav: Data(), language: nil, prompt: nil)
            XCTFail("expected an error")
        } catch let error as APIError {
            XCTAssertEqual(error.status, 401)
            XCTAssertEqual(error.description, "Groq returned HTTP 401 (check the API key in .env): Invalid API Key")
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testAppleEngineNeedsTheMacApp() {
        var config = Config()
        config.transcription.engine = .apple
        XCTAssertThrowsError(try config.makeTranscriber(env: [:])) { error in
            XCTAssertEqual(error as? TranscriptionError, .appleSpeechUnavailable)
        }
        XCTAssertEqual(try Config.parse(#"{"transcription": {"engine": "apple"}}"#).transcription.engine, .apple)
    }

    func testConcurrencyByEngine() {
        XCTAssertTrue(WhisperAPITranscriber(service: "Groq", baseURL: HostedAPI.groq.baseURL, apiKey: "k", model: "m").takesConcurrentRequests)
        XCTAssertFalse(WhisperCppTranscriber(binary: "/x", model: "/y").takesConcurrentRequests)
    }
}
