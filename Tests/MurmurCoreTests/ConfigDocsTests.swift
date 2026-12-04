import Foundation
import XCTest
@testable import MurmurCore

/// docs/CONFIGURATION.md and the settings file written on first launch must list every key of
/// `Config` with its real default, so neither can drift from the code.
final class ConfigDocsTests: XCTestCase {
    /// Every key of `Config()` as a dotted path, with its value as canonical JSON.
    private func leaves(_ object: Any, prefix: String = "") -> [String: String] {
        guard let dictionary = object as? [String: Any] else { return [prefix: canonical(object)] }
        var result: [String: String] = [:]
        for (key, value) in dictionary {
            result.merge(leaves(value, prefix: prefix.isEmpty ? key : "\(prefix).\(key)")) { $1 }
        }
        return result
    }

    private func canonical(_ value: Any) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [value], options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private func json(_ text: String) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
    }

    private func defaults() throws -> [String: String] {
        leaves(try json(String(decoding: try JSONEncoder().encode(Config()), as: UTF8.self)))
    }

    /// The rows of the tables under "## Keys": each key in the first column with the default in the
    /// second. A row can list several keys and defaults in order; a key without a dot is a sibling
    /// of the key before it (`transcription.whisperCpp.threads`, `serverPort`).
    private func documented() throws -> [String: String] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../docs/CONFIGURATION.md").standardizedFileURL
        let text = try String(contentsOf: url, encoding: .utf8)
        guard let keysSection = text.range(of: "\n## Keys") else {
            XCTFail("docs/CONFIGURATION.md has no \"## Keys\" section")
            return [:]
        }
        let section = text[keysSection.upperBound...]
        let end = section.range(of: "\n## ")?.lowerBound ?? section.endIndex
        var result: [String: String] = [:]
        for line in section[..<end].split(separator: "\n") where line.hasPrefix("| `") {
            let cells = line.split(separator: "|", omittingEmptySubsequences: false).map { String($0) }
            guard cells.count >= 4 else { continue }
            let keys = backticked(cells[1])
            let values = backticked(cells[2])
            XCTAssertEqual(keys.count, values.count, "docs/CONFIGURATION.md: \(keys) has \(values.count) defaults")
            var parent = ""
            for (key, value) in zip(keys, values) {
                let path = key.contains(".") ? key : (parent.isEmpty ? key : "\(parent).\(key)")
                parent = path.split(separator: ".").dropLast().joined(separator: ".")
                result[path] = canonical(try json(value))
            }
        }
        return result
    }

    private func backticked(_ cell: String) -> [String] {
        cell.components(separatedBy: "`").enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
    }

    func testEveryKeyIsDocumentedWithItsDefault() throws {
        let documented = try documented()
        XCTAssertFalse(documented.isEmpty)
        for (key, value) in try defaults() where key != "snippets" {
            guard let doc = documented[key] else {
                XCTFail("docs/CONFIGURATION.md: add `\(key)` (default \(value)) to a table under ## Keys")
                continue
            }
            XCTAssertEqual(doc, value, "docs/CONFIGURATION.md: `\(key)` defaults to \(value), not \(doc)")
        }
    }

    func testDocumentsNoKeyThatDoesNotExist() throws {
        let real = try defaults()
        for key in try documented().keys where real[key] == nil {
            XCTFail("docs/CONFIGURATION.md documents `\(key)`, which Config does not have")
        }
    }

    func testDefaultFileWritesEveryKey() throws {
        let written = Set(leaves(try json(JSONC.strip(Config.defaultFileContents))).keys)
        let real = Set(try defaults().keys)
        XCTAssertEqual(real.subtracting(written).sorted(), [], "Config.defaultFileContents must write these keys")
        XCTAssertEqual(written.subtracting(real).sorted(), [], "Config.defaultFileContents writes keys Config does not have")
    }
}
