import XCTest
@testable import MurmurCore

final class EditTests: XCTestCase {
    func testEditReplyIsCleaned() {
        XCTAssertEqual(EditPrompt.clean("<think>hmm</think>\n\"Shorter text.\"", original: "A much longer text."), "Shorter text.")
        XCTAssertEqual(EditPrompt.clean("```markdown\n- one\n- two\n```", original: "one, two"), "- one\n- two")
        XCTAssertEqual(EditPrompt.clean("<text>\nHola\n</text>", original: "Hello"), "Hola")
        XCTAssertEqual(EditPrompt.clean("\"Quoted\"", original: "\"quoted\""), "\"Quoted\"", "quotes the original had stay")
        XCTAssertTrue(EditPrompt.user(text: "Hi", instruction: "make it formal").contains("<text>\nHi\n</text>"))
    }

    func testEditorUsesTheModel() async throws {
        struct Echo: ChatModel {
            var name: String { "echo" }
            func complete(system: String, user: String, maxTokens: Int, timeout: TimeInterval) async throws -> String {
                XCTAssertTrue(user.contains("<instruction>\nshorter\n</instruction>"))
                return "Short."
            }
        }
        let edited = try await Editor(chat: Echo()).edit("A long sentence here.", instruction: "shorter")
        XCTAssertEqual(edited, "Short.")
    }

    func testNothingBackLeavesTheSelection() async {
        do {
            _ = try await Editor(chat: FakeChat { _, _ in "<think>hmm</think>" }).edit("Text.", instruction: "shorter")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? EditError, .empty)
        }
    }
}

final class SelectionCopyTests: XCTestCase {
    func testLineCopiesInCodeEditorsAreNotSelections() {
        let vscode = "com.microsoft.VSCode"
        XCTAssertFalse(SelectionCopy.accept("let x = 1\n", bundleID: vscode), "VS Code copied the line: nothing was selected")
        XCTAssertTrue(SelectionCopy.accept("let x = 1", bundleID: vscode), "a real selection within the line")
        XCTAssertTrue(SelectionCopy.accept("one\ntwo\n", bundleID: vscode), "several selected lines")
        XCTAssertFalse(SelectionCopy.accept("x\n", bundleID: "com.jetbrains.intellij"))
        XCTAssertTrue(SelectionCopy.accept("Hello there\n", bundleID: "com.apple.Notes"), "other apps copy only selections")
        XCTAssertFalse(SelectionCopy.accept("", bundleID: "com.apple.Notes"))
    }
}
