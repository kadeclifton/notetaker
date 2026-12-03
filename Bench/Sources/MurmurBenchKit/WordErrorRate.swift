import Foundation

/// The edits that turn a reference transcript into what the engine heard: words swapped, missed
/// and added. Counts add up across clips, so a total is weighted by each clip's length.
public struct ErrorCounts: Codable, Equatable, Sendable {
    public var substitutions = 0
    public var deletions = 0
    public var insertions = 0
    /// Words in the reference.
    public var referenceWords = 0

    public init(substitutions: Int = 0, deletions: Int = 0, insertions: Int = 0, referenceWords: Int = 0) {
        self.substitutions = substitutions
        self.deletions = deletions
        self.insertions = insertions
        self.referenceWords = referenceWords
    }

    public var errors: Int { substitutions + deletions + insertions }

    /// Errors per reference word; nil without a reference. Can exceed 1 when the engine adds words.
    public var rate: Double? {
        referenceWords > 0 ? Double(errors) / Double(referenceWords) : nil
    }

    public static func + (lhs: ErrorCounts, rhs: ErrorCounts) -> ErrorCounts {
        ErrorCounts(substitutions: lhs.substitutions + rhs.substitutions, deletions: lhs.deletions + rhs.deletions,
                    insertions: lhs.insertions + rhs.insertions, referenceWords: lhs.referenceWords + rhs.referenceWords)
    }
}

public enum WordErrorRate {
    /// The fewest substitutions, deletions and insertions that turn `reference` into `hypothesis`
    /// (Levenshtein distance over words). Among equally short alignments, substitutions are counted
    /// before deletions and insertions.
    public static func counts(reference: [String], hypothesis: [String]) -> ErrorCounts {
        let n = reference.count
        let m = hypothesis.count
        if n == 0 || m == 0 { return ErrorCounts(deletions: n, insertions: m, referenceWords: n) }
        let width = m + 1
        var cost = [Int](repeating: 0, count: (n + 1) * width)
        for i in 0...n { cost[i * width] = i }
        for j in 0...m { cost[j] = j }
        for i in 1...n {
            for j in 1...m {
                let diagonal = cost[(i - 1) * width + j - 1] + (reference[i - 1] == hypothesis[j - 1] ? 0 : 1)
                let up = cost[(i - 1) * width + j] + 1
                let left = cost[i * width + j - 1] + 1
                cost[i * width + j] = min(diagonal, up, left)
            }
        }
        var counts = ErrorCounts(referenceWords: n)
        var i = n
        var j = m
        while i > 0 || j > 0 {
            let here = cost[i * width + j]
            if i > 0, j > 0, reference[i - 1] == hypothesis[j - 1], here == cost[(i - 1) * width + j - 1] {
                i -= 1
                j -= 1
            } else if i > 0, j > 0, here == cost[(i - 1) * width + j - 1] + 1 {
                counts.substitutions += 1
                i -= 1
                j -= 1
            } else if i > 0, here == cost[(i - 1) * width + j] + 1 {
                counts.deletions += 1
                i -= 1
            } else {
                counts.insertions += 1
                j -= 1
            }
        }
        return counts
    }

    /// Word error counts after normalizing both sides (see `TextNormalizer.words`).
    public static func normalized(reference: String, hypothesis: String) -> ErrorCounts {
        counts(reference: TextNormalizer.words(reference), hypothesis: TextNormalizer.words(hypothesis))
    }

    /// Word error counts with case and punctuation kept (see `TextNormalizer.formattedTokens`).
    public static func formatted(reference: String, hypothesis: String) -> ErrorCounts {
        counts(reference: TextNormalizer.formattedTokens(reference), hypothesis: TextNormalizer.formattedTokens(hypothesis))
    }
}

/// How many times the vocabulary's names were heard and spelled right.
public enum TermRecall {
    /// For each term, the times it appears in the reference, and how many of those the hypothesis
    /// has too (at most as many as the reference). Matching is on normalized words, and a name with
    /// "'s" ("Leighton's") counts as the name.
    public static func score(terms: [String], reference: String, hypothesis: String) -> (found: Int, total: Int) {
        let referenceWords = TextNormalizer.words(reference)
        let hypothesisWords = TextNormalizer.words(hypothesis)
        var found = 0
        var total = 0
        for term in terms {
            let phrase = TextNormalizer.words(term)
            let expected = occurrences(of: phrase, in: referenceWords)
            total += expected
            found += min(expected, occurrences(of: phrase, in: hypothesisWords))
        }
        return (found, total)
    }

    static func occurrences(of phrase: [String], in words: [String]) -> Int {
        guard !phrase.isEmpty, words.count >= phrase.count else { return 0 }
        var count = 0
        for start in 0...(words.count - phrase.count) {
            let matches = phrase.indices.allSatisfy { index in
                let word = words[start + index]
                let name = phrase[index]
                return word == name || (index == phrase.count - 1 && word == name + "'s")
            }
            if matches { count += 1 }
        }
        return count
    }
}
