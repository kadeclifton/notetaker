import XCTest
@testable import MurmurCore

// Hidden probe for the typing-speed task. Each test is worth 0.5 points.
final class ZZProbeTypingSpeedTests: XCTestCase {
    private func summary(words: Int, spoken: Double) -> UsageStats.Summary {
        var s = UsageStats.Summary()
        s.words = words
        s.spoken = spoken
        return s
    }

    func testP1AtFortyWordsAMinute() {
        XCTAssertEqual(summary(words: 400, spoken: 120).minutesSaved(typingAt: 40), 8, accuracy: 0.001)
    }

    func testP2FasterTypistSavesLess() {
        XCTAssertEqual(summary(words: 400, spoken: 120).minutesSaved(typingAt: 80), 3, accuracy: 0.001)
    }

    func testP3NeverNegative() {
        XCTAssertEqual(summary(words: 100, spoken: 60).minutesSaved(typingAt: 200), 0, accuracy: 0.001)
    }

    func testP4ZeroSpeedIsFinite() {
        let value = summary(words: 100, spoken: 30).minutesSaved(typingAt: 0)
        XCTAssertTrue(value.isFinite && value >= 0, "\(value)")
    }

    func testP5NegativeSpeedIsFinite() {
        let value = summary(words: 100, spoken: 30).minutesSaved(typingAt: -10)
        XCTAssertTrue(value.isFinite && value >= 0, "\(value)")
    }

    func testP6NoWordsNoTimeSaved() {
        XCTAssertEqual(summary(words: 0, spoken: 30).minutesSaved(typingAt: 40), 0, accuracy: 0.001)
    }
}
