import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Glibc)
import Glibc
import MurmurCore

/// HTTP/1.1 to a server on this machine (whisper-server) over a plain blocking socket, on a thread
/// of its own. On Linux, Foundation's URLSession keeps a core busy for as long as it waits for an
/// answer, which takes CPU from the server being timed; this waits in the kernel instead. The Mac
/// app and the benchmark on a Mac use URLSession, which does not.
public struct LocalHTTPClient: HTTPClient {
    public init() {}

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await withCheckedThrowingContinuation { continuation in
            Thread.detachNewThread {
                continuation.resume(with: Result { try Self.exchange(request) })
            }
        }
    }

    static func exchange(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, let host = url.host, host == "127.0.0.1" || host == "localhost" else {
            throw URLError(.unsupportedURL)
        }
        let port = UInt16(url.port ?? 80)
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        guard fd >= 0 else { throw URLError(.cannotConnectToHost) }
        defer { close(fd) }
        var limit = timeval(tv_sec: Int(max(1, request.timeoutInterval)), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: UInt32(0x7F00_0001).bigEndian)
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        // Mapped to the errors URLSession gives, which WhisperServerTranscriber acts on.
        guard connected == 0 else { throw URLError(.cannotConnectToHost) }

        let body = request.httpBody ?? Data()
        var path = url.path.isEmpty ? "/" : url.path
        if let query = url.query { path += "?" + query }
        var head = "\(request.httpMethod ?? "GET") \(path) HTTP/1.1\r\nHost: \(host):\(port)\r\nConnection: close\r\n"
        for (name, value) in request.allHTTPHeaderFields ?? [:]
        where !["host", "connection", "content-length"].contains(name.lowercased()) {
            head += "\(name): \(value)\r\n"
        }
        head += "Content-Length: \(body.count)\r\n\r\n"
        try write(Data(head.utf8) + body, to: fd)

        var received = Data()
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count > 0 {
                received.append(contentsOf: buffer[0..<count])
            } else if count == 0 {
                break
            } else if errno == EINTR {
                continue
            } else if errno == EAGAIN || errno == EWOULDBLOCK {
                throw URLError(.timedOut)
            } else {
                throw URLError(.networkConnectionLost)
            }
        }
        let response = try parse(received)
        guard let http = HTTPURLResponse(url: url, statusCode: response.status, httpVersion: "HTTP/1.1",
                                         headerFields: response.headers) else {
            throw URLError(.badServerResponse)
        }
        return (response.body, http)
    }

    private static func write(_ data: Data, to fd: Int32) throws {
        try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var sent = 0
            while sent < bytes.count {
                let count = Glibc.write(fd, bytes.baseAddress! + sent, bytes.count - sent)
                if count > 0 {
                    sent += count
                } else if count < 0, errno == EINTR {
                    continue
                } else if count < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                    throw URLError(.timedOut)
                } else {
                    throw URLError(.networkConnectionLost)
                }
            }
        }
    }

    /// The status, headers and body of a whole HTTP/1.1 response, with a chunked body put together.
    static func parse(_ data: Data) throws -> (status: Int, headers: [String: String], body: Data) {
        let bytes = [UInt8](data)
        let separator: [UInt8] = [13, 10, 13, 10]
        guard let end = (0..<max(0, bytes.count - 3)).first(where: { bytes[$0..<($0 + 4)].elementsEqual(separator) }) else {
            throw URLError(.badServerResponse)
        }
        let lines = String(decoding: bytes[0..<end], as: UTF8.self).components(separatedBy: "\r\n")
        let statusParts = lines[0].split(separator: " ")
        guard statusParts.count >= 2, statusParts[0].hasPrefix("HTTP/"), let status = Int(statusParts[1]) else {
            throw URLError(.badServerResponse)
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[String(line[..<colon]).trimmingCharacters(in: .whitespaces)] =
                String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        var body = Array(bytes[(end + 4)...])
        let encoding = headers.first { $0.key.lowercased() == "transfer-encoding" }?.value.lowercased()
        if encoding == "chunked" {
            body = try unchunk(body)
        } else if let length = headers.first(where: { $0.key.lowercased() == "content-length" }).flatMap({ Int($0.value) }),
                  length < body.count {
            body = Array(body[0..<length])
        }
        return (status, headers, Data(body))
    }

    private static func unchunk(_ bytes: [UInt8]) throws -> [UInt8] {
        var output: [UInt8] = []
        var index = 0
        while index < bytes.count {
            guard let lineEnd = (index..<max(index, bytes.count - 1)).first(where: { bytes[$0] == 13 && bytes[$0 + 1] == 10 }),
                  let size = Int(String(decoding: bytes[index..<lineEnd], as: UTF8.self)
                    .split(separator: ";").first?.trimmingCharacters(in: .whitespaces) ?? "", radix: 16) else {
                throw URLError(.badServerResponse)
            }
            if size == 0 { break }
            let start = lineEnd + 2
            guard start + size <= bytes.count else { throw URLError(.badServerResponse) }
            output += bytes[start..<(start + size)]
            index = start + size + 2
        }
        return output
    }
}
#endif
