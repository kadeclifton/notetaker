import XCTest
@testable import MurmurCore

final class CleanupGuardTests: XCTestCase {
    func testAcceptsNormalCleanup() {
        XCTAssertEqual(CleanupGuard.check(raw: "um so like I was thinking we could uh meet tomorrow",
                                          cleaned: "So I was thinking we could meet tomorrow."),
                       .accept("So I was thinking we could meet tomorrow."))
    }

    func testEmptyOutput() {
        XCTAssertEqual(CleanupGuard.check(raw: "Um, uh... hmm.", cleaned: ""), .accept(""))
        XCTAssertEqual(CleanupGuard.check(raw: "this is a real sentence with content", cleaned: ""), .reject(reason: "empty output"))
        XCTAssertEqual(CleanupGuard.check(raw: "Sounds good to me.", cleaned: ""), .reject(reason: "empty output"),
                       "a short real dictation is not dropped when the model returns nothing")
    }

    func testRejectsSummary() {
        let raw = "so what I want to do next week is go through all of the open bugs and triage them one by one with the team"
        XCTAssertEqual(CleanupGuard.check(raw: raw, cleaned: "Triage bugs next week."),
                       .reject(reason: "output less than half the dictation"))
    }
}

final class CleanupPromptTests: XCTestCase {
    func testUnwrap() {
        XCTAssertEqual(CleanupPrompt.unwrap("<transcript>\nHi.\n</transcript>", raw: "hi"), "Hi.")
        XCTAssertEqual(CleanupPrompt.unwrap("\"Hi.\"", raw: "hi"), "Hi.")
        XCTAssertEqual(CleanupPrompt.unwrap("\"Hi,\" she said.", raw: "hi she said"), "\"Hi,\" she said.")
        XCTAssertEqual(CleanupPrompt.unwrap("\"quoted\"", raw: "\"quoted\""), "\"quoted\"")
        XCTAssertEqual(CleanupPrompt.unwrap("\"Yes\" and \"no\"", raw: "yes and no"), "\"Yes\" and \"no\"",
                       "two quoted phrases are not a wrapper")
        XCTAssertEqual(CleanupPrompt.unwrap("“Hi.”", raw: "hi"), "Hi.")
        XCTAssertEqual(CleanupPrompt.unwrap("“A” or “B”", raw: "a or b"), "“A” or “B”")
    }

    func testPrompts() {
        XCTAssertTrue(CleanupPrompt.system(extraInstructions: "Use British spelling.").hasSuffix("\n- Use British spelling."))
        XCTAssertEqual(CleanupPrompt.user("um hi", context: TargetContext(appName: "Slack")),
                       "The text will be inserted into Slack.\n\n<transcript>\num hi\n</transcript>")
        XCTAssertEqual(CleanupPrompt.user("um hi", context: TargetContext()), "<transcript>\num hi\n</transcript>")
    }
}
