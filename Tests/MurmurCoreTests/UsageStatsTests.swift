import XCTest
@testable import MurmurCore

final class UsageStatsTests: XCTestCase {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    func testStats() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        var stats = UsageStats()
        stats.record(words: 400, spoken: 120, on: now, calendar: calendar)
        stats.record(words: 0, spoken: 5, on: now, calendar: calendar)
        stats.record(words: 100, spoken: 30, on: now.addingTimeInterval(-3 * 86400), calendar: calendar)
        stats.record(words: 50, spoken: 10, on: now.addingTimeInterval(-10 * 86400), calendar: calendar)
        let week = stats.summary(lastDays: 7, now: now, calendar: calendar)
        XCTAssertEqual(week.words, 500)
        XCTAssertEqual(week.dictations, 2)
        XCTAssertEqual(week.minutesSaved(typingAt: 40), 500.0 / 40 - 150.0 / 60, accuracy: 0.001)
        XCTAssertEqual(week.minutesSaved(typingAt: 100), 500.0 / 100 - 150.0 / 60, accuracy: 0.001,
                       "a faster typist saves less")
        XCTAssertEqual(week.minutesSaved(typingAt: 400), 0, "never negative")
        XCTAssertEqual(stats.summary(lastDays: 30, now: now, calendar: calendar).words, 550)
        stats.record(words: 1, spoken: 1, on: now.addingTimeInterval(95 * 86400), calendar: calendar)
        XCTAssertEqual(stats.days.count, 1, "older than 90 days is dropped")
        XCTAssertEqual(UsageStats.wordCount("Hi Sam,\nthanks  for it"), 5)
    }

    func testWordsPerDayOldestFirst() {
        let now = Date(timeIntervalSince1970: 1_790_000_000) // 2026-09-21 14:13 UTC
        var stats = UsageStats()
        stats.record(words: 30, spoken: 10, on: now, calendar: calendar)
        stats.record(words: 12, spoken: 5, on: now.addingTimeInterval(-86400), calendar: calendar)
        stats.record(words: 7, spoken: 5, on: now.addingTimeInterval(-6 * 86400), calendar: calendar)
        stats.record(words: 99, spoken: 5, on: now.addingTimeInterval(-7 * 86400), calendar: calendar)
        XCTAssertEqual(stats.wordsPerDay(last: 7, now: now, calendar: calendar), [7, 0, 0, 0, 0, 12, 30])
        XCTAssertEqual(stats.wordsPerDay(last: 1, now: now, calendar: calendar), [30])
        XCTAssertEqual(stats.wordsPerDay(last: 0, now: now, calendar: calendar), [])
    }

    func testTypingSpeedSetting() throws {
        let suite = "TypingSpeedTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(TypingSpeed.current(in: defaults), TypingSpeed.standard, "40 until it is set")
        defaults.set(72, forKey: TypingSpeed.defaultsKey)
        XCTAssertEqual(TypingSpeed.current(in: defaults), 72)
        defaults.set(5, forKey: TypingSpeed.defaultsKey)
        XCTAssertEqual(TypingSpeed.current(in: defaults), TypingSpeed.range.lowerBound, "kept within range")
        XCTAssertEqual(TypingSpeed.clamped(900), TypingSpeed.range.upperBound)
    }
}
