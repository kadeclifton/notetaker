import XCTest
@testable import MurmurCore

final class VoiceCommandsTests: XCTestCase {
    func testSnippetMatchesWholeUtteranceIgnoringCaseAndPunctuation() {
        let snippets = [Snippet(say: "my address", insert: "1 Infinite Loop\nCupertino")]
        XCTAssertEqual(VoiceCommands.snippet(for: " My address. ", in: snippets), "1 Infinite Loop\nCupertino")
        XCTAssertEqual(VoiceCommands.snippet(for: "My, address!", in: snippets), "1 Infinite Loop\nCupertino")
        XCTAssertNil(VoiceCommands.snippet(for: "Send it to my address.", in: snippets))
        XCTAssertNil(VoiceCommands.snippet(for: "", in: [Snippet(say: "", insert: "x")]))
    }

    func testUndoAndScratch() {
        XCTAssertTrue(VoiceCommands.isUndo("Scratch that."))
        XCTAssertTrue(VoiceCommands.isUndo("undo that"))
        XCTAssertFalse(VoiceCommands.isUndo("Please scratch that idea from the list."))
        XCTAssertTrue(VoiceCommands.isScratched("Let's meet at three, no, scratch that."))
        XCTAssertFalse(VoiceCommands.isScratched("Let's scratch that itch."))
        XCTAssertFalse(VoiceCommands.isScratched("I wrote scratchthat"))
    }

    func testNewLineAndParagraph() {
        XCTAssertEqual(VoiceCommands.applyFormatting("Hi Sam, new line. Thanks for the notes."), "Hi Sam\nThanks for the notes.")
        XCTAssertEqual(VoiceCommands.applyFormatting("That's the plan. New paragraph. next steps are simple."),
                       "That's the plan.\n\nNext steps are simple.")
        XCTAssertEqual(VoiceCommands.applyFormatting("New line, hello"), "Hello")
        XCTAssertEqual(VoiceCommands.applyFormatting("A brand new lineup is out."), "A brand new lineup is out.")
        XCTAssertEqual(VoiceCommands.applyFormatting("No commands here."), "No commands here.")
    }

    func testSnippetValidation() {
        XCTAssertNil(VoiceCommands.problem(with: Snippet(say: "my email", insert: "me@example.com")))
        XCTAssertNotNil(VoiceCommands.problem(with: Snippet(say: "  ", insert: "x")))
        XCTAssertNotNil(VoiceCommands.problem(with: Snippet(say: "sig", insert: " \n")))
        XCTAssertNotNil(VoiceCommands.problem(with: Snippet(say: "Scratch that!", insert: "x")))
        XCTAssertNotNil(VoiceCommands.problem(with: Snippet(say: "new line", insert: "x")))
    }
}
