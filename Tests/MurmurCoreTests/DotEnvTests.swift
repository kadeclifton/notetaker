import XCTest
@testable import MurmurCore

final class DotEnvTests: XCTestCase {
    func testParse() {
        let env = DotEnv.parse("""
        # comment
        GROQ_API_KEY=gsk_123
        export OPENAI_API_KEY = "sk-abc # not a comment"
        ANTHROPIC_API_KEY='sk-ant'
        EMPTY=
        TRAILING=value # comment
        not a line
        """)
        XCTAssertEqual(env["GROQ_API_KEY"], "gsk_123")
        XCTAssertEqual(env["OPENAI_API_KEY"], "sk-abc # not a comment")
        XCTAssertEqual(env["ANTHROPIC_API_KEY"], "sk-ant")
        XCTAssertEqual(env["EMPTY"], "")
        XCTAssertEqual(env["TRAILING"], "value")
        XCTAssertEqual(env.count, 5)
    }

    func testFileOverridesEnvironment() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).env")
        defer { try? FileManager.default.removeItem(at: url) }
        try "A=file\n".write(to: url, atomically: true, encoding: .utf8)
        let env = DotEnv.load(from: url, environment: ["A": "process", "B": "process"])
        XCTAssertEqual(env, ["A": "file", "B": "process"])
    }
}

final class APIKeysFileTests: XCTestCase {
    func testTemplateNamesEveryKeyEmpty() {
        let keys = DotEnv.parse(APIKeysFile.template)
        XCTAssertEqual(keys, ["GROQ_API_KEY": "", "OPENAI_API_KEY": "", "ANTHROPIC_API_KEY": "", "CLEANUP_API_KEY": ""])
        for api in [HostedAPI.groq, .openAI, .anthropic] { XCTAssertNotNil(keys[api.keyName], api.name) }
    }

    func testExampleFileMatchesTheTemplate() throws {
        // Tests/MurmurCoreTests/ → the repository root.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let example = try String(contentsOf: root.appendingPathComponent(".env.example"), encoding: .utf8)
        XCTAssertEqual(example, APIKeysFile.template, ".env.example and APIKeysFile.template must stay the same")
    }
}
