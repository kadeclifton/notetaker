import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Sends HTTP requests. `URLSessionHTTPClient` is the real one; tests answer from a closure.
public protocol HTTPClient: Sendable {
    /// The whole response. A status other than 2xx is not an error here; callers check it.
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// The response body line by line as it arrives, for streamed replies. Empty lines are skipped.
    func lines(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, Error>)
}

extension HTTPClient {
    /// Waits for the whole body, then hands it out line by line. Used where streaming is not available.
    public func lines(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, Error>) {
        let (data, response) = try await send(request)
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
        return (response, AsyncThrowingStream { continuation in
            for line in lines where !line.isEmpty { continuation.yield(line) }
            continuation.finish()
        })
    }
}

public struct URLSessionHTTPClient: HTTPClient {
    public init() {}

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let box = DataTaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = URLSession.shared.dataTask(with: request) { data, response, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let http = response as? HTTPURLResponse {
                        continuation.resume(returning: (data ?? Data(), http))
                    } else {
                        continuation.resume(throwing: URLError(.badServerResponse))
                    }
                }
                box.start(task)
            }
        } onCancel: {
            box.cancel()
        }
    }
}

/// Holds the data task so the cancellation handler, which can run on another thread at any
/// moment, can cancel it. A cancel that comes before the task exists cancels it when it starts.
private final class DataTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDataTask?
    private var cancelled = false

    func start(_ task: URLSessionDataTask) {
        let cancelled = lock.withLock { () -> Bool in
            self.task = task
            return self.cancelled
        }
        task.resume()
        if cancelled { task.cancel() }
    }

    func cancel() {
        let task = lock.withLock { () -> URLSessionDataTask? in
            cancelled = true
            return self.task
        }
        task?.cancel()
    }
}

#if !canImport(FoundationNetworking)
extension URLSessionHTTPClient {
    public func lines(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, Error>) {
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (http, AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await line in bytes.lines { continuation.yield(line) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        })
    }
}
#endif

public struct APIError: Error, CustomStringConvertible, Equatable {
    public var service: String
    public var status: Int
    public var message: String

    public var description: String {
        let hint: String
        switch status {
        case 401, 403: hint = " (check the API key in .env)"
        case 429: hint = " (rate limited)"
        default: hint = ""
        }
        return "\(service) returned HTTP \(status)\(hint): \(message)"
    }
}

enum HTTP {
    /// Sends the request and streams the body's lines, throwing `APIError` for non-2xx responses.
    static func lines(_ request: URLRequest, client: HTTPClient, service: String) async throws -> AsyncThrowingStream<String, Error> {
        let (response, lines) = try await client.lines(request)
        guard (200..<300).contains(response.statusCode) else {
            var body = ""
            for try await line in lines { body += line + "\n" }
            throw APIError(service: service, status: response.statusCode, message: errorMessage(from: Data(body.utf8)))
        }
        return lines
    }

    /// Sends the request and returns the body, throwing `APIError` for non-2xx responses.
    static func send(_ request: URLRequest, client: HTTPClient, service: String) async throws -> Data {
        let (data, response) = try await client.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw APIError(service: service, status: response.statusCode, message: errorMessage(from: data))
        }
        return data
    }

    /// Pulls `error.message` (OpenAI, Groq, Anthropic) out of an error body, or falls back to the raw text.
    static func errorMessage(from data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = object["error"] as? [String: Any], let message = error["message"] as? String {
                return message
            }
            if let message = object["error"] as? String { return message }
            if let message = object["message"] as? String { return message }
        }
        let text = String(decoding: data.prefix(300), as: UTF8.self)
        return text.isEmpty ? "no details" : text
    }
}

/// multipart/form-data body builder.
struct MultipartForm {
    let boundary = "murmur-\(UUID().uuidString)"
    private(set) var body = Data()

    var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    mutating func addField(_ name: String, _ value: String) {
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
        body.append(Data("\(value)\r\n".utf8))
    }

    mutating func addFile(_ name: String, filename: String, mimeType: String, data: Data) {
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n".utf8))
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n".utf8))
    }

    func finalized() -> Data {
        var data = body
        data.append(Data("--\(boundary)--\r\n".utf8))
        return data
    }
}
