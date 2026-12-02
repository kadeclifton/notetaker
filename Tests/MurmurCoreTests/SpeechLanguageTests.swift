import XCTest
@testable import MurmurCore

final class SpeechLanguageTests: XCTestCase {
    func testWhichLanguagesNeedAMultilingualModel() {
        XCTAssertFalse(SpeechLanguage.needsMultilingualModel("en"))
        XCTAssertFalse(SpeechLanguage.needsMultilingualModel("en-GB"))
        XCTAssertTrue(SpeechLanguage.needsMultilingualModel("auto"))
        XCTAssertTrue(SpeechLanguage.needsMultilingualModel("de"))
        XCTAssertEqual(SpeechLanguage.choices.first?.code, "en")
    }
}
