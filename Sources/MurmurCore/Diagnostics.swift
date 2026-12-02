import Foundation

/// What "Copy Diagnostics" puts on the clipboard: settings and state, never anything dictated.
public struct Diagnostics: Sendable {
    public private(set) var lines: [(String, String)] = []

    public init() {}

    /// Adds a line. An empty or missing value shows as "—"; the home folder is written as "~".
    public mutating func add(_ label: String, _ value: String?) {
        let text = value.flatMap { $0.isEmpty ? nil : $0 } ?? "—"
        lines.append((label, AppPaths.redactingHome(text)))
    }

    public var text: String {
        let width = lines.map(\.0.count).max() ?? 0
        return "Murmur diagnostics\n" + lines.map { label, value in
            label + ":" + String(repeating: " ", count: width - label.count + 1) + value
        }.joined(separator: "\n") + "\n"
    }
}
