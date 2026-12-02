import Foundation

extension StringProtocol {
    /// The number of words, counted as runs of characters between whitespace and line breaks.
    var wordCount: Int {
        split(whereSeparator: { $0.isWhitespace }).count
    }
}
