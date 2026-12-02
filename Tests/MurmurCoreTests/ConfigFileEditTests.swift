import XCTest
@testable import MurmurCore

final class ConfigFileEditTests: XCTestCase {
    func testChangesOneValueAndKeepsComments() throws {
        let edited = try XCTUnwrap(ConfigFileEdit.setting("modes", "hotkey", json: ConfigFileEdit.quoted("clean"),
                                                          in: Config.defaultFileContents) { $0.modes.hotkey == .clean })
        let config = try Config.parse(edited)
        XCTAssertEqual(config.modes.hotkey, .clean)
        XCTAssertEqual(config.modes.withControlOption, .compose)
        XCTAssertEqual(config.hotkey, "fn", "the top-level hotkey is untouched")
        XCTAssertTrue(edited.contains("// What each way of holding the hotkey does"), "comments survive")
        let back = try XCTUnwrap(ConfigFileEdit.setting("modes", "hotkey", json: #""dictate""#, in: edited) { _ in true })
        XCTAssertEqual(back, Config.defaultFileContents)
    }

    func testBooleansAndStrings() throws {
        let off = try XCTUnwrap(ConfigFileEdit.setting("cleanup", "enabled", json: "false",
                                                       in: Config.defaultFileContents) { !$0.cleanup.enabled })
        XCTAssertEqual(try Config.parse(off).meeting, MeetingConfig(), "nothing else changes")
        let model = try XCTUnwrap(ConfigFileEdit.setting("compose", "model", json: ConfigFileEdit.quoted("qwen3:30b"),
                                                         in: off) { $0.compose.model == "qwen3:30b" })
        XCTAssertEqual(try Config.parse(model).cleanup.model, "", "only compose.model changed")
        XCTAssertFalse(try Config.parse(model).cleanup.enabled)
    }

    func testNestedSection() throws {
        // What Settings → Speech → Free memory when idle writes: only that number changes.
        let edited = try XCTUnwrap(ConfigFileEdit.setting("whisperCpp", "unloadAfterMinutes", json: "5",
                                                          in: Config.defaultFileContents,
                                                          verify: { $0.transcription.whisperCpp.unloadAfterMinutes == 5 }))
        var expected = Config()
        expected.transcription.whisperCpp.unloadAfterMinutes = 5
        XCTAssertEqual(try Config.parse(edited), expected)
        XCTAssertTrue(edited.contains("// Free the model's memory"), "comments survive")
        XCTAssertEqual(ConfigFileEdit.path(ofSection: "whisperCpp"), ["transcription", "whisperCpp"])
        XCTAssertEqual(ConfigFileEdit.path(ofSection: "cleanup"), ["cleanup"])

        // A settings file from before the key existed gets it added inside whisperCpp.
        let old = #"{ "transcription": { "whisperCpp": { "model": "models/ggml-small.en.bin" } } }"#
        let added = try XCTUnwrap(ConfigFileEdit.setting("whisperCpp", "unloadAfterMinutes", json: "0", in: old,
                                                         verify: { $0.transcription.whisperCpp.unloadAfterMinutes == 0 }))
        XCTAssertEqual(added, #"{ "transcription": { "whisperCpp": { "model": "models/ggml-small.en.bin", "unloadAfterMinutes": 0 } } }"#)
    }

    func testAddsAMissingKey() throws {
        let text = #"{ "cleanup": { "provider": "local" } }"#
        let edited = try XCTUnwrap(ConfigFileEdit.setting("cleanup", "enabled", json: "false", in: text) { !$0.cleanup.enabled })
        XCTAssertEqual(try Config.parse(edited).cleanup.provider, .local)
    }

    func testAddsAMissingSectionToAnOlderFile() throws {
        for text in ["{\n  \"hotkey\": \"fn\"\n}\n", "{\n  \"hotkey\": \"fn\",\n  // done\n}\n", "{}"] {
            let edited = try XCTUnwrap(ConfigFileEdit.setting("modes", "hotkey", json: #""clean""#, in: text) { $0.modes.hotkey == .clean },
                                       "for \(text)")
            XCTAssertEqual(try Config.parse(edited).hotkey, "fn")
        }
        let added = try XCTUnwrap(ConfigFileEdit.setting("modes", "hotkey", json: #""clean""#, in: "{\n  \"hotkey\": \"fn\" // mine\n}\n") { _ in true })
        XCTAssertEqual(added, "{\n  \"hotkey\": \"fn\", // mine\n  \"modes\": { \"hotkey\": \"clean\" }\n}\n", "on a line of its own")
    }

    func testRefusesWhatWouldNotVerify() {
        XCTAssertNil(ConfigFileEdit.setting("modes", "hotkey", json: #""shout""#, in: Config.defaultFileContents) { _ in true })
        XCTAssertNil(ConfigFileEdit.setting("modes", "hotkey", json: #""clean""#, in: "not json") { _ in true })
    }

    func testQuoting() {
        XCTAssertEqual(ConfigFileEdit.quoted(#"say "hi""#), #""say \"hi\"""#)
        XCTAssertEqual(ConfigFileEdit.quoted("ctrl+/"), #""ctrl+/""#, "no escaped slash in the file")
    }

    func testOnDisk() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Config.defaultFileContents.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertTrue(try ConfigFileEdit.set("cleanup", "enabled", json: "false", in: file) { !$0.cleanup.enabled })
        XCTAssertFalse(try Config.loadOrCreate(at: file).cleanup.enabled)
        XCTAssertFalse(try ConfigFileEdit.set("modes", "hotkey", json: #""shout""#, in: file) { _ in true }, "refused")
        XCTAssertFalse(try Config.loadOrCreate(at: file).cleanup.enabled, "and the file is left as it was")
    }

    // MARK: Top-level keys

    func testReplacesTopLevelHotkeyNotTheModesOne() throws {
        let edited = try XCTUnwrap(ConfigFileEdit.setting(path: ["hotkey"], json: "\"rightOption\"", in: Config.defaultFileContents) {
            $0.hotkey == "rightOption"
        })
        let config = try Config.parse(edited)
        XCTAssertEqual(config.hotkey, "rightOption")
        XCTAssertEqual(config.modes.hotkey, .dictate)
        XCTAssertTrue(edited.contains("// Hold to talk"), "comments are kept")
    }

    func testAddsAMissingKeyAndReplacesArrays() throws {
        let text = "{\n  // mine\n  \"hotkey\": \"fn\"\n}\n"
        let snippets = [Snippet(say: "sig", insert: "Best,\n\"Alex\" / home")]
        let json = ConfigFileEdit.json(snippets)
        let added = try XCTUnwrap(ConfigFileEdit.setting(path: ["snippets"], json: json, in: text) { $0.snippets == snippets })
        XCTAssertTrue(added.contains("// mine"))
        let emptied = try XCTUnwrap(ConfigFileEdit.setting(path: ["snippets"], json: "[]", in: added) { $0.snippets.isEmpty })
        XCTAssertEqual(try Config.parse(emptied).hotkey, "fn")
        guard case .missing? = JSONC.lookup(["say"], in: Array(added.unicodeScalars)) else {
            return XCTFail("nested keys are not top-level")
        }
    }

    func testIgnoresKeysInsideCommentsAndStrings() throws {
        let text = "{ /* \"hotkey\": 1 */ \"a\": \"\\\"hotkey\\\": 2\", // \"hotkey\": 3\n \"hotkey\": \"f13\" }"
        let edited = try XCTUnwrap(ConfigFileEdit.setting(path: ["hotkey"], json: "\"f14\"", in: text) { $0.hotkey == "f14" })
        XCTAssertEqual(edited, text.replacingOccurrences(of: "\"f13\"", with: "\"f14\""))
    }

    func testSnippetsAndHotkeyOnDisk() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Config.defaultFileContents.write(to: file, atomically: true, encoding: .utf8)
        let snippets = [Snippet(say: "my address", insert: "1 Main St")]
        XCTAssertTrue(try ConfigFileEdit.setSnippets(snippets, in: file))
        XCTAssertTrue(try ConfigFileEdit.setHotkey("ctrl+/", in: file))
        let config = try Config.loadOrCreate(at: file)
        XCTAssertEqual(config.snippets, snippets)
        XCTAssertEqual(config.hotkey, "ctrl+/")
    }

    // MARK: Whisper model

    func testWhisperModelKeepsCommentsAndTheCleanupModel() throws {
        let edited = try XCTUnwrap(ConfigFileEdit.settingWhisperModel(WhisperModelOption.turbo.configPath,
                                                                       in: Config.defaultFileContents))
        let config = try Config.parse(edited)
        XCTAssertEqual(config.transcription.whisperCpp.model, "models/ggml-large-v3-turbo-q5_0.bin")
        XCTAssertEqual(config.cleanup.model, "")
        XCTAssertTrue(edited.contains("// Murmur settings."), "comments survive")
        XCTAssertEqual(edited.count - Config.defaultFileContents.count,
                       "models/ggml-large-v3-turbo-q5_0.bin".count - "models/ggml-small.en.bin".count)
    }

    func testWhisperModelWithAbsolutePathsAndMissingLines() throws {
        let text = #"{ "transcription": { "whisperCpp": { "model" : "/Users/me/ggml-medium.en.bin" } }, "cleanup": { "model": "qwen3:4b" } }"#
        XCTAssertEqual(ConfigFileEdit.settingWhisperModel("models/ggml-base.en.bin", in: text),
                       #"{ "transcription": { "whisperCpp": { "model" : "models/ggml-base.en.bin" } }, "cleanup": { "model": "qwen3:4b" } }"#)
        // A file trimmed by hand gets the setting back.
        let added = try XCTUnwrap(ConfigFileEdit.settingWhisperModel("x.bin", in: #"{ "hotkey": "fn" }"#))
        XCTAssertEqual(try Config.parse(added).transcription.whisperCpp.model, "x.bin")
    }

    func testWhisperModelInACommentIsLeftAlone() throws {
        let text = """
        {
          // Was: "model": "models/ggml-medium.en.bin"
          "transcription": { "whisperCpp": { "model": "models/ggml-small.en.bin" } }
        }
        """
        let edited = try XCTUnwrap(ConfigFileEdit.settingWhisperModel("models/ggml-base.en.bin", in: text))
        XCTAssertTrue(edited.contains(#"// Was: "model": "models/ggml-medium.en.bin""#))
        XCTAssertEqual(try Config.parse(edited).transcription.whisperCpp.model, "models/ggml-base.en.bin")
    }

    func testWhisperModelOnDisk() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Config.defaultFileContents.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertTrue(try ConfigFileEdit.setWhisperModel(WhisperModelOption.base.configPath, in: file))
        XCTAssertEqual(try Config.loadOrCreate(at: file).transcription.whisperCpp.model, "models/ggml-base.en.bin")
    }

    // MARK: Lists

    func testVocabularyReplacesTheList() throws {
        let edited = try XCTUnwrap(ConfigFileEdit.settingVocabulary(["Kubernetes", #"O"Brien"#], in: Config.defaultFileContents))
        XCTAssertEqual(try Config.parse(edited).transcription.vocabulary, ["Kubernetes", #"O"Brien"#])
        XCTAssertTrue(edited.contains("// Names and jargon Whisper keeps getting wrong."), "comments survive")
        let back = try XCTUnwrap(ConfigFileEdit.settingVocabulary([], in: edited))
        XCTAssertEqual(try Config.parse(back).transcription.vocabulary, [])
    }

    func testVocabularyAddsTheKeyWhenMissing() throws {
        let text = #"{ "transcription": { "engine": "local", "whisperCpp": { "threads": 4 } } }"#
        let edited = try XCTUnwrap(ConfigFileEdit.settingVocabulary(["Murmur"], in: text))
        let config = try Config.parse(edited)
        XCTAssertEqual(config.transcription.vocabulary, ["Murmur"])
        XCTAssertEqual(config.transcription.whisperCpp.threads, 4)
        XCTAssertEqual(try Config.parse(XCTUnwrap(ConfigFileEdit.settingVocabulary(["A"], in: "{}"))).transcription.vocabulary, ["A"])
    }

    func testBracketsInsideStrings() throws {
        let tricky = ["[TODO]", "a]b", "x\"]y"]
        let once = try XCTUnwrap(ConfigFileEdit.settingVocabulary(tricky, in: Config.defaultFileContents))
        XCTAssertEqual(try Config.parse(once).transcription.vocabulary, tricky)
        let twice = try XCTUnwrap(ConfigFileEdit.settingVocabulary(["plain"], in: once), "a list with ] inside can be replaced")
        XCTAssertEqual(try Config.parse(twice).transcription.vocabulary, ["plain"])

        let corrections = [Correction(heard: "to do", write: "[TODO]")]
        let withBracket = try XCTUnwrap(ConfigFileEdit.settingCorrections(corrections, in: Config.defaultFileContents))
        let replaced = try XCTUnwrap(ConfigFileEdit.settingCorrections([], in: withBracket))
        XCTAssertEqual(try Config.parse(replaced).transcription.corrections, [])
    }

    func testCorrections() throws {
        let list = [Correction(heard: "cloud code", write: "Claude Code"), Correction(heard: "cloud", write: "Cloud")]
        let edited = try XCTUnwrap(ConfigFileEdit.settingCorrections(list, in: Config.defaultFileContents))
        XCTAssertEqual(try Config.parse(edited).transcription.corrections, list)
        let again = try XCTUnwrap(ConfigFileEdit.settingCorrections([], in: edited))
        XCTAssertEqual(try Config.parse(again).transcription.corrections, [])
        // An older settings file without the key gets it added to the transcription section.
        let old = #"{ "transcription": { "language": "en" } }"#
        XCTAssertEqual(try Config.parse(try XCTUnwrap(ConfigFileEdit.settingCorrections(list, in: old))).transcription.corrections, list)
    }

    func testOlderFileWithCorrectionsAddedStillTakesOtherSettings() throws {
        // A settings file from before corrections existed, with objects nested in the section once
        // a correction is added: later edits to the same section must still land.
        let old = """
        {
          "transcription": {
            "engine": "local",
            "whisperCpp": { "threads": 4 },
            "language": "en"
          }
        }
        """
        let list = [Correction(heard: "cloud code", write: "Claude Code")]
        let withCorrections = try XCTUnwrap(ConfigFileEdit.settingCorrections(list, in: old))
        let german = try XCTUnwrap(ConfigFileEdit.setting("transcription", "language", json: #""de""#, in: withCorrections) {
            $0.transcription.language == "de"
        })
        XCTAssertEqual(german.components(separatedBy: "\"language\"").count - 1, 1, "changed in place, not added twice")
        let config = try Config.parse(german)
        XCTAssertEqual(config.transcription.corrections, list)
        XCTAssertEqual(config.transcription.whisperCpp.threads, 4)
        let engine = try XCTUnwrap(ConfigFileEdit.setting("transcription", "engine", json: #""apple""#, in: german) {
            $0.transcription.engine == .apple
        })
        XCTAssertEqual(try Config.parse(engine).transcription.language, "de")
    }

    func testAKeyWrittenTwiceIsChangedInBothPlaces() throws {
        let text = #"{ "transcription": { "language": "en", "language": "fr" } }"#
        let edited = try XCTUnwrap(ConfigFileEdit.setting("transcription", "language", json: #""de""#, in: text) {
            $0.transcription.language == "de"
        })
        XCTAssertEqual(edited, #"{ "transcription": { "language": "de", "language": "de" } }"#)
    }
}
