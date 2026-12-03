import XCTest
@testable import MurmurCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class WhisperServerTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func executable(_ name: String, _ body: String) throws -> String {
        try makeScript(name, in: dir, body)
    }

    func testInferenceRequest() async throws {
        let server = FakeWhisperServer()
        let client = FakeHTTPClient { _ in (200, #"{"text":" Hello there.\n"}"#) }
        let transcriber = WhisperServerTranscriber(server: server, modelName: "ggml-small.en", client: client)
        let text = try await transcriber.transcribe(wav: Data([1, 2]), language: "en", prompt: "Murmur.")
        XCTAssertEqual(text, " Hello there.\n")
        XCTAssertEqual(server.starts, 1)
        XCTAssertEqual(transcriber.name, "whisper.cpp (ggml-small.en, kept loaded)")
        let request = try XCTUnwrap(client.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:47813/inference")
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(body.contains("name=\"response_format\"\r\n\r\nverbose_json\r\n"))
        XCTAssertTrue(body.contains("name=\"language\"\r\n\r\nen\r\n"))
        XCTAssertTrue(body.contains("name=\"prompt\"\r\n\r\nMurmur.\r\n"))
        XCTAssertTrue(body.contains("name=\"no_language_probabilities\"\r\n\r\ntrue\r\n"),
                      "language probabilities would cost a second encoder pass")
        XCTAssertTrue(body.contains("name=\"split_on_word\"\r\n\r\ntrue\r\n"))
    }

    /// What whisper-server sends for verbose_json: segments cut every ~60 characters, here inside
    /// "Kubernetes" and before a full stop, and `text` with a line break after every segment.
    static let wrappedResponse = """
    {"task":"transcribe","language":"english","duration":7.4,\
    "text":" So we deployed the new build to the Kub\\nernetes cluster on Friday afternoon\\n. Then we waited.\\n",\
    "segments":[\
    {"id":0,"text":" So we deployed the new build to the Kub","start":0.0,"end":2.9,"tokens":[50363,1406,356],\
    "words":[{"word":" So","start":0.0,"end":0.2,"t_dtw":-1,"probability":0.98}],"temperature":0.0,"avg_logprob":-0.21,"no_speech_prob":0.01},\
    {"id":1,"text":"ernetes cluster on Friday afternoon","start":2.9,"end":5.1,"tokens":[1142,13976],"temperature":0.0,"avg_logprob":-0.3,"no_speech_prob":0.01},\
    {"id":2,"text":". Then we waited.","start":5.1,"end":7.4,"tokens":[13,1396],"temperature":0.0,"avg_logprob":-0.25,"no_speech_prob":0.01}]}
    """

    func testTextIsTheSegmentsJoinedAsTheyAre() async throws {
        let client = FakeHTTPClient { _ in (200, Self.wrappedResponse) }
        let transcriber = WhisperServerTranscriber(server: FakeWhisperServer(), modelName: "m", client: client)
        let text = try await transcriber.transcribe(wav: Data(), language: "en", prompt: nil)
        XCTAssertEqual(text, " So we deployed the new build to the Kubernetes cluster on Friday afternoon. Then we waited.")
        XCTAssertEqual(TranscriptFilter.clean(text),
                       "So we deployed the new build to the Kubernetes cluster on Friday afternoon. Then we waited.",
                       "no space inside a word or before the full stop")
        // Meeting notes still get the timed segments.
        let segments = try await transcriber.transcribeSegments(wav: Data(), language: nil, prompt: nil)
        XCTAssertEqual(segments.map(\.start), [0, 2.9, 5.1])
    }

    func testTextWithoutSegmentsIsUsedAsItIs() async throws {
        let client = FakeHTTPClient { _ in (200, #"{"text":" Quiet.","segments":[]}"#) }
        let transcriber = WhisperServerTranscriber(server: FakeWhisperServer(), modelName: "m", client: client)
        let text = try await transcriber.transcribe(wav: Data(), language: nil, prompt: nil)
        XCTAssertEqual(text, " Quiet.")
    }

    func testAServerThatStopsAnsweringIsStopped() async throws {
        let server = FakeWhisperServer()
        let client = FakeHTTPClient { _ in throw URLError(.timedOut) }
        let transcriber = WhisperServerTranscriber(server: server, modelName: "m", client: client)
        do {
            _ = try await transcriber.transcribe(wav: Data(), language: nil, prompt: nil)
            XCTFail("expected a timeout")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .timedOut)
        }
        XCTAssertEqual(server.stops, 1, "the next request starts a fresh server")

        // Other failures leave the server alone.
        let offline = WhisperServerTranscriber(server: server, modelName: "m",
                                               client: FakeHTTPClient { _ in throw URLError(.cancelled) })
        _ = try? await offline.transcribe(wav: Data(), language: nil, prompt: nil)
        XCTAssertEqual(server.stops, 1)
    }

    func testPortPerUser() {
        XCTAssertEqual(WhisperServer.port(forSetting: 47813, userID: 501), 48314, "the default port moves with the user")
        XCTAssertEqual(WhisperServer.port(forSetting: 47813, userID: 0), 47813)
        XCTAssertEqual(WhisperServer.port(forSetting: 47813, userID: 2501), 48314)
        XCTAssertEqual(WhisperServer.port(forSetting: 50000, userID: 501), 50000, "a port set by hand is used as set")
    }

    func testPortTakenByAnotherProgramIsReported() async throws {
        let marker = dir.appendingPathComponent("started.txt")
        let binary = try executable("whisper-server", "touch \"\(marker.path)\"; exec sleep 30")
        let model = dir.appendingPathComponent("ggml-small.en.bin")
        try Data().write(to: model)
        let other = try listeningSocket()
        defer { close(other.fd) }
        XCTAssertTrue(WhisperServer.somethingListens(onPort: other.port))
        let server = WhisperServer(.init(binary: binary, model: model.path, port: other.port, threads: 1,
                                         language: "en", stateDirectory: dir),
                                   client: FakeHTTPClient { _ in (200, "<html>someone else</html>") })
        do {
            try await server.ensureRunning()
            XCTFail("expected the port to be reported as taken")
        } catch let error as WhisperServerError {
            XCTAssertEqual(error, .portInUse(other.port))
            XCTAssertTrue(error.description.contains("serverPort"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "nothing was started to fight over the port")
        server.stop()
    }

    func testFreePortIsFree() throws {
        let socket = try listeningSocket()
        close(socket.fd)
        XCTAssertFalse(WhisperServer.somethingListens(onPort: socket.port))
    }

    func testComesUpSoonAfterItAnswers() async throws {
        let binary = try executable("whisper-server", "exec sleep 30")
        let model = dir.appendingPathComponent("ggml-small.en.bin")
        try Data().write(to: model)
        let checks = Counter()
        let client = FakeHTTPClient { request in
            // Loading the model: the first four health checks find nothing listening yet.
            if request.httpMethod != "POST", checks.next() <= 4 { throw URLError(.cannotConnectToHost) }
            return (200, "<html>whisper.cpp</html>")
        }
        let server = WhisperServer(.init(binary: binary, model: model.path, port: 47998, threads: 1,
                                         language: "en", stateDirectory: dir, warmUp: false), client: client)
        let started = Date()
        try await server.ensureRunning()
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.7, "checked every 50 ms, not every 250 ms")
        server.stop()
    }

    func testWarmsUpOnceAfterStarting() async throws {
        let binary = try executable("whisper-server", "exec sleep 30")
        let model = dir.appendingPathComponent("ggml-small.en.bin")
        try Data().write(to: model)
        let client = FakeHTTPClient { _ in (200, #"{"text":""}"#) }
        let server = WhisperServer(.init(binary: binary, model: model.path, port: 47998, threads: 1,
                                         language: "en", stateDirectory: dir), client: client)
        try await server.ensureRunning()
        for _ in 0..<50 where !client.requests.contains(where: { $0.httpMethod == "POST" }) {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        try await server.ensureRunning() // already up: no second warm-up
        try await Task.sleep(nanoseconds: 100_000_000)
        let posts = client.requests.filter { $0.httpMethod == "POST" }
        XCTAssertEqual(posts.count, 1)
        XCTAssertEqual(posts.first?.url?.absoluteString, "http://127.0.0.1:47998/inference")
        let body = String(decoding: posts.first?.httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(body.contains("name=\"no_language_probabilities\"\r\n\r\ntrue\r\n"))
        server.stop()

        let quiet = FakeHTTPClient { _ in (200, #"{"text":""}"#) }
        let cold = WhisperServer(.init(binary: binary, model: model.path, port: 47998, threads: 1,
                                       language: "en", stateDirectory: dir, warmUp: false), client: quiet)
        try await cold.ensureRunning()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertFalse(quiet.requests.contains { $0.httpMethod == "POST" })
        cold.stop()
    }

    func testStopLeavesAnotherServersPidFile() async throws {
        let binary = try executable("whisper-server", "exec sleep 30")
        let model = dir.appendingPathComponent("ggml-small.en.bin")
        try Data().write(to: model)
        let server = WhisperServer(.init(binary: binary, model: model.path, port: 47998, threads: 1,
                                         language: "en", stateDirectory: dir, warmUp: false),
                                   client: FakeHTTPClient { _ in (200, "ok") })
        try await server.ensureRunning()
        let pidFile = dir.appendingPathComponent("whisper-server.pid")
        // Another server has written its pid since.
        try Data("999999".utf8).write(to: pidFile)
        server.stop()
        XCTAssertEqual(try String(contentsOf: pidFile, encoding: .utf8), "999999")

        // A server that never started does not touch it either.
        WhisperServer(.init(binary: binary, model: model.path, port: 47997, threads: 1, language: "en",
                            stateDirectory: dir)).stop()
        XCTAssertTrue(FileManager.default.fileExists(atPath: pidFile.path))
    }

    func testAServerStartedByThisAppIsNotTakenForAnOrphan() async throws {
        // Not `exec`: the process keeps the name whisper-server, as the real one does.
        let binary = try executable("whisper-server", "sleep 30")
        let model = dir.appendingPathComponent("ggml-small.en.bin")
        try Data().write(to: model)
        let first = WhisperServer(.init(binary: binary, model: model.path, port: 47998, threads: 1,
                                        language: "en", stateDirectory: dir, warmUp: false),
                                  client: FakeHTTPClient { _ in (200, "ok") })
        try await first.ensureRunning()
        let pidText = try String(contentsOf: dir.appendingPathComponent("whisper-server.pid"), encoding: .utf8)
        let pid = try XCTUnwrap(Int32(pidText))
        let second = WhisperServer(.init(binary: binary, model: model.path, port: 47997, threads: 1,
                                         language: "en", stateDirectory: dir, warmUp: false),
                                   client: FakeHTTPClient { _ in (200, "ok") })
        try await second.ensureRunning()
        XCTAssertEqual(kill(pid, 0), 0, "the first server's process is still running")
        first.stop()
        second.stop()
    }

    func testAReplacedServerUsesTheCurrentOne() async throws {
        let marker = dir.appendingPathComponent("old-started.txt")
        let oldBinary = try executable("whisper-server", "touch \"\(marker.path)\"; exec sleep 30")
        let oldModel = dir.appendingPathComponent("ggml-small.en.bin")
        try Data().write(to: oldModel)
        let old = WhisperServer.shared(.init(binary: oldBinary, model: oldModel.path, port: 47996, threads: 1,
                                             language: "en", stateDirectory: dir))
        let newModel = dir.appendingPathComponent("missing-model.bin").path
        let current = WhisperServer.shared(.init(binary: oldBinary, model: newModel, port: 47995, threads: 1,
                                                 language: "en", stateDirectory: dir))
        defer { WhisperServer.stopShared() }
        XCTAssertFalse(old === current)
        XCTAssertEqual(old.baseURL, current.baseURL, "requests from an old reference go to the current server")
        do {
            try await old.ensureRunning()
            XCTFail("expected the current server's failure")
        } catch {
            XCTAssertEqual(error as? TranscriptionError, .modelNotFound(newModel), "the current server was asked to start")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "the old server never started a process")

        // Stopped with nothing in its place: an old reference starts nothing.
        WhisperServer.stopShared()
        do {
            try await current.ensureRunning()
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    func testSegmentsCarryTimestamps() async throws {
        let client = FakeHTTPClient { _ in
            (200, #"{"task":"transcribe","language":"en","duration":6.2,"text":" Hi. How are you?","segments":[{"id":0,"start":0.0,"end":1.4,"text":" Hi."},{"id":1,"start":2.0,"end":6.2,"text":" How are you?"}]}"#)
        }
        let transcriber = WhisperServerTranscriber(server: FakeWhisperServer(), modelName: "m", client: client)
        let segments = try await transcriber.transcribeSegments(wav: Data(), language: nil, prompt: nil)
        XCTAssertEqual(segments, [TimedText(start: 0, end: 1.4, text: " Hi."), TimedText(start: 2, end: 6.2, text: " How are you?")])
    }

    func testTimeoutSaysHowLongItWaited() {
        XCTAssertEqual(WhisperServerError.timedOut(seconds: 120).description, "whisper-server did not come up within 2 minutes.")
        XCTAssertEqual(WhisperServerError.timedOut(seconds: 900).description, "whisper-server did not come up within 15 minutes.")
        XCTAssertEqual(WhisperServerError.timedOut(seconds: 90).description, "whisper-server did not come up within 90 seconds.")
    }

    func testRestartsAServerThatDied() async throws {
        let server = FakeWhisperServer()
        let calls = Counter()
        let client = FakeHTTPClient { _ in
            if calls.next() == 1 { throw URLError(.cannotConnectToHost) }
            return (200, #"{"text":"ok"}"#)
        }
        let transcriber = WhisperServerTranscriber(server: server, modelName: "m", client: client)
        let text = try await transcriber.transcribe(wav: Data(), language: nil, prompt: nil)
        XCTAssertEqual(text, "ok")
        XCTAssertEqual(server.starts, 2)
    }

    func testServerThatExitsReportsItsLog() async throws {
        let binary = try executable("whisper-server", "echo 'error: failed to bind port' >&2; exit 1")
        let model = dir.appendingPathComponent("ggml-small.en.bin")
        try Data().write(to: model)
        let server = WhisperServer(.init(binary: binary, model: model.path, port: 47999, threads: 2,
                                         language: "en", stateDirectory: dir),
                                   client: FakeHTTPClient { _ in throw URLError(.cannotConnectToHost) })
        do {
            try await server.ensureRunning()
            XCTFail("expected failure")
        } catch let error as WhisperServerError {
            XCTAssertEqual(error, .exited(log: "error: failed to bind port"))
        }
        server.stop()
    }

    func testServerComesUpWhenItAnswers() async throws {
        let binary = try executable("whisper-server", "echo \"$@\" > \"$(dirname \"$0\")/args.txt\"; exec sleep 30")
        let model = dir.appendingPathComponent("ggml-small.en.bin")
        try Data().write(to: model)
        let server = WhisperServer(.init(binary: binary, model: model.path, port: 47999, threads: 3,
                                         language: "en", stateDirectory: dir),
                                   client: FakeHTTPClient { _ in (200, "<html>whisper.cpp</html>") })
        try await server.ensureRunning()
        try await server.ensureRunning() // already up: no second process
        // The fake answers health checks at once, so the script may still be writing its args.
        let argsFile = dir.appendingPathComponent("args.txt")
        for _ in 0..<50 where (try? String(contentsOf: argsFile, encoding: .utf8))?.isEmpty ?? true {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let args = try String(contentsOf: argsFile, encoding: .utf8)
        XCTAssertEqual(args.trimmingCharacters(in: .whitespacesAndNewlines),
                       "-m \(model.path) --host 127.0.0.1 --port 47999 -t 3 -l en")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("whisper-server.pid").path))
        server.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("whisper-server.pid").path))
    }

    func testMissingModel() async {
        let server = WhisperServer(.init(binary: "/bin/sh", model: dir.appendingPathComponent("none.bin").path,
                                         port: 47999, threads: 1, language: "en", stateDirectory: dir))
        do {
            try await server.ensureRunning()
            XCTFail("expected failure")
        } catch {
            XCTAssertEqual(error as? TranscriptionError, .modelNotFound(dir.appendingPathComponent("none.bin").path))
        }
    }

    func testConfigPrefersTheServerWhenInstalled() throws {
        let cli = try executable("whisper-cli", "exit 0")
        _ = try executable("whisper-server", "exit 0")
        var config = Config()
        config.transcription.engine = .local
        config.transcription.whisperCpp.binary = cli
        let transcriber = try XCTUnwrap(try config.makeTranscriber(env: [:]) as? WhisperServerTranscriber)
        XCTAssertEqual(transcriber.server.baseURL.port, WhisperServer.port(forSetting: 47813), "the default port is per user")
        config.transcription.whisperCpp.keepModelLoaded = false
        XCTAssertTrue(try config.makeTranscriber(env: [:]) is WhisperCppTranscriber)
        XCTAssertEqual(WhisperCppTranscriber.locateServer(configuredCli: "", environment: ["PATH": dir.path],
                                                          bundled: nil, searchDirectories: []),
                       dir.appendingPathComponent("whisper-server").path)
    }
}
