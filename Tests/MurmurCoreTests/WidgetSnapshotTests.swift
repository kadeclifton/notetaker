import XCTest
@testable import MurmurCore

final class WidgetSnapshotTests: XCTestCase {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    func testTodayAndTheWeek() {
        var stats = UsageStats()
        stats.record(words: 100, spoken: 30, on: at("2026-11-02T09:00:00Z"), calendar: calendar)
        stats.record(words: 20, spoken: 6, on: at("2026-11-02T10:00:00Z"), calendar: calendar)
        stats.record(words: 50, spoken: 10, on: at("2026-10-30T10:00:00Z"), calendar: calendar)
        stats.record(words: 999, spoken: 10, on: at("2026-10-20T10:00:00Z"), calendar: calendar)
        let now = at("2026-11-02T18:00:00Z")
        let snapshot = WidgetSnapshot.make(stats: stats, lastMeeting: nil, meetingStarted: nil, hotkey: "fn", now: now, calendar: calendar)
        XCTAssertEqual(snapshot.wordsToday, 120)
        XCTAssertEqual(snapshot.minutesSavedToday, 120.0 / 40 - 36.0 / 60, accuracy: 0.001, "at the standard speed")
        let faster = WidgetSnapshot.make(stats: stats, lastMeeting: nil, meetingStarted: nil, hotkey: "fn",
                                         typingSpeed: 60, now: now, calendar: calendar)
        XCTAssertEqual(faster.minutesSavedToday, 120.0 / 60 - 36.0 / 60, accuracy: 0.001, "at the person's own speed")
        XCTAssertEqual(snapshot.week.map(\.words), [0, 0, 0, 50, 0, 0, 120])
        XCTAssertEqual(snapshot.week.map(\.words), stats.wordsPerDay(last: 7, now: now, calendar: calendar))
        XCTAssertEqual(snapshot.week.first?.date, at("2026-10-27T00:00:00Z"))
        XCTAssertEqual(snapshot.week.last?.date, at("2026-11-02T00:00:00Z"))
    }

    func testOlderFilesWithExtraFieldsStillDecode() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: WidgetSnapshot.sample().encoded()) as? [String: Any])
        json["dictationsToday"] = 37
        XCTAssertEqual(try WidgetSnapshot.decode(JSONSerialization.data(withJSONObject: json)).wordsToday, 1180)
    }

    func testRollsOverAtMidnight() {
        var stats = UsageStats()
        stats.record(words: 40, spoken: 10, on: at("2026-11-01T09:00:00Z"), calendar: calendar)
        stats.record(words: 70, spoken: 10, on: at("2026-11-02T09:00:00Z"), calendar: calendar)
        let snapshot = WidgetSnapshot.make(stats: stats, lastMeeting: nil, meetingStarted: nil, hotkey: "fn",
                                           now: at("2026-11-02T23:00:00Z"), calendar: calendar)
        XCTAssertEqual(snapshot.rolledOver(to: at("2026-11-02T23:30:00Z"), calendar: calendar), snapshot)
        let tomorrow = snapshot.rolledOver(to: at("2026-11-03T00:05:00Z"), calendar: calendar)
        XCTAssertEqual(tomorrow.wordsToday, 0)
        XCTAssertEqual(tomorrow.minutesSavedToday, 0)
        XCTAssertEqual(tomorrow.week.map(\.words), [0, 0, 0, 0, 40, 70, 0])
        XCTAssertEqual(tomorrow.week.last?.date, at("2026-11-03T00:00:00Z"))
    }

    func testMeetingHighlightsAndRoundTrip() throws {
        let summary = """
        ### Summary
        - **Launch** moves to the 14th
          - detail left out
        - Beta goes to 40 customers first
        ### Decisions
        - Not a highlight
        ### Action items
        - [ ] **Me**: send the deck
        - [x] **Sam**: book the room
        - [ ] **Ana**: draft the post
        """
        let markdown = MeetingNotes.markdown(title: "Weekly sync", details: "", summary: summary, transcript: MeetingTranscript())
        let file = try XCTUnwrap(MeetingFile.parse(markdown, url: URL(fileURLWithPath: "/tmp/2026-11-02 0930 Meeting.md"),
                                                   fallbackDate: Date()))
        let meeting = WidgetSnapshot.Meeting(file: file)
        XCTAssertEqual(meeting.title, "Weekly sync")
        XCTAssertEqual(meeting.highlights, ["Launch moves to the 14th", "Beta goes to 40 customers first"])
        XCTAssertEqual(meeting.openActionItems, 2)

        let snapshot = WidgetSnapshot.make(stats: UsageStats(), lastMeeting: file, meetingStarted: at("2026-11-02T09:30:00Z"),
                                           hotkey: "fn", now: at("2026-11-02T10:00:00Z"), calendar: calendar)
        XCTAssertEqual(try WidgetSnapshot.decode(snapshot.encoded()), snapshot)
        XCTAssertEqual(WidgetSnapshot.sample().week.count, 7)
    }
}
