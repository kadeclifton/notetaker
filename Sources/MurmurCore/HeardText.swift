import Foundation

/// How loud a clip is, to tell whether anybody spoke in it.
public struct AudioLevels: Sendable, Equatable {
    /// RMS of the loudest 50 ms.
    public var loudest: Float
    /// RMS of the background (see `Audio.noiseFloor`).
    public var floor: Float

    public init(loudest: Float, floor: Float) {
        self.loudest = loudest
        self.floor = floor
    }

    public init(_ samples: [Float]) {
        self.init(loudest: Audio.loudest(samples), floor: Audio.noiseFloor(samples))
    }

    /// Nothing in the clip is loud (under about -40 dBFS) and nothing stands out from its own
    /// background by 10 dB or more. Whatever a speech engine made of such a clip, nobody said it.
    /// Quiet speech still stands out from the room around it, so it does not count.
    public var heardNothing: Bool {
        loudest < MeetingNoise.quiet && loudest < floor * 3.16
    }
}

extension TranscriptFilter {
    /// `clean`, plus the checks that need to know what was sent:
    /// - a phrase Whisper repeats in a loop is kept once (`collapsingRepeats`);
    /// - text that only repeats the prompt is dropped (Whisper echoes it back when it hears little);
    /// - polite filler ("Thank you.", "Bye.") is dropped when `levels` says nobody spoke.
    ///
    /// `prompts` are the prompt sent and its parts (the vocabulary, the words carried over).
    public static func clean(_ text: String, levels: AudioLevels?, prompts: [String]) -> String {
        let cleaned = collapsingRepeats(clean(text))
        guard !cleaned.isEmpty else { return "" }
        let quiet = levels?.heardNothing ?? false
        if isEcho(cleaned, of: prompts, quiet: quiet) { return "" }
        if quiet, MeetingNoise.isOnlyFiller(cleaned) { return "" }
        return cleaned
    }

    /// Text that is one of the prompts, word for word. A prompt of one or two words ("Murmur.")
    /// could just as well have been said, so it only counts when the clip was quiet.
    static func isEcho(_ text: String, of prompts: [String], quiet: Bool) -> Bool {
        let heard = words(text)
        guard !heard.isEmpty else { return false }
        return prompts.contains { prompt in
            let sent = words(prompt)
            return sent == heard && (sent.count >= 3 || quiet)
        }
    }

    /// A phrase repeated three times or more in a row is Whisper looping, not speech: it is kept
    /// once. A single word needs four in a row, since people do say "no, no, no". Words are
    /// compared without case or punctuation; the first copy is kept as written.
    public static func collapsingRepeats(_ text: String) -> String {
        var tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count >= 4 else { return text }
        var keys = tokens.map(key)
        var changed = false
        var index = 0
        while index < tokens.count {
            var collapsed = false
            let longest = min(20, (tokens.count - index) / 3)
            for length in stride(from: longest, through: 1, by: -1) {
                let needed = length == 1 ? 4 : 3
                var copies = 1
                while index + (copies + 1) * length <= tokens.count,
                      keys[(index + copies * length)..<(index + (copies + 1) * length)] == keys[index..<(index + length)] {
                    copies += 1
                }
                guard copies >= needed else { continue }
                tokens.removeSubrange((index + length)..<(index + copies * length))
                keys.removeSubrange((index + length)..<(index + copies * length))
                changed = true
                collapsed = true
                break
            }
            // After a collapse, look again from the same word: a longer loop may now show.
            if !collapsed { index += 1 }
        }
        return changed ? tokens.joined(separator: " ") : text
    }

    /// A word without case or punctuation: "Store." and "store" match. Pure punctuation stays as is.
    private static func key(_ token: String) -> String {
        let letters = token.lowercased().filter { $0.isLetter || $0.isNumber }
        return letters.isEmpty ? token : letters
    }

    /// The words of `text` without case or punctuation.
    static func words(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).map(String.init)
    }
}

/// The prompt for the next piece of a long recording: the vocabulary, then the last words heard.
/// Whisper then carries on the sentence in the same style and spells names the same way.
/// Corrections are applied to those words first, so a spelling that was fixed is the one passed on.
///
/// Meeting notes can keep one per speaker: read `prompt` when a piece of that speaker starts, and
/// `add` what the piece heard.
public struct PromptContext: Sendable, Equatable {
    /// The vocabulary prompt, e.g. "Kubernetes, Murmur.".
    public var vocabulary: String?
    public var corrections: [Correction]
    /// How many of the last words are carried over.
    public var maxWords: Int
    public private(set) var recentWords: [String] = []

    public init(vocabulary: String?, corrections: [Correction] = [], maxWords: Int = 30) {
        self.vocabulary = vocabulary
        self.corrections = corrections
        self.maxWords = maxWords
    }

    /// Takes in what the latest piece heard.
    public mutating func add(_ text: String) {
        let corrected = Corrections.apply(corrections, to: text)
        recentWords += corrected.split(whereSeparator: \.isWhitespace).map(String.init)
        if recentWords.count > maxWords { recentWords.removeFirst(recentWords.count - maxWords) }
    }

    /// Takes in what the latest piece heard, as timed segments (meeting notes).
    public mutating func add(_ segments: [TimedText]) {
        add(segments.map { TranscriptFilter.clean($0.text) }.filter { !$0.isEmpty }.joined(separator: " "))
    }

    /// The words carried over, or "" before the first piece.
    public var recentText: String { recentWords.joined(separator: " ") }

    /// The vocabulary, then the words carried over; nil when there is neither.
    public var prompt: String? {
        let parts = [vocabulary ?? "", recentText]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// The prompt and its parts, for `TranscriptFilter.clean(_:levels:prompts:)`.
    public var promptParts: [String] {
        [prompt, vocabulary, recentText].compactMap { $0 }.filter { !$0.isEmpty }
    }
}
