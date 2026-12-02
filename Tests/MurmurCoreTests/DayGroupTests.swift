import XCTest
@testable import MurmurCore

final class DayGroupTests: XCTestCase {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    func date(_ text: String) -> Date {
        let formatter = ISO8601DateFormatter()
        return formatter.date(from: text + "T12:00:00Z")!
    }

    func testGroups() {
        let now = date("2026-11-02")
        XCTAssertEqual(DayGroup.of(date("2026-11-02"), now: now, calendar: calendar), .today)
        XCTAssertEqual(DayGroup.of(date("2026-11-01"), now: now, calendar: calendar), .yesterday)
        XCTAssertEqual(DayGroup.of(date("2026-10-27"), now: now, calendar: calendar), .previous7Days)
        XCTAssertEqual(DayGroup.of(date("2026-10-10"), now: now, calendar: calendar), .previous30Days)
        let september = DayGroup.of(date("2026-09-15"), now: now, calendar: calendar)
        XCTAssertEqual(september.title(calendar: calendar, now: now), "September")
        let lastYear = DayGroup.of(date("2025-12-31"), now: now, calendar: calendar)
        XCTAssertEqual(lastYear.title(calendar: calendar, now: now), "December 2025")
        XCTAssertEqual(DayGroup.of(date("2026-11-03"), now: now, calendar: calendar), .today, "a clock running ahead is still today")
    }

    func testGroupKeepsOrderNewestGroupFirst() {
        let now = date("2026-11-02")
        let dates = ["2026-09-15", "2026-11-02", "2026-11-01", "2026-11-02", "2025-12-31"].map(date)
        let groups = DayGroup.group(Array(dates.enumerated()), now: now, calendar: calendar) { $0.element }
        XCTAssertEqual(groups.map { $0.group.title(calendar: calendar, now: now) }, ["Today", "Yesterday", "September", "December 2025"])
        XCTAssertEqual(groups[0].items.map(\.offset), [1, 3])
    }
}
