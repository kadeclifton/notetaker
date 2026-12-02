import XCTest
@testable import MurmurCore

final class HotkeySpecTests: XCTestCase {
    func testModifierOnly() throws {
        XCTAssertEqual(try HotkeySpec.parse("fn"), .modifier(.fn))
        XCTAssertEqual(try HotkeySpec.parse("Globe"), .modifier(.fn))
        XCTAssertEqual(try HotkeySpec.parse("rightOption"), .modifier(.rightOption))
        XCTAssertEqual(try HotkeySpec.parse("right_cmd"), .modifier(.rightCommand))
        XCTAssertTrue(try HotkeySpec.parse("lshift").isModifierOnly)
    }

    func testShortcut() throws {
        let spec = try HotkeySpec.parse("ctrl+option+space")
        XCTAssertEqual(spec, .shortcut(keyCode: 49, modifiers: [.control, .option], display: "⌃⌥Space"))
        XCTAssertFalse(spec.isModifierOnly)
        XCTAssertEqual(try HotkeySpec.parse("cmd + shift + d").displayName, "⇧⌘D")
        XCTAssertEqual(try HotkeySpec.parse("F13"), .shortcut(keyCode: 105, modifiers: [], display: "F13"))
    }

    func testErrors() {
        XCTAssertThrowsError(try HotkeySpec.parse("")) { XCTAssertEqual($0 as? HotkeySpec.ParseError, .empty) }
        XCTAssertThrowsError(try HotkeySpec.parse("ctrl+banana")) { XCTAssertEqual($0 as? HotkeySpec.ParseError, .unknownKey("banana")) }
        XCTAssertThrowsError(try HotkeySpec.parse("esc")) { XCTAssertEqual($0 as? HotkeySpec.ParseError, .escapeNotAllowed) }
        XCTAssertThrowsError(try HotkeySpec.parse("ctrl+option")) { XCTAssertEqual($0 as? HotkeySpec.ParseError, .noKey("ctrl+option")) }
        XCTAssertThrowsError(try HotkeySpec.parse("a+b")) { XCTAssertEqual($0 as? HotkeySpec.ParseError, .twoKeys("b")) }
    }

    func testFlags() {
        XCTAssertTrue(ModifierKey.fn.isDown(flags: 0x0080_0100))
        XCTAssertFalse(ModifierKey.fn.isDown(flags: 0x0000_0100))
        // Left option held (0x20 plus the generic alternate flag), right option not.
        XCTAssertTrue(ModifierKey.leftOption.isDown(flags: 0x0008_0120))
        XCTAssertFalse(ModifierKey.rightOption.isDown(flags: 0x0008_0120))
        XCTAssertEqual(ShortcutModifiers(eventFlags: 0x0094_0000), [.control, .command])
    }

    func testConfigNamesRoundTrip() throws {
        XCTAssertEqual(HotkeySpec.configName(keyCode: 61, modifiers: [], modifierOnly: true), "rightOption")
        XCTAssertEqual(HotkeySpec.configName(keyCode: 63, modifiers: [], modifierOnly: true), "fn")
        let name = try XCTUnwrap(HotkeySpec.configName(keyCode: 49, modifiers: [.control, .option], modifierOnly: false))
        XCTAssertEqual(name, "ctrl+option+space")
        XCTAssertEqual(try HotkeySpec.parse(name), .shortcut(keyCode: 49, modifiers: [.control, .option], display: "⌃⌥Space"))
        XCTAssertEqual(HotkeySpec.configName(keyCode: 36, modifiers: [.command], modifierOnly: false), "cmd+return")
        XCTAssertEqual(HotkeySpec.configName(keyCode: 105, modifiers: [], modifierOnly: false), "f13")
        XCTAssertNil(HotkeySpec.configName(keyCode: 53, modifiers: [.control], modifierOnly: false), "Esc cancels")
        XCTAssertNil(HotkeySpec.configName(keyCode: 0, modifiers: [], modifierOnly: false), "a bare letter")
        for code in HotkeySpec.keyNames.keys where code != HotkeySpec.escapeKeyCode {
            let name = try XCTUnwrap(HotkeySpec.configName(keyCode: code, modifiers: [.command], modifierOnly: false))
            guard case let .shortcut(parsed, _, _) = try HotkeySpec.parse(name) else { return XCTFail(name) }
            XCTAssertEqual(parsed, code, name)
        }
    }
}
