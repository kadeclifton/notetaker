import Foundation

/// Words dictated per day, kept on this Mac only, for the Settings stats and the widget.
public struct UsageStats: Codable, Equatable, Sendable {
    public struct Day: Codable, Equatable, Sendable {
        public var words = 0
        public var dictations = 0
        /// Seconds of talking that produced them.
        public var spoken: Double = 0
    }

    /// "2026-09-24" → that day's totals. Only the last `keepDays` are kept.
    public private(set) var days: [String: Day] = [:]
    public static let keepDays = 90

    public init() {}

    public mutating func record(words: Int, spoken: TimeInterval, on date: Date = Date(), calendar: Calendar = .current) {
        guard words > 0 else { return }
        let key = Self.key(date, calendar)
        var day = days[key] ?? Day()
        day.words += words
        day.dictations += 1
        day.spoken += spoken
        days[key] = day
        let cutoff = Self.key(calendar.date(byAdding: .day, value: -Self.keepDays, to: date) ?? date, calendar)
        days = days.filter { $0.key > cutoff }
    }

    public struct Summary: Equatable, Sendable {
        public var words = 0
        public var dictations = 0
        public var spoken: Double = 0
        /// Minutes it would have taken to type at `wordsPerMinute` (see `TypingSpeed`), minus the
        /// minutes spent talking.
        public func minutesSaved(typingAt wordsPerMinute: Int) -> Double {
            max(0, Double(words) / Double(max(wordsPerMinute, 1)) - spoken / 60)
        }
    }

    /// The last `days` days, today included.
    public func summary(lastDays count: Int, now: Date = Date(), calendar: Calendar = .current) -> Summary {
        var total = Summary()
        for offset in 0..<count {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now), let day = days[Self.key(date, calendar)] else { continue }
            total.words += day.words
            total.dictations += day.dictations
            total.spoken += day.spoken
        }
        return total
    }

    /// Words dictated on each of the last `days` days, oldest first and today last.
    public func wordsPerDay(last days: Int, now: Date = Date(), calendar: Calendar = .current) -> [Int] {
        let today = calendar.startOfDay(for: now)
        return (0..<max(0, days)).reversed().map { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return 0 }
            return self.days[Self.key(date, calendar)]?.words ?? 0
        }
    }

    static func key(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func wordCount(_ text: String) -> Int {
        text.wordCount
    }
}
