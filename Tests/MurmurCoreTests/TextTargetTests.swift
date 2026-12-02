import XCTest
@testable import MurmurCore

final class TextTargetTests: XCTestCase {
    func testVerdicts() {
        XCTAssertEqual(TextTarget.verdict(role: "AXTextArea", editable: nil), .text)
        XCTAssertEqual(TextTarget.verdict(role: "AXWebArea", editable: nil), .text, "unknown roles still get the paste")
        XCTAssertEqual(TextTarget.verdict(role: "AXList", editable: false), .notText)
        XCTAssertEqual(TextTarget.verdict(role: "AXGroup", editable: true), .text, "editable wins over the role")
        XCTAssertEqual(TextTarget.verdict(role: nil, editable: nil), .text, "Chrome and Electron often report nothing")
        XCTAssertEqual(TextTarget.verdict(role: "AXWindow", editable: nil), .text, "or only their window")
        XCTAssertEqual(TextTarget.verdict(role: "AXButton", editable: nil), .notText)
    }

    func testPasswordFieldsAreSecure() {
        XCTAssertEqual(TextTarget.verdict(role: "AXTextField", subrole: "AXSecureTextField", editable: true), .secure)
        XCTAssertEqual(TextTarget.verdict(role: "AXTextField", subrole: nil, editable: true), .text)
    }
}
