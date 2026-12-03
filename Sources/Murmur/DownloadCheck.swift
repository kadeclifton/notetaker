#if os(macOS)
import CryptoKit
import Foundation

/// An error that is only its message, shown to the user as it is.
struct MessageError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// What the model and Core ML encoder downloads check before a file is used. These run on
/// URLSession's delegate queue, never on the main thread: hashing a large model takes a second or two.
enum DownloadCheck {
    /// How far along a download is, 0...1. Servers do not always say how big the file is, so
    /// `fallback` (the catalog's size) stands in.
    static func fraction(written: Int64, expected: Int64, fallback: Int64) -> Double {
        let total = expected > 0 ? expected : fallback
        return min(1, Double(written) / Double(max(total, 1)))
    }

    /// Whether progress has moved far enough since `previous` to redraw for: a whole percent, or the
    /// end. URLSession reports every chunk, far more often than a progress bar can show.
    static func isWorthReporting(_ fraction: Double, after previous: Double) -> Bool {
        fraction - previous >= 0.01 || (fraction >= 1 && previous < 1)
    }

    /// Throws unless the finished download is the real file: the server said 200, it is bigger than
    /// `minimumBytes` (anything smaller is an error page), and its SHA-256 matches when one is known.
    static func verify(_ file: URL, response: URLResponse?, minimumBytes: Int64, sha256 expected: String?) throws {
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw MessageError("the server answered HTTP \(http.statusCode)")
        }
        let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64) ?? 0
        guard size > minimumBytes else { throw MessageError("the download was incomplete") }
        guard let expected else { return }
        let actual = try sha256(of: file)
        guard actual == expected.lowercased() else {
            throw MessageError("the download does not match its published checksum (SHA-256 \(actual), expected \(expected))")
        }
    }

    /// The file's SHA-256 as lowercase hex, read a few megabytes at a time.
    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
#endif
