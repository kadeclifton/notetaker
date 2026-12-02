import XCTest
@testable import MurmurCore

final class MeetingFilesTests: XCTestCase {
    func testParsesMeetingNotes() throws {
        var transcript = MeetingTranscript()
        transcript.add(MeetingSegment(start: 3, speaker: .me, text: "Ship it Friday."))
        let text = MeetingNotes.markdown(title: "Meeting, Sep 23", details: "Zoom", summary: "- Ship Friday", transcript: transcript)
        let url = URL(fileURLWithPath: "/tmp/2026-09-23 1530 Meeting.md")
        let file = try XCTUnwrap(MeetingFile.parse(text, url: url, fallbackDate: Date(timeIntervalSince1970: 0)))
        XCTAssertEqual(file.title, "Meeting, Sep 23")
        XCTAssertEqual(file.summary, "- Ship Friday")
        XCTAssertTrue(file.matches("friday"))
        XCTAssertFalse(file.matches("banana"))
        let c = Calendar.current.dateComponents([.year, .hour, .minute], from: file.date)
        XCTAssertEqual([c.year, c.hour, c.minute], [2026, 15, 30])

        let running = MeetingNotes.markdown(title: "T", details: "", summary: nil, transcript: transcript)
        XCTAssertEqual(MeetingFile.parse(running, url: url, fallbackDate: Date())?.summary, "")
        XCTAssertNil(MeetingFile.parse("---\nid: x\n---\nhello", url: url, fallbackDate: Date()))
    }

    func testStoreListsNewestFirst() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["2026-09-01 0900 Meeting.md", "2026-09-20 1000 Meeting.md"] {
            let text = MeetingNotes.markdown(title: name, details: "", summary: nil, transcript: MeetingTranscript())
            try Data(text.utf8).write(to: folder.appendingPathComponent(name))
        }
        try Data("not a meeting".utf8).write(to: folder.appendingPathComponent("notes.md"))
        XCTAssertEqual(MeetingStore(folder: folder).list().map(\.title), ["2026-09-20 1000 Meeting.md", "2026-09-01 0900 Meeting.md"])
        XCTAssertEqual(MeetingStore(folder: folder).latest()?.title, "2026-09-20 1000 Meeting.md")
        // A newer file that is not meeting notes is skipped.
        try Data("not a meeting".utf8).write(to: folder.appendingPathComponent("2026-09-30 0800 Meeting.md"))
        XCTAssertEqual(MeetingStore(folder: folder).latest()?.title, "2026-09-20 1000 Meeting.md")
        XCTAssertNil(MeetingStore(folder: folder.appendingPathComponent("missing")).latest())
    }

    func testDateFromTheFileName() {
        let utc = TimeZone(identifier: "UTC")!
        let date = Date(timeIntervalSince1970: 1_790_350_200) // 2026-09-25 15:30 UTC
        XCTAssertEqual(MeetingFile.date(fromFileName: MeetingNotes.fileName(for: date, timeZone: utc), timeZone: utc), date)
        XCTAssertEqual(MeetingFile.date(fromFileName: "2026-09-25 1530 Meeting 2.md", timeZone: utc), date)
        XCTAssertNil(MeetingFile.date(fromFileName: "notes.md", timeZone: utc))
    }
}

final class ShareableSummaryTests: XCTestCase {
    func testSummaryAsPlainText() throws {
        let text = MeetingNotes.markdown(title: "Meeting, Sep 30, 2026 at 9:00 AM", details: "**Length:** 20 min",
                                         summary: "### Summary\n- Ship 0.2.3 Friday.\n\n### Action items\n- Alex: tag it.",
                                         transcript: MeetingTranscript())
        let file = try XCTUnwrap(MeetingFile.parse(text, url: URL(fileURLWithPath: "/tmp/m.md"), fallbackDate: Date()))
        XCTAssertEqual(file.shareableSummary, """
        Meeting, Sep 30, 2026 at 9:00 AM

        Summary:
        - Ship 0.2.3 Friday.

        Action items:
        - Alex: tag it.

        """)
    }

    func testNoSummaryNoCopy() throws {
        let unfinished = MeetingNotes.markdown(title: "Meeting", details: "", summary: nil, transcript: MeetingTranscript())
        XCTAssertNil(MeetingFile.parse(unfinished, url: URL(fileURLWithPath: "/tmp/a.md"), fallbackDate: Date())?.shareableSummary)
        for note in [MeetingNotes.summaryFailed(URLError(.timedOut)), MeetingNotes.noModelForSummary] {
            let failed = MeetingNotes.markdown(title: "Meeting", details: "", summary: note, transcript: MeetingTranscript())
            let file = MeetingFile.parse(failed, url: URL(fileURLWithPath: "/tmp/b.md"), fallbackDate: Date())
            XCTAssertEqual(file?.summary, note)
            XCTAssertNil(file?.shareableSummary, note)
        }
    }
}
