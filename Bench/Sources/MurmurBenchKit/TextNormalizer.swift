import Foundation

/// Turns a transcript into the words that word error rate compares. Two transcripts that differ
/// only in case, punctuation or how a number is written ("20" or "twenty") give the same words.
public enum TextNormalizer {
    /// Lowercase words with punctuation stripped and numbers written as words. Apostrophes inside a
    /// word stay ("don't"), hyphens split words ("well-known" is "well known"), and the titles Whisper
    /// abbreviates are spelled out the way LibriSpeech writes them ("Mr." is "mister").
    public static func words(_ text: String) -> [String] {
        var text = straightenQuotes(text).lowercased()
        text = replaceMatches(of: currency, in: text) { "\($0[1]) dollars" }
        text = replaceMatches(of: percent, in: text) { "\($0[1]) percent" }
        text = replaceMatches(of: ordinal, in: text) { groups in
            Int(groups[1]).map(spellOrdinal) ?? groups[0]
        }
        text = replaceMatches(of: number, in: text) { spellNumber(text: $0[0]) }
        var words: [String] = []
        for token in text.split(whereSeparator: { $0.isWhitespace }) {
            // "Mr." keeps its period until here so that "mr" can be told from a sentence's end.
            let bare = token.hasSuffix(".") ? String(token.dropLast()) : String(token)
            if let title = titles[bare] {
                words.append(title)
                continue
            }
            let cleaned = String(token.map { $0.isLetter || $0.isNumber || $0 == "'" ? $0 : " " })
            for piece in cleaned.split(separator: " ") {
                let word = piece.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
                if !word.isEmpty { words.append(word) }
            }
        }
        return words
    }

    /// Tokens for the formatted word error rate: split at whitespace, case and punctuation kept, so
    /// "Hello," and "hello." count as different words. Only curly quotes are made straight.
    public static func formattedTokens(_ text: String) -> [String] {
        straightenQuotes(text).split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    static func straightenQuotes(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "\u{201C}", with: "\"")
            .replacingOccurrences(of: "\u{201D}", with: "\"")
    }

    static let titles = ["mr": "mister", "mrs": "missus", "dr": "doctor", "st": "saint"]

    private static let currency = try! NSRegularExpression(pattern: #"\$\s?(\d[\d,]*(?:\.\d+)?)"#)
    private static let percent = try! NSRegularExpression(pattern: #"(\d[\d,]*(?:\.\d+)?)\s?%"#)
    private static let ordinal = try! NSRegularExpression(pattern: #"\b(\d+)(?:st|nd|rd|th)\b"#)
    private static let number = try! NSRegularExpression(pattern: #"\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+(?:\.\d+)?"#)

    /// Replaces every match of `regex` with what `replacement` makes of its capture groups (group 0
    /// is the whole match).
    static func replaceMatches(of regex: NSRegularExpression, in text: String,
                               with replacement: ([String]) -> String) -> String {
        let source = text as NSString
        var result = ""
        var last = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            result += source.substring(with: NSRange(location: last, length: match.range.location - last))
            let groups = (0..<match.numberOfRanges).map { index -> String in
                let range = match.range(at: index)
                return range.location == NSNotFound ? "" : source.substring(with: range)
            }
            result += " " + replacement(groups) + " "
            last = match.range.location + match.range.length
        }
        result += source.substring(from: last)
        return result
    }

    /// "1,250.5" as "one thousand two hundred fifty point five".
    static func spellNumber(text: String) -> String {
        let parts = text.replacingOccurrences(of: ",", with: "").split(separator: ".", maxSplits: 1)
        guard let whole = parts.first else { return text }
        var words: String
        if whole.count <= 15, let value = Int(whole) {
            words = spellNumber(value)
        } else {
            // Too long to be a quantity: read it digit by digit, like a phone number.
            words = whole.compactMap { $0.wholeNumberValue.map(spellNumber) }.joined(separator: " ")
        }
        if parts.count == 2 {
            words += " point " + parts[1].compactMap { $0.wholeNumberValue.map(spellNumber) }.joined(separator: " ")
        }
        return words
    }

    private static let ones = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                               "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
                               "eighteen", "nineteen"]
    private static let tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
    private static let scales = [(1_000_000_000_000, "trillion"), (1_000_000_000, "billion"), (1_000_000, "million"),
                                 (1_000, "thousand")]

    /// A whole number in words, American style without "and": 120 is "one hundred twenty".
    public static func spellNumber(_ value: Int) -> String {
        if value < 0 { return "minus " + spellNumber(-value) }
        if value < 20 { return ones[value] }
        if value < 100 {
            return tens[value / 10] + (value % 10 == 0 ? "" : " " + ones[value % 10])
        }
        if value < 1000 {
            return ones[value / 100] + " hundred" + (value % 100 == 0 ? "" : " " + spellNumber(value % 100))
        }
        for (scale, name) in scales where value >= scale {
            let rest = value % scale
            return spellNumber(value / scale) + " " + name + (rest == 0 ? "" : " " + spellNumber(rest))
        }
        return String(value)
    }

    private static let irregularOrdinals = ["one": "first", "two": "second", "three": "third", "five": "fifth",
                                            "eight": "eighth", "nine": "ninth", "twelve": "twelfth"]

    /// 21 as "twenty first".
    public static func spellOrdinal(_ value: Int) -> String {
        var words = spellNumber(value).split(separator: " ").map(String.init)
        guard let last = words.popLast() else { return "" }
        let ordinal: String
        if let irregular = irregularOrdinals[last] {
            ordinal = irregular
        } else if last.hasSuffix("y") {
            ordinal = String(last.dropLast()) + "ieth"
        } else {
            ordinal = last + "th"
        }
        return (words + [ordinal]).joined(separator: " ")
    }
}
