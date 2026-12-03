import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import MurmurBenchKit

final class ScoringTests: XCTestCase {
    func testNormalizerStripsCaseAndPunctuation() {
        XCTAssertEqual(TextNormalizer.words("Mr. Quilter's work, isn\u{2019}t it?"), ["mister", "quilter's", "work", "isn't", "it"])
        XCTAssertEqual(TextNormalizer.words("MISTER QUILTER'S WORK ISN'T IT"), ["mister", "quilter's", "work", "isn't", "it"])
        XCTAssertEqual(TextNormalizer.words("A well-known \"quote\" -- and 'that' (too)."),
                       ["a", "well", "known", "quote", "and", "that", "too"])
        XCTAssertEqual(TextNormalizer.words("  "), [])
    }

    func testNormalizerWritesNumbersAsWords() {
        XCTAssertEqual(TextNormalizer.words("I paid $20 for 3 books on the 21st."),
                       ["i", "paid", "twenty", "dollars", "for", "three", "books", "on", "the", "twenty", "first"])
        XCTAssertEqual(TextNormalizer.words("1,250.5 and 50% at 3:30"),
                       "one thousand two hundred fifty point five and fifty percent at three thirty".split(separator: " ").map(String.init))
        XCTAssertEqual(TextNormalizer.words("In 1990."), ["in", "one", "thousand", "nine", "hundred", "ninety"])
    }

    func testSpellingNumbers() {
        XCTAssertEqual(TextNormalizer.spellNumber(0), "zero")
        XCTAssertEqual(TextNormalizer.spellNumber(13), "thirteen")
        XCTAssertEqual(TextNormalizer.spellNumber(40), "forty")
        XCTAssertEqual(TextNormalizer.spellNumber(99), "ninety nine")
        XCTAssertEqual(TextNormalizer.spellNumber(100), "one hundred")
        XCTAssertEqual(TextNormalizer.spellNumber(2_000_017), "two million seventeen")
        XCTAssertEqual(TextNormalizer.spellOrdinal(1), "first")
        XCTAssertEqual(TextNormalizer.spellOrdinal(12), "twelfth")
        XCTAssertEqual(TextNormalizer.spellOrdinal(20), "twentieth")
        XCTAssertEqual(TextNormalizer.spellOrdinal(103), "one hundred third")
        XCTAssertEqual(TextNormalizer.spellNumber(text: "12345678901234567"),
                       "one two three four five six seven eight nine zero one two three four five six seven")
    }

    func testFormattedTokensKeepCaseAndPunctuation() {
        XCTAssertEqual(TextNormalizer.formattedTokens(" Hello,  world.\n It\u{2019}s"), ["Hello,", "world.", "It's"])
    }

    func testWordErrorCounts() {
        let words = { (text: String) in text.split(separator: " ").map(String.init) }
        XCTAssertEqual(WordErrorRate.counts(reference: words("a b c d"), hypothesis: words("a b c d")),
                       ErrorCounts(referenceWords: 4))
        let counts = WordErrorRate.counts(reference: words("a b c d"), hypothesis: words("a x c"))
        XCTAssertEqual(counts, ErrorCounts(substitutions: 1, deletions: 1, referenceWords: 4))
        XCTAssertEqual(counts.rate, 0.5)
        XCTAssertEqual(WordErrorRate.counts(reference: words("a b"), hypothesis: words("a b c d")),
                       ErrorCounts(insertions: 2, referenceWords: 2))
        XCTAssertEqual(WordErrorRate.counts(reference: words("a b"), hypothesis: []), ErrorCounts(deletions: 2, referenceWords: 2))
        let noReference = WordErrorRate.counts(reference: [], hypothesis: words("thank you"))
        XCTAssertEqual(noReference.insertions, 2)
        XCTAssertNil(noReference.rate)
        XCTAssertEqual((counts + ErrorCounts(insertions: 1, referenceWords: 4)).rate, 3.0 / 8.0)
    }

    func testNormalizedAndFormattedRates() {
        XCTAssertEqual(WordErrorRate.normalized(reference: "MISTER QUILTER IS THE APOSTLE OF THE MIDDLE CLASSES",
                                                hypothesis: "Mr. Quilter is the apostle of the middle classes.").errors, 0)
        XCTAssertEqual(WordErrorRate.formatted(reference: "Mister Quilter is here.", hypothesis: "mister Quilter is here").errors, 2)
    }

    func testNamesAreCountedOnlyWhenSpelledRight() {
        let terms = ["Quilter", "Birket Foster", "Leighton"]
        let reference = "MISTER QUILTER SAID BIRKET FOSTER'S LANDSCAPES AND SIR FREDERICK LEIGHTON'S WORK AND QUILTER AGAIN"
        let hypothesis = "Mr. Quilter said Burket Foster's landscapes and Sir Frederick Leighton's work."
        let score = TermRecall.score(terms: terms, reference: reference, hypothesis: hypothesis)
        XCTAssertEqual(score.total, 4)
        XCTAssertEqual(score.found, 2, "one Quilter of two, no Birket Foster, Leighton's counts")
        XCTAssertEqual(TermRecall.score(terms: [], reference: reference, hypothesis: hypothesis).total, 0)
    }

    func testPercentiles() {
        XCTAssertNil(Statistics.percentile([], 0.5))
        XCTAssertEqual(Statistics.percentile([3, 1, 2], 0.5), 2)
        XCTAssertEqual(Statistics.percentile([1, 2, 3, 4], 0.5), 2.5)
        XCTAssertEqual(Statistics.percentile([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11], 0.9), 10)
        XCTAssertEqual(Statistics.mean([1, 2, 6]), 3)
    }
}

#if canImport(Glibc)
final class LocalHTTPClientTests: XCTestCase {
    func testParsesPlainAndChunkedResponses() throws {
        let plain = try LocalHTTPClient.parse(Data("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 11\r\n\r\n{\"text\":\"\"}".utf8))
        XCTAssertEqual(plain.status, 200)
        XCTAssertEqual(plain.headers["Content-Type"], "application/json")
        XCTAssertEqual(String(decoding: plain.body, as: UTF8.self), "{\"text\":\"\"}")
        let chunked = try LocalHTTPClient.parse(Data("HTTP/1.1 500 Internal Server Error\r\nTransfer-Encoding: chunked\r\n\r\n4\r\nWiki\r\n5;x=1\r\npedia\r\n0\r\n\r\n".utf8))
        XCTAssertEqual(chunked.status, 500)
        XCTAssertEqual(String(decoding: chunked.body, as: UTF8.self), "Wikipedia")
        XCTAssertThrowsError(try LocalHTTPClient.parse(Data("garbage".utf8)))
    }

    func testRefusedConnectionIsReportedAsURLSessionWould() async {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:1/inference")!)
        request.httpMethod = "POST"
        do {
            _ = try await LocalHTTPClient().send(request)
            XCTFail("nothing listens on port 1")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .cannotConnectToHost)
        } catch {
            XCTFail("\(error)")
        }
    }
}
#endif
