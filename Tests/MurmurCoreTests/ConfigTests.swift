import XCTest
@testable import MurmurCore

final class ConfigTests: XCTestCase {
    func testDefaultFileParsesToDefaults() throws {
        XCTAssertEqual(try Config.parse(Config.defaultFileContents), Config())
    }

    func testDefaults() {
        let config = Config()
        XCTAssertEqual(config.meeting.shortcut, "ctrl+option+m")
        XCTAssertTrue(config.meeting.offerWhenCallStarts)
        XCTAssertEqual(config.transcription.whisperCpp.unloadAfterMinutes, 15)
        XCTAssertTrue(config.updates.checkAutomatically)
        XCTAssertFalse(config.updates.betaUpdates, "the stable update path")
        XCTAssertEqual(config.handsFree.onTimeLimit, .transcribe)
    }

    func testMissingKeysKeepDefaults() throws {
        let config = try Config.parse(#"{ "hotkey": "rightOption", "insertion": { "restoreClipboard": true } }"#)
        XCTAssertEqual(config.hotkey, "rightOption")
        XCTAssertTrue(config.insertion.restoreClipboard)
        XCTAssertEqual(config.insertion.method, .paste)
        XCTAssertEqual(config.transcription, TranscriptionConfig())
    }

    func testEmptyFileIsDefaults() throws {
        XCTAssertEqual(try Config.parse("  // nothing here\n"), Config())
    }

    func testCommentsAndTrailingCommas() throws {
        let text = """
        {
          /* block */ "hotkey": "ctrl+option+space", // line comment
          "transcription": { "engine": "local", "vocabulary": ["Kubernetes", "http://x//y",], },
        }
        """
        let config = try Config.parse(text)
        XCTAssertEqual(config.hotkey, "ctrl+option+space")
        XCTAssertEqual(config.transcription.engine, .local)
        XCTAssertEqual(config.transcription.vocabulary, ["Kubernetes", "http://x//y"])
    }

    func testStripKeepsEscapedQuotesInStrings() {
        XCTAssertEqual(JSONC.strip(#"{"a": "say \"//hi\"", } // x"#), #"{"a": "say \"//hi\"" } "#)
        XCTAssertEqual(JSONC.strip("[1, /* two, */ 3, ]"), "[1,  3 ]")
    }

    func testNestedKeysMergeOverDefaults() throws {
        let config = try Config.parse(#"{ "transcription": { "whisperCpp": { "threads": 4 } }, "feedback": { "sounds": false } }"#)
        XCTAssertEqual(config.transcription.whisperCpp.threads, 4)
        XCTAssertEqual(config.transcription.whisperCpp.model, WhisperCppConfig().model)
        XCTAssertEqual(config.transcription.engine, .auto)
        XCTAssertFalse(config.feedback.sounds)
        XCTAssertTrue(config.feedback.pill)
    }

    func testSections() throws {
        let config = try Config.parse(#"{ "modes": { "hotkey": "clean" }, "compose": { "model": "qwen3:30b", "defaultStyle": "bullets" } }"#)
        XCTAssertEqual(config.modes.hotkey, .clean)
        XCTAssertEqual(config.modes.withControl, .clean)
        XCTAssertEqual(config.compose.model, "qwen3:30b")
        XCTAssertEqual(config.compose.defaultStyle, .bullets)
        XCTAssertEqual(config.compose.maxMinutes, 15)
        XCTAssertThrowsError(try Config.parse(#"{ "modes": { "hotkey": "shout" } }"#))
        XCTAssertFalse(try Config.parse(#"{ "updates": { "checkAutomatically": false } }"#).updates.checkAutomatically)
    }

    func testTimeLimitAction() throws {
        XCTAssertEqual(try Config.parse(#"{ "handsFree": { "onTimeLimit": "discard" } }"#).handsFree.onTimeLimit, .discard)
        XCTAssertThrowsError(try Config.parse(#"{ "handsFree": { "onTimeLimit": "dicsard" } }"#), "a typo is an error, not a silent default")
    }

    func testWrongTypesAreErrors() {
        XCTAssertThrowsError(try Config.parse(#"{ "feedback": { "sounds": "yes" } }"#))
        XCTAssertThrowsError(try Config.parse("[1, 2]")) { XCTAssertTrue($0 is ConfigError) }
    }

    func testUnknownEngineIsAnError() {
        XCTAssertThrowsError(try Config.parse(#"{ "transcription": { "engine": "cloud" } }"#))
    }

    func testLoadOrCreateWritesDefaultFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("config.json")
        XCTAssertEqual(try Config.loadOrCreate(at: url), Config())
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), Config.defaultFileContents)
    }

    func testDefaultMeetingShortcutIsAKeyWithModifiers() throws {
        let spec = try HotkeySpec.parse(Config().meeting.shortcut)
        XCTAssertFalse(spec.isModifierOnly)
    }
}

final class AppPathsTests: XCTestCase {
    func testExpandTilde() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        XCTAssertEqual(AppPaths.expandTilde("~/x/y"), home + "/x/y")
        XCTAssertEqual(AppPaths.expandTilde("/abs"), "/abs")
        XCTAssertEqual(AppPaths.expandTilde("~other/x"), "~other/x")
    }

    func testRedactingHome() {
        XCTAssertEqual(AppPaths.redactingHome("at /Users/alex/.config/x", home: "/Users/alex"), "at ~/.config/x")
        XCTAssertEqual(AppPaths.redactingHome("/Users/alex", home: "/Users/alex/"), "~")
        XCTAssertEqual(AppPaths.redactingHome("/Users/alexander/x and /Users/alex.", home: "/Users/alex"),
                       "/Users/alexander/x and ~.", "only the whole folder name")
        XCTAssertEqual(AppPaths.redactingHome("/x", home: "/"), "/x")
    }
}
