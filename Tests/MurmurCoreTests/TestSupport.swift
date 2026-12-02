import XCTest
@testable import MurmurCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Stand-ins and helpers shared by the tests.

/// Records requests and answers them from a closure.
final class FakeHTTPClient: HTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    let respond: @Sendable (URLRequest) async throws -> (Int, String)

    init(respond: @escaping @Sendable (URLRequest) async throws -> (Int, String)) {
        self.respond = respond
    }

    var requests: [URLRequest] {
        lock.withLock { _requests }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { _requests.append(request) }
        let (status, body) = try await respond(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (Data(body.utf8), response)
    }
}

/// Always hears `text`.
struct FakeTranscriber: Transcriber {
    var text: String
    var name: String { "fake" }
    func transcribe(wav: Data, language: String?, prompt: String?) async throws -> String { text }
}

/// Answers with a numbered piece per request, so order and prompts can be checked.
final class CountingTranscriber: Transcriber, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var _prompts: [String?] = []
    var name: String { "counting" }

    func transcribe(wav: Data, language: String?, prompt: String?) async throws -> String {
        let n = lock.withLock { () -> Int in
            count += 1
            _prompts.append(prompt)
            return count
        }
        return "piece\(n)."
    }

    var calls: Int { lock.withLock { count } }
    var prompts: [String?] { lock.withLock { _prompts } }
}

struct FakeCleaner: TextCleaner {
    var result: @Sendable (String) async throws -> String
    var name: String { "fake" }
    func clean(_ transcript: String, context: TargetContext) async throws -> String { try await result(transcript) }
}

struct FakeChat: ChatModel {
    var name = "fake"
    var parallelRequests = 1
    var reply: @Sendable (String, String) async throws -> String
    func complete(system: String, user: String, maxTokens: Int, timeout: TimeInterval) async throws -> String {
        try await reply(system, user)
    }
}

/// Records the prompts a `FakeChat` was given.
final class ChatLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [(system: String, user: String)] = []
    var calls: [(system: String, user: String)] { lock.withLock { _calls } }
    func record(_ system: String, _ user: String) { lock.withLock { _calls.append((system, user)) } }
}

/// Counts calls running at the same time.
actor InFlight {
    private var now = 0
    private(set) var most = 0
    func enter() { now += 1; most = max(most, now) }
    func leave() { now -= 1 }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.withLock { value += 1; return value } }
}

final class FakeWhisperServer: WhisperServing, @unchecked Sendable {
    let baseURL = URL(string: "http://127.0.0.1:47813")!
    private let lock = NSLock()
    private var _starts = 0
    var starts: Int { lock.withLock { _starts } }
    func ensureRunning() async throws { lock.withLock { _starts += 1 } }
}

/// The JSON body of a request, or an empty dictionary.
func jsonBody(_ request: URLRequest) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]) ?? [:]
}

/// Everything a stream yields, in order.
func collect(_ stream: AsyncThrowingStream<String, Error>) async throws -> [String] {
    var all: [String] = []
    for try await text in stream { all.append(text) }
    return all
}

/// Bytes in a gibibyte, for memory sizes.
let gib: UInt64 = 1 << 30

/// An executable shell script called `name` in `folder`.
@discardableResult
func makeScript(_ name: String, in folder: URL, _ body: String) throws -> String {
    let url = folder.appendingPathComponent(name)
    try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url.path
}
