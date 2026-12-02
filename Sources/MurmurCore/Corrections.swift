import Foundation

/// "Always write X as Y": a phrase the speech engine keeps getting wrong, and what to write
/// instead. Vocabulary only hints at a spelling; a correction is applied to every transcript.
public struct Correction: Codable, Equatable, Sendable, Hashable {
    /// What the engine writes, e.g. "cloud code". Matched as whole words, ignoring case.
    public var heard: String
    /// What it should be, e.g. "Claude Code".
    public var write: String

    public init(heard: String, write: String) {
        self.heard = heard
        self.write = write
    }
}

public enum Corrections {
    /// Applies every correction to `text`, longest phrase first so "cloud code" wins over "cloud".
    public static func apply(_ corrections: [Correction], to text: String) -> String {
        var result = text
        let usable = corrections
            .map { Correction(heard: $0.heard.trimmingCharacters(in: .whitespacesAndNewlines), write: $0.write) }
            .filter { !$0.heard.isEmpty && $0.heard != $0.write }
            .sorted { $0.heard.count > $1.heard.count }
        for correction in usable {
            // Whole words only: "cloud" must not touch "cloudy". Spaces inside the phrase match any
            // run of spaces, and the phrase may end before punctuation.
            let words = correction.heard.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }
            let pattern = #"(?<![\p{L}\p{N}])"# + words.joined(separator: #"\s+"#) + #"(?![\p{L}\p{N}])"#
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range,
                                                    withTemplate: NSRegularExpression.escapedTemplate(for: correction.write))
        }
        return result
    }
}
