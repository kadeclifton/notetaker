import XCTest
@testable import MurmurCore

final class MarkdownBlocksTests: XCTestCase {
    func testMeetingNotesFile() {
        var transcript = MeetingTranscript()
        transcript.add(MeetingSegment(start: 12, speaker: .me, text: "Can everyone hear me?"))
        transcript.add(MeetingSegment(start: 200, speaker: .others, text: "Yes, **loud** and clear."))
        let summary = """
        ### Summary
        - Planned the launch
          - Beta first
        ### Action items
        - [ ] **Me**: send the deck (Friday)
        - [x] **Sam**: book the room
        ### Open questions
        None.
        """
        let file = MeetingNotes.markdown(title: "Weekly sync", details: "Sep 23, 2026 · 25 min", summary: summary,
                                         transcript: transcript)
        XCTAssertEqual(MarkdownBlocks.parse(file), [
            .heading(level: 1, text: "Weekly sync"),
            .paragraph("Sep 23, 2026 · 25 min"),
            .heading(level: 2, text: "Summary"),
            .heading(level: 3, text: "Summary"),
            .bullet(text: "Planned the launch", indent: 0),
            .bullet(text: "Beta first", indent: 1),
            .heading(level: 3, text: "Action items"),
            .task(text: "**Me**: send the deck (Friday)", done: false, indent: 0),
            .task(text: "**Sam**: book the room", done: true, indent: 0),
            .heading(level: 3, text: "Open questions"),
            .paragraph("None."),
            .heading(level: 2, text: "Transcript"),
            .turn(time: "00:12", speaker: "Me", text: "Can everyone hear me?"),
            .turn(time: "03:20", speaker: "Others", text: "Yes, **loud** and clear."),
        ])
    }

    func testParagraphsQuotesRulesAndNumbers() {
        let text = """
        First line
        second line

        > quoted
        > more
        Plain again
        ---
        1. one
        2) two
        * star
        #NotAHeading
        **Bold:** not a turn
        """
        XCTAssertEqual(MarkdownBlocks.parse(text), [
            .paragraph("First line\nsecond line"),
            .quote("quoted\nmore"),
            .paragraph("Plain again"),
            .rule,
            .numbered(marker: "1.", text: "one", indent: 0),
            .numbered(marker: "2)", text: "two", indent: 0),
            .bullet(text: "star", indent: 0),
            .paragraph("#NotAHeading\n**Bold:** not a turn"),
        ])
    }

    func testSections() {
        let blocks = MarkdownBlocks.parse("""
        # Weekly sync
        Sep 23

        ## Summary
        ### Summary
        - one
        ### Decisions
        None.
        ## Transcript
        **[00:01] Me:** hi
        """)
        let (preamble, sections) = MarkdownBlocks.sections(blocks)
        XCTAssertEqual(preamble, [])
        XCTAssertEqual(sections.map(\.title), ["Weekly sync", "Summary", "Transcript"])
        XCTAssertEqual(sections[0].blocks, [.paragraph("Sep 23")])
        XCTAssertEqual(sections[1].blocks, [.bullet(text: "one", indent: 0), .heading(level: 3, text: "Decisions"), .paragraph("None.")])
        XCTAssertEqual(sections[2].blocks, [.turn(time: "00:01", speaker: "Me", text: "hi")])
        XCTAssertEqual(MarkdownBlocks.sections([.paragraph("a")]).preamble, [.paragraph("a")])
    }

    func testEmptyAndWindowsLineEndings() {
        XCTAssertEqual(MarkdownBlocks.parse(""), [])
        XCTAssertEqual(MarkdownBlocks.parse("# Hi\r\n\r\n- a\r\n"), [.heading(level: 1, text: "Hi"), .bullet(text: "a", indent: 0)])
    }

    func testPlainText() {
        XCTAssertEqual(MarkdownBlocks.plainText(" **Launch** moves to __the__ `14th` "), "Launch moves to the 14th")
    }
}
