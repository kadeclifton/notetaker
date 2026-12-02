import XCTest
@testable import MurmurCore

final class ModesTests: XCTestCase {
    func testModifiersPickTheMode() {
        XCTAssertEqual(ModeKeys(extraModifiers: []), .plain)
        XCTAssertEqual(ModeKeys(extraModifiers: .control), .control)
        XCTAssertEqual(ModeKeys(extraModifiers: [.control, .option]), .controlOption)
        XCTAssertEqual(ModeKeys(extraModifiers: .option), .plain, "⌥ alone is not a mode")
        XCTAssertEqual(ModeKeys(extraModifiers: [.control, .shift]), .shift, "⇧ means edit the selection")

        let modes = ModesConfig()
        XCTAssertEqual(modes.mode(for: .plain), .dictate)
        XCTAssertEqual(modes.mode(for: .control), .clean)
        XCTAssertEqual(modes.mode(for: .controlOption), .compose)
        XCTAssertEqual(max(ModeKeys.controlOption, .control), .controlOption, "upgrades only")
    }

    func testShiftPicksEdit() {
        XCTAssertEqual(ModeKeys(extraModifiers: [.shift]), .shift)
        XCTAssertEqual(ModeKeys(extraModifiers: [.control, .shift]), .shift)
        XCTAssertEqual(ModeKeys(extraModifiers: [.control]), .control)
        XCTAssertEqual(Config().modes.mode(for: .shift), .edit)
        XCTAssertEqual(ModeKeys.shift.label(hotkey: "fn"), "fn⇧")
        XCTAssertTrue(ModeKeys.shift > .controlOption, "⇧ joining later still upgrades the recording")
    }

    func testTheHotkeysOwnFlagDoesNotCount() {
        let control: UInt64 = 0x0004_0000, option: UInt64 = 0x0008_0000, fnFlag: UInt64 = 0x0080_0000
        XCTAssertEqual(ModifierKey.fn.extraModifiers(flags: fnFlag | control), .control)
        XCTAssertEqual(ModifierKey.rightControl.extraModifiers(flags: control | 0x2000), [])
        XCTAssertEqual(ModifierKey.rightCommand.extraModifiers(flags: 0x0010_0000 | control | option), [.control, .option])
    }
}
