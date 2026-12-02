import Foundation

/// Small edits to the settings file for choices made in the menu or in Settings. Each one changes
/// a single value and leaves every comment and the rest of the layout as written. The result is
/// parsed and checked before it is used, so an edit that would break the file is refused instead.
public enum ConfigFileEdit {
    /// Sets the value at `path`, e.g. ["transcription", "whisperCpp", "model"], to `json` (any JSON
    /// value, such as `"\"clean\""` or `true`). A missing key is added at the end of the innermost
    /// object that exists, together with any objects missing around it. Nil if the text is not a
    /// settings object, or if the result would not parse or `verify` rejects it.
    public static func setting(path: [String], json: String, in text: String, verify: (Config) -> Bool) -> String? {
        let chars = Array(text.unicodeScalars)
        let edits: [(range: Range<Int>, text: String)]
        switch JSONC.lookup(path, in: chars) {
        case let .found(ranges)?:
            edits = ranges.map { ($0, json) }
        case let .missing(object, remaining)?:
            edits = insertion(of: remaining, json: json, into: object, in: chars)
        case nil:
            return nil
        }
        var result = chars
        for edit in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            result.replaceSubrange(edit.range, with: Array(edit.text.unicodeScalars))
        }
        let edited = String(String.UnicodeScalarView(result))
        guard let config = try? Config.parse(edited), verify(config) else { return nil }
        return edited
    }

    /// Sets `"section": { "key": value }`. `section` is a settings section by name: "cleanup" is at
    /// the top level, "whisperCpp" inside "transcription".
    public static func setting(_ section: String, _ key: String, json: String, in text: String,
                               verify: (Config) -> Bool) -> String? {
        setting(path: path(ofSection: section) + [key], json: json, in: text, verify: verify)
    }

    /// Same, on disk. False if it could not be applied.
    public static func set(path: [String], json: String, in file: URL, verify: (Config) -> Bool) throws -> Bool {
        try rewrite(file) { setting(path: path, json: json, in: $0, verify: verify) }
    }

    /// Same, on disk. False if it could not be applied.
    public static func set(_ section: String, _ key: String, json: String, in file: URL,
                           verify: (Config) -> Bool) throws -> Bool {
        try rewrite(file) { setting(section, key, json: json, in: $0, verify: verify) }
    }

    // MARK: - Particular settings

    /// Points `transcription.whisperCpp.model` at `path`.
    public static func settingWhisperModel(_ path: String, in text: String) -> String? {
        setting(path: ["transcription", "whisperCpp", "model"], json: quoted(path), in: text) {
            $0.transcription.whisperCpp.model == path
        }
    }

    public static func setWhisperModel(_ path: String, in file: URL) throws -> Bool {
        try rewrite(file) { settingWhisperModel(path, in: $0) }
    }

    /// Replaces `transcription.vocabulary` with `words`.
    public static func settingVocabulary(_ words: [String], in text: String) -> String? {
        setting(path: ["transcription", "vocabulary"], json: json(words), in: text) { $0.transcription.vocabulary == words }
    }

    public static func setVocabulary(_ words: [String], in file: URL) throws -> Bool {
        try rewrite(file) { settingVocabulary(words, in: $0) }
    }

    /// Replaces `transcription.corrections`.
    public static func settingCorrections(_ corrections: [Correction], in text: String) -> String? {
        setting(path: ["transcription", "corrections"], json: json(corrections), in: text) {
            $0.transcription.corrections == corrections
        }
    }

    public static func setCorrections(_ corrections: [Correction], in file: URL) throws -> Bool {
        try rewrite(file) { settingCorrections(corrections, in: $0) }
    }

    /// Replaces the top-level `snippets` list.
    public static func setSnippets(_ snippets: [Snippet], in file: URL) throws -> Bool {
        try set(path: ["snippets"], json: json(snippets), in: file) { $0.snippets == snippets }
    }

    /// Sets the hotkey, e.g. "rightOption" or "ctrl+option+space".
    public static func setHotkey(_ hotkey: String, in file: URL) throws -> Bool {
        try set(path: ["hotkey"], json: quoted(hotkey), in: file) { $0.hotkey == hotkey }
    }

    // MARK: - JSON literals

    /// A JSON literal for any Encodable value, on one line.
    public static func json<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }

    /// A JSON string literal.
    public static func quoted(_ string: String) -> String { json(string) }

    // MARK: - Helpers

    /// Reads `file`, applies `edit`, and writes the result back atomically. False when `edit`
    /// refused, in which case the file is left alone.
    static func rewrite(_ file: URL, _ edit: (String) -> String?) throws -> Bool {
        let text = try String(contentsOf: file, encoding: .utf8)
        guard let updated = edit(text) else { return false }
        try Data(updated.utf8).write(to: file, options: .atomic)
        return true
    }

    /// The key path of a settings section, found in the default settings: ["cleanup"] for
    /// "cleanup", ["transcription", "whisperCpp"] for "whisperCpp". A name that is not a section is
    /// taken as a top-level key.
    static func path(ofSection section: String) -> [String] {
        guard let data = try? JSONEncoder().encode(Config()),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [section] }
        var queue: [(path: [String], object: [String: Any])] = [([], root)]
        while !queue.isEmpty {
            let (path, object) = queue.removeFirst()
            for key in object.keys.sorted() {
                guard let child = object[key] as? [String: Any] else { continue }
                if key == section { return path + [key] }
                queue.append((path + [key], child))
            }
        }
        return [section]
    }

    /// The edits that add `"keys[0]": { "keys[1]": … json }` as the last member of `object`, on a
    /// line of its own when the object spans several lines.
    static func insertion(of keys: [String], json: String, into object: JSONC.Object,
                          in chars: JSONC.Scalars) -> [(range: Range<Int>, text: String)] {
        guard let first = keys.first else { return [] }
        var value = json
        for key in keys.dropFirst().reversed() { value = "{ \(quoted(key)): \(value) }" }
        let member = "\(quoted(first)): \(value)"

        guard let last = object.members.last else {
            let after = object.open + 1
            let closesRightAway = after < chars.count && chars[after] == "}"
            return [(after..<after, " " + member + (closesRightAway ? " " : ""))]
        }
        func isOnOneLine(_ range: Range<Int>) -> Bool { !chars[range].contains("\n") }
        if isOnOneLine(object.open..<last.keyStart) {
            return [(last.value.upperBound..<last.value.upperBound, ", " + member)]
        }

        // After the last value: an optional comma, then maybe a comment to the end of its line.
        var lineStart = last.keyStart
        while lineStart > 0, chars[lineStart - 1] != "\n" { lineStart -= 1 }
        let indent = String(String.UnicodeScalarView(chars[lineStart..<last.keyStart].prefix { $0 == " " || $0 == "\t" }))
        var i = last.value.upperBound
        func skipSpaces() { while i < chars.count, chars[i] == " " || chars[i] == "\t" { i += 1 } }
        skipSpaces()
        let hasComma = i < chars.count && chars[i] == ","
        if hasComma {
            i += 1
            skipSpaces()
        }
        if i + 1 < chars.count, chars[i] == "/", chars[i + 1] == "/" {
            while i < chars.count, chars[i] != "\n" { i += 1 }
        }
        let end = last.value.upperBound
        if hasComma { return [(i..<i, "\n" + indent + member)] }
        if i == end { return [(i..<i, ",\n" + indent + member)] }
        // The comma goes right after the value, before any comment on its line.
        return [(i..<i, "\n" + indent + member), (end..<end, ",")]
    }
}
