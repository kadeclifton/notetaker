import XCTest
@testable import MurmurCore

final class LibraryTests: XCTestCase {
    func entry() -> LibraryEntry {
        LibraryEntry(id: UUID(uuidString: "5D1E4C2A-0000-4000-8000-000000000001")!,
                     created: Date(timeIntervalSince1970: 1_790_000_000), style: .email, app: "Mail",
                     model: "Ollama qwen3:30b",
                     text: "Hi Sam,\n\nThe launch moves to Friday so QA can finish.\n\nThanks",
                     transcript: "so um tell sam the launch moves to friday because QA")
    }

    func testMarkdownRoundTrip() throws {
        let original = entry()
        let text = original.markdown
        XCTAssertTrue(text.hasPrefix("---\nid: 5D1E4C2A-0000-4000-8000-000000000001\ncreated: "))
        XCTAssertTrue(text.contains("style: email\napp: Mail\nmodel: Ollama qwen3:30b\n---\n\nHi Sam,"))
        XCTAssertTrue(text.contains("## What I said\n\nso um tell sam"))
        let parsed = try XCTUnwrap(LibraryEntry.parse(text))
        XCTAssertEqual(parsed, original)
    }

    func testTitles() {
        XCTAssertEqual(entry().title, "Hi Sam,")
        var bullets = entry()
        bullets.text = "## Plan for the offsite in October with the whole team\n- a"
        XCTAssertEqual(bullets.title, "Plan for the offsite in October with the…")
        bullets.text = "Subject: Launch\n\n**Heads up** on dates"
        XCTAssertEqual(bullets.title, "Heads up on dates")
        bullets.text = ""
        XCTAssertEqual(bullets.title, "so um tell sam the launch moves to…", "unwritten: from what was said")
    }

    func testNotALibraryFile() {
        XCTAssertNil(LibraryEntry.parse("# Just notes"))
        XCTAssertNil(LibraryEntry.parse("---\ntitle: x\n---\nbody"))
    }

    func testSaveListUpdateDelete() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("library-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LibraryStore(folder: folder)
        XCTAssertEqual(store.list(), [])

        var first = try store.save(entry())
        let url = try XCTUnwrap(first.fileURL)
        XCTAssertTrue(url.lastPathComponent.hasSuffix(" Hi Sam,.md"), url.lastPathComponent)
        var second = entry()
        second.id = UUID()
        second.created = first.created.addingTimeInterval(1)
        second = try store.save(second)
        XCTAssertNotEqual(second.fileURL, url, "same title and minute: a second file")
        XCTAssertEqual(second.fileURL?.lastPathComponent, url.deletingPathExtension().lastPathComponent + " 2.md")

        first.text = "Edited."
        first = try store.save(first)
        XCTAssertEqual(first.fileURL, url, "updates keep their file")
        XCTAssertEqual(store.list().map(\.id), [second.id, first.id], "newest first")
        XCTAssertEqual(store.list().last?.text, "Edited.")

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "# Not ours".write(to: folder.appendingPathComponent("notes.md"), atomically: true, encoding: .utf8)
        XCTAssertEqual(store.list().count, 2, "other Markdown files are ignored")

        try store.delete(first)
        XCTAssertEqual(store.list().map(\.id), [second.id])
    }
}
