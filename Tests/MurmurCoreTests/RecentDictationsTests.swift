import XCTest
@testable import MurmurCore

final class RecentDictationsTests: XCTestCase {
    func testNewestFirstCappedAndDeduplicated() {
        var recent = RecentDictations(limit: 3)
        recent.add("one", mode: .dictate)
        recent.add("  ", mode: .dictate)
        recent.add("two", mode: .clean)
        recent.add("three", mode: .compose)
        recent.add("four", mode: .dictate)
        XCTAssertEqual(recent.items.map(\.text), ["four", "three", "two"])
        recent.add("two", mode: .clean)
        XCTAssertEqual(recent.items.map(\.text), ["two", "four", "three"], "repeats move to the top")
    }

    func testPreview() {
        var recent = RecentDictations()
        recent.add("Hi Sam,\n\n  The launch   moves to Friday so that QA can finish the regression pass properly.", mode: .compose)
        XCTAssertEqual(recent.items[0].preview, "Hi Sam, The launch moves to Friday so that QA can finish…")
    }
}
