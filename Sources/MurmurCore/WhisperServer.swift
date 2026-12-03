import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A whisper.cpp server that `WhisperServerTranscriber` sends audio to. `WhisperServer` is the
/// real one; tests use a stand-in.
public protocol WhisperServing: Sendable {
    var baseURL: URL { get }
    /// Starts the server if it is not running and waits until it answers.
    func ensureRunning() async throws
    /// A request got no answer in time: the server is stuck. Stop it, so the next request starts a
    /// fresh one.
    func stopUnresponsive()
}

extension WhisperServing {
    public func stopUnresponsive() {}
}

public enum WhisperServerError: Error, CustomStringConvertible, Equatable {
    case exited(log: String)
    /// It did not answer within this many seconds of starting.
    case timedOut(seconds: Int)
    /// Another program already listens on the port, so whisper-server cannot use it.
    case portInUse(Int)

    public var description: String {
        switch self {
        case let .exited(log):
            return "whisper-server stopped while starting: \(log.isEmpty ? "no output" : log)"
        case let .timedOut(seconds):
            let limit = seconds % 60 == 0 ? "\(seconds / 60) minutes" : "\(seconds) seconds"
            return "whisper-server did not come up within \(limit)."
        case let .portInUse(port):
            return "Port \(port) on this Mac is taken by another program, so whisper-server cannot start. "
                + "Quit that program, or set transcription.whisperCpp.serverPort to another number."
        }
    }
}

/// Keeps whisper.cpp's `whisper-server` running with the model loaded, so each dictation skips
/// the model load (and, on first use, the Metal kernel compile) that `whisper-cli` pays every time.
///
/// The app gets its server from `shared`, which hands out one server at a time. A server that
/// `shared` has replaced (another model, port, ...) never starts a process again: whoever still
/// holds it is sent to the current one instead, so an old reference cannot stop or fight the
/// server in use.
public final class WhisperServer: WhisperServing, @unchecked Sendable {
    public struct Settings: Equatable, Sendable {
        public var binary: String
        public var model: String
        public var port: Int
        public var threads: Int
        public var language: String
        /// Holds the pid file and the server log.
        public var stateDirectory: URL
        /// Run one short inference on silence as soon as the server is up, so the first dictation
        /// does not pay for setting up the GPU.
        public var warmUp: Bool

        public init(binary: String, model: String, port: Int, threads: Int, language: String,
                    stateDirectory: URL = AppPaths.directory, warmUp: Bool = true) {
            self.binary = binary
            self.model = model
            self.port = port
            self.threads = threads
            self.language = language
            self.stateDirectory = stateDirectory
            self.warmUp = warmUp
        }
    }

    public let settings: Settings
    private let client: HTTPClient
    private let lock = NSLock()
    private var process: Process?
    private var startTask: Task<Void, Error>?
    /// Set once `shared` has handed out another server in this one's place, or `stopShared` ran.
    private var retired = false

    public init(_ settings: Settings, client: HTTPClient = URLSessionHTTPClient()) {
        self.settings = settings
        self.client = client
    }

    /// Where this server's own process listens.
    private var ownBaseURL: URL { URL(string: "http://127.0.0.1:\(settings.port)")! }

    /// Where requests go: this server, or the one that replaced it.
    public var baseURL: URL { (try? successor())?.baseURL ?? ownBaseURL }

    var pidFile: URL { settings.stateDirectory.appendingPathComponent("whisper-server.pid") }
    var logFile: URL { settings.stateDirectory.appendingPathComponent("whisper-server.log") }

    // MARK: One server per app

    private static let registryLock = NSLock()
    private static var current: WhisperServer?
    /// Every process a server in this app started. A pid file naming one of them is not left over
    /// from a crash: the server that started it looks after it.
    private static var launchedPids: Set<Int32> = []

    /// The running server for these settings. A server with different settings (another model,
    /// port, ...) is stopped and retired first, so there is only ever one.
    public static func shared(_ settings: Settings) -> WhisperServer {
        registryLock.withLock {
            if let current, current.settings == settings { return current }
            current?.retire()
            let server = WhisperServer(settings)
            current = server
            return server
        }
    }

    public static func stopShared() {
        registryLock.withLock {
            current?.retire()
            current = nil
        }
    }

    private static var currentServer: WhisperServer? {
        registryLock.withLock { current }
    }

    /// The port to use for the `serverPort` setting. The default port is moved up by the user id
    /// (0 to 999), so two people logged in to one Mac each get their own server rather than
    /// sending audio to the other's. Any other port is used as set.
    public static func port(forSetting setting: Int, userID: UInt32 = UInt32(getuid())) -> Int {
        setting == WhisperCppConfig().serverPort ? setting + Int(userID % 1000) : setting
    }

    /// The server that replaced this one; nil while this one is in use. Throws when this one was
    /// stopped for good and nothing replaced it.
    private func successor() throws -> WhisperServer? {
        guard lock.withLock({ retired }) else { return nil }
        guard let current = Self.currentServer, current !== self else { throw CancellationError() }
        return current
    }

    private func retire() {
        lock.withLock { retired = true }
        stop()
    }

    // MARK: Lifecycle

    public func ensureRunning() async throws {
        enum Next {
            case wait(Task<Void, Error>)
            case useSuccessor
        }
        let next = lock.withLock { () -> Next in
            if retired { return .useSuccessor }
            // Reuse a start in progress (no process yet) or a server that is up.
            if let startTask, process?.isRunning ?? true { return .wait(startTask) }
            let task = Task { try await self.launch() }
            startTask = task
            return .wait(task)
        }
        guard case let .wait(task) = next else {
            if let successor = try successor() { try await successor.ensureRunning() }
            return
        }
        do {
            try await task.value
        } catch {
            lock.withLock { if startTask == task { startTask = nil } }
            // Replaced while it was starting: use the server that took over.
            if let successor = try? successor() {
                try await successor.ensureRunning()
                return
            }
            throw error
        }
    }

    public func stop() {
        let running = lock.withLock { () -> Process? in
            startTask?.cancel()
            startTask = nil
            defer { process = nil }
            return process
        }
        guard let running else { return }
        if running.isRunning {
            running.terminate()
            // A server stuck in an inference may not act on SIGTERM; it must not keep the port.
            let pid = running.processIdentifier
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                if running.isRunning { kill(pid, SIGKILL) }
            }
        }
        removePidFile(ifItNames: running.processIdentifier)
    }

    public func stopUnresponsive() {
        if let successor = try? successor() {
            successor.stopUnresponsive()
        } else {
            stop()
        }
    }

    /// Removes the pid file, but only when it names `pid`: another server may have written it since.
    private func removePidFile(ifItNames pid: Int32) {
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8),
              Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) == pid else { return }
        try? FileManager.default.removeItem(at: pidFile)
    }

    private func launch() async throws {
        guard FileManager.default.fileExists(atPath: settings.model) else {
            throw TranscriptionError.modelNotFound(settings.model)
        }
        try FileManager.default.createDirectory(at: settings.stateDirectory, withIntermediateDirectories: true)
        await killOrphan()
        try await waitForFreePort()
        // Stopped or replaced meanwhile: start nothing.
        try Task.checkCancellation()

        _ = FileManager.default.createFile(atPath: logFile.path, contents: nil)
        let log = try FileHandle(forWritingTo: logFile)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: settings.binary)
        process.arguments = [
            "-m", settings.model,
            "--host", "127.0.0.1",
            "--port", String(settings.port),
            "-t", String(settings.threads),
            "-l", settings.language,
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = log
        process.standardError = log
        try process.run()
        let pid = process.processIdentifier
        _ = Self.registryLock.withLock { Self.launchedPids.insert(pid) }
        // Retired while starting: this process is not wanted.
        let wanted = lock.withLock { () -> Bool in
            guard !retired else { return false }
            self.process = process
            return true
        }
        guard wanted else {
            process.terminate()
            throw CancellationError()
        }
        try? Data(String(pid).utf8).write(to: pidFile)

        // Loading a model takes a few seconds; the first run on a Mac also compiles Metal kernels,
        // and the first run with a Core ML encoder has macOS prepare it for the Neural Engine,
        // which can take minutes for the large model.
        let limit = CoreMLEncoder.isInstalled(forModel: settings.model) ? 900 : 120
        let started = Date()
        let deadline = started.addingTimeInterval(TimeInterval(limit))
        while Date() < deadline {
            if Task.isCancelled {
                process.terminate()
                throw CancellationError()
            }
            guard process.isRunning else { throw WhisperServerError.exited(log: logTail()) }
            // The port was free before this process started, so an answer while it runs is its own.
            if await isHealthy(), process.isRunning {
                if settings.warmUp { warmUp() }
                return
            }
            // Often at first, so a dictation waiting for the server starts as soon as it is up;
            // less often once it is clearly a long wait (Core ML preparing the Neural Engine).
            let pause: UInt64 = Date().timeIntervalSince(started) < 10 ? 50_000_000 : 250_000_000
            try? await Task.sleep(nanoseconds: pause)
        }
        process.terminate()
        throw WhisperServerError.timedOut(seconds: limit)
    }

    private func isHealthy() async -> Bool {
        var request = URLRequest(url: ownBaseURL)
        request.timeoutInterval = 1
        guard let (_, response) = try? await client.send(request) else { return false }
        return response.statusCode == 200
    }

    /// A server left behind by a crash would hold the port. Stop it if the pid file names one.
    private func killOrphan() async {
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0 else { return }
        // A process this app started belongs to the server that started it.
        guard !Self.registryLock.withLock({ Self.launchedPids.contains(pid) }) else { return }
        try? FileManager.default.removeItem(at: pidFile)
        // Only kill it if that pid is still a whisper-server, not some unrelated process that reused the number.
        guard let result = try? await ProcessRunner.run("/bin/ps", arguments: ["-p", String(pid), "-o", "comm="]),
              result.stdout.contains("whisper-server") else { return }
        kill(pid, SIGTERM)
        for _ in 0..<20 where kill(pid, 0) == 0 {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
    }

    /// Waits up to three seconds for the port to be free: a server stopped a moment ago may still be
    /// letting go of it (`stop` kills it outright after two). Anything still listening after that
    /// is another program.
    private func waitForFreePort() async throws {
        for _ in 0..<60 {
            if !Self.somethingListens(onPort: settings.port) { return }
            try Task.checkCancellation()
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        throw WhisperServerError.portInUse(settings.port)
    }

    /// Whether a program listens on this port of 127.0.0.1: a connection there is accepted, or
    /// neither accepted nor refused within half a second (a busy program that is not accepting).
    static func somethingListens(onPort port: Int) -> Bool {
        guard let port = UInt16(exactly: port) else { return false }
        #if canImport(Glibc)
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #endif
        guard fd >= 0 else { return false }
        defer { close(fd) }
        // Non-blocking, so a program that never accepts cannot hold this up.
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        var address = sockaddr_in()
        #if canImport(Darwin)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: UInt32(0x7F00_0001).bigEndian)
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result == 0 { return true }
        guard errno == EINPROGRESS else { return false }
        var waiting = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        guard poll(&waiting, 1, 500) == 1 else { return true }
        var failure: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &failure, &length) == 0 else { return false }
        return failure == 0
    }

    /// One second of silence through the server, answer ignored. The first inference after a
    /// model load sets up buffers and GPU kernels; better now than during the first dictation.
    private func warmUp() {
        var form = MultipartForm()
        form.addField("response_format", "json")
        form.addField("no_language_probabilities", "true")
        form.addFile("file", filename: "warm-up.wav", mimeType: "audio/wav",
                     data: Audio.wav(samples: [Float](repeating: 0, count: Audio.sampleRate)))
        var request = URLRequest(url: ownBaseURL.appendingPathComponent("inference"))
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = form.finalized()
        let client = self.client
        let warmUpRequest = request
        Task.detached(priority: .utility) { _ = try? await client.send(warmUpRequest) }
    }

    func logTail() -> String {
        guard let text = try? String(contentsOf: logFile, encoding: .utf8) else { return "" }
        let lines = text.split(whereSeparator: \.isNewline).suffix(4)
        return lines.joined(separator: " | ")
    }
}

/// Transcribes through a running `whisper-server` (its `/inference` endpoint).
public struct WhisperServerTranscriber: Transcriber {
    public var server: WhisperServing
    public var modelName: String
    public var timeout: TimeInterval
    public var client: HTTPClient

    public init(server: WhisperServing, modelName: String, timeout: TimeInterval = 120,
                client: HTTPClient = URLSessionHTTPClient()) {
        self.server = server
        self.modelName = modelName
        self.timeout = timeout
        self.client = client
    }

    public var name: String { "whisper.cpp (\(modelName), kept loaded)" }

    public func transcribe(wav: Data, language: String?, prompt: String?) async throws -> String {
        try await request(wav: wav, language: language, prompt: prompt).joinedText
    }

    public func transcribeSegments(wav: Data, language: String?, prompt: String?) async throws -> [TimedText] {
        let response = try await request(wav: wav, language: language, prompt: prompt)
        guard let segments = response.segments, !segments.isEmpty else {
            return [TimedText(start: 0, end: response.duration ?? 0, text: response.text)]
        }
        return segments.map { TimedText(start: $0.start, end: $0.end, text: $0.text) }
    }

    struct Response: Decodable {
        struct Segment: Decodable {
            let start: Double
            let end: Double
            let text: String
        }
        let text: String
        let duration: Double?
        let segments: [Segment]?

        /// All the words as one string. The server's `text` puts a line break between segments,
        /// and it can cut a segment inside a word or before a full stop, so that break would become
        /// a stray space. Each segment carries its own leading space where a word starts, so the
        /// segments are joined as they are.
        var joinedText: String {
            guard let segments, !segments.isEmpty else { return text }
            return segments.map(\.text).joined()
        }
    }

    private func request(wav: Data, language: String?, prompt: String?) async throws -> Response {
        do {
            try await server.ensureRunning()
            do {
                return try await send(wav: wav, language: language, prompt: prompt)
            } catch let error as URLError where error.code == .cannotConnectToHost || error.code == .networkConnectionLost {
                // The server died between requests; ensureRunning restarts it.
                try await server.ensureRunning()
                return try await send(wav: wav, language: language, prompt: prompt)
            }
        } catch let error as URLError where error.code == .timedOut {
            // No answer within the time limit: the server is stuck. The next request starts a new one.
            server.stopUnresponsive()
            throw error
        }
    }

    private func send(wav: Data, language: String?, prompt: String?) async throws -> Response {
        var form = MultipartForm()
        form.addField("temperature", "0.0")
        // verbose_json adds per-segment timestamps; plain "text" is still there for dictation.
        form.addField("response_format", "verbose_json")
        // Without this, verbose_json also lists language probabilities, which costs the server a
        // second pass of the encoder on every request.
        form.addField("no_language_probabilities", "true")
        // The server cuts segments every ~60 characters; this keeps each cut between words.
        form.addField("split_on_word", "true")
        if let language { form.addField("language", language) }
        if let prompt, !prompt.isEmpty { form.addField("prompt", prompt) }
        form.addFile("file", filename: "audio.wav", mimeType: "audio/wav", data: wav)

        var request = URLRequest(url: server.baseURL.appendingPathComponent("inference"))
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = form.finalized()

        let data = try await HTTP.send(request, client: client, service: "whisper-server")
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw TranscriptionError.badResponse(String(decoding: data.prefix(200), as: UTF8.self))
        }
        return response
    }
}
