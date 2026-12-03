import XCTest
@testable import MurmurCore

final class CleanupGuardTests: XCTestCase {
    func testAcceptsNormalCleanup() {
        XCTAssertEqual(CleanupGuard.check(raw: "um so like I was thinking we could uh meet tomorrow",
                                          cleaned: "So I was thinking we could meet tomorrow."),
                       .accept("So I was thinking we could meet tomorrow."))
    }

    func testEmptyOutput() {
        XCTAssertEqual(CleanupGuard.check(raw: "Um, uh... hmm.", cleaned: ""), .accept(""))
        XCTAssertEqual(CleanupGuard.check(raw: "this is a real sentence with content", cleaned: ""), .reject(reason: "empty output"))
        XCTAssertEqual(CleanupGuard.check(raw: "Sounds good to me.", cleaned: ""), .reject(reason: "empty output"),
                       "a short real dictation is not dropped when the model returns nothing")
    }

    func testRejectsSummary() {
        let raw = "so what I want to do next week is go through all of the open bugs and triage them one by one with the team"
        XCTAssertEqual(CleanupGuard.check(raw: raw, cleaned: "Triage bugs next week."),
                       .reject(reason: "output less than half the dictation"))
    }

    func testVocabularyMustSurvive() {
        let raw = "so um we moved the cluster to Kubernetes last week"
        XCTAssertEqual(CleanupGuard.check(raw: raw, cleaned: "So we moved the cluster to communities last week.",
                                          vocabulary: ["Kubernetes"]),
                       .reject(reason: "it dropped \u{201C}Kubernetes\u{201D}"))
        XCTAssertEqual(CleanupGuard.check(raw: raw, cleaned: "So we moved the cluster to kubernetes last week.",
                                          vocabulary: ["Kubernetes"]),
                       .accept("So we moved the cluster to kubernetes last week."), "case is not a change of word")
        // A term the dictation never had is not required.
        XCTAssertEqual(CleanupGuard.check(raw: "um see you tomorrow then", cleaned: "See you tomorrow then.",
                                          vocabulary: ["Kubernetes", "Claude Code"]),
                       .accept("See you tomorrow then."))
        // Terms of several words count as a whole.
        XCTAssertEqual(CleanupGuard.check(raw: "uh open Claude Code and run the tests", cleaned: "Open Claude and run the tests.",
                                          vocabulary: ["Claude Code"]),
                       .reject(reason: "it dropped \u{201C}Claude Code\u{201D}"))
    }

    func testRewordedCleanupIsRejected() {
        let raw = "um so I think we should probably push the launch to next Tuesday because the docs aren't ready yet"
        let reworded = "I believe we ought to delay the release until the following Tuesday since documentation is incomplete."
        XCTAssertEqual(CleanupGuard.check(raw: raw, cleaned: reworded), .reject(reason: "it changed too many words"))
    }

    func testNormalEditsAreNotChanges() {
        // Filler, a stutter and a false start out; punctuation, case and a contraction's apostrophe fixed.
        let raw = "um so the the meeting is at three no four p.m. and uh dont be late"
        XCTAssertEqual(CleanupGuard.check(raw: raw, cleaned: "The meeting is at four p.m. And don't be late."),
                       .accept("The meeting is at four p.m. And don't be late."))
        // A mis-hearing or two fixed in a short dictation.
        XCTAssertEqual(CleanupGuard.check(raw: "put it over their by the door", cleaned: "Put it over there by the door."),
                       .accept("Put it over there by the door."))
        XCTAssertEqual(CleanupGuard.check(raw: "e-mail me the draft", cleaned: "Email me the draft."),
                       .accept("Email me the draft."), "one joined word is a small change")
    }

    func testChangedWordsCount() {
        XCTAssertEqual(CleanupGuard.commonSubsequenceLength(["a", "b", "c", "d"], ["a", "c", "d", "e"]), 3)
        XCTAssertEqual(CleanupGuard.commonSubsequenceLength([], ["a"]), 0)
        XCTAssertEqual(CleanupGuard.keys("Don't — stop, p.m. e-mail"), ["dont", "stop", "pm", "e", "mail"])
        // 20 words, 3 replaced: 15%, not more.
        let raw = (1...20).map { "w\($0)" }
        var cleaned = raw
        cleaned[2] = "x"; cleaned[9] = "y"; cleaned[15] = "z"
        XCTAssertFalse(CleanupGuard.changesTooManyWords(raw: raw, cleaned: cleaned))
        cleaned[17] = "q"
        XCTAssertTrue(CleanupGuard.changesTooManyWords(raw: raw, cleaned: cleaned))
    }
}

final class CleanupPromptTests: XCTestCase {
    func testUnwrap() {
        XCTAssertEqual(CleanupPrompt.unwrap("<transcript>\nHi.\n</transcript>", raw: "hi"), "Hi.")
        XCTAssertEqual(CleanupPrompt.unwrap("\"Hi.\"", raw: "hi"), "Hi.")
        XCTAssertEqual(CleanupPrompt.unwrap("\"Hi,\" she said.", raw: "hi she said"), "\"Hi,\" she said.")
        XCTAssertEqual(CleanupPrompt.unwrap("\"quoted\"", raw: "\"quoted\""), "\"quoted\"")
        XCTAssertEqual(CleanupPrompt.unwrap("\"Yes\" and \"no\"", raw: "yes and no"), "\"Yes\" and \"no\"",
                       "two quoted phrases are not a wrapper")
        XCTAssertEqual(CleanupPrompt.unwrap("“Hi.”", raw: "hi"), "Hi.")
        XCTAssertEqual(CleanupPrompt.unwrap("“A” or “B”", raw: "a or b"), "“A” or “B”")
    }

    func testPrompts() {
        XCTAssertTrue(CleanupPrompt.system(extraInstructions: "Use British spelling.").hasSuffix("\n- Use British spelling."))
        XCTAssertEqual(CleanupPrompt.user("um hi", context: TargetContext(appName: "Slack")),
                       "The text will be inserted into Slack.\n\n<transcript>\num hi\n</transcript>")
        XCTAssertEqual(CleanupPrompt.user("um hi", context: TargetContext()), "<transcript>\num hi\n</transcript>")
    }

    func testVocabularyGoesIntoThePrompt() {
        let prompt = CleanupPrompt.system(extraInstructions: "Use British spelling.", vocabulary: ["Kubernetes", " ", "Claude Code"])
        XCTAssertTrue(prompt.contains("never \"correct\" them: Kubernetes, Claude Code.\n"))
        XCTAssertTrue(prompt.hasSuffix("\n- Use British spelling."), "the user's own instructions stay last")
        XCTAssertFalse(CleanupPrompt.system().contains("spelled exactly"), "no line without a vocabulary")
    }

    func testCleanerSendsTheVocabulary() async throws {
        let log = ChatLog()
        let cleaner = LLMCleaner(chat: FakeChat { system, user in log.record(system, user); return "Hi." },
                                 vocabulary: ["Murmur"])
        _ = try await cleaner.clean("hi", context: TargetContext())
        XCTAssertTrue(log.calls.first?.system.contains(": Murmur.") ?? false)
    }

    func testConfigKeepsVocabularyAndCorrectionTargets() throws {
        var config = Config()
        config.transcription.vocabulary = ["Kubernetes", "", "murmur"]
        config.transcription.corrections = [Correction(heard: "cloud code", write: "Claude Code"),
                                            Correction(heard: "mermer", write: "Murmur")]
        XCTAssertEqual(config.transcription.termsToKeep, ["Kubernetes", "murmur", "Claude Code"], "no blanks, no repeats")
        let cleaner = try XCTUnwrap(try config.makeCleaner(env: ["GROQ_API_KEY": "k"]) as? LLMCleaner)
        XCTAssertEqual(cleaner.vocabulary, config.transcription.termsToKeep)
        let pipeline = try DictationPipeline(config: config, env: ["GROQ_API_KEY": "k"])
        XCTAssertEqual(pipeline.vocabulary, config.transcription.termsToKeep)
    }
}
