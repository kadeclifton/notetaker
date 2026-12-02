import XCTest
@testable import MurmurCore

final class DiagnosticsTests: XCTestCase {
    func testAlignsAndRedactsHome() {
        var d = Diagnostics()
        d.add("Version", "0.1.8")
        d.add("Model", NSHomeDirectory() + "/.config/murmur/models/ggml-small.en.bin")
        d.add("Last error", nil)
        XCTAssertEqual(d.text, """
        Murmur diagnostics
        Version:    0.1.8
        Model:      ~/.config/murmur/models/ggml-small.en.bin
        Last error: —

        """)
    }
}
