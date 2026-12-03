import XCTest
@testable import MurmurCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class ProviderSelectionTests: XCTestCase {
    let ollama = LocalLLM(server: "Ollama", baseURL: URL(string: "http://127.0.0.1:11434/v1")!,
                          models: ["nomic-embed-text:latest", "deepseek-r1:14b", "llama3.2:3b", "qwen3:8b"])

    func testAutoPrefersGroqThenOpenAI() throws {
        let config = Config()
        let groq = try config.makeTranscriber(env: ["GROQ_API_KEY": "g", "OPENAI_API_KEY": "o"])
        XCTAssertEqual(groq.name, "Groq whisper-large-v3-turbo")
        let openai = try config.makeTranscriber(env: ["OPENAI_API_KEY": "o"])
        XCTAssertEqual(openai.name, "OpenAI whisper-1")
    }

    func testAutoFallsBackToLocal() {
        var config = Config()
        config.transcription.whisperCpp.binary = "/nonexistent/whisper-cli"
        XCTAssertThrowsError(try config.makeTranscriber(env: [:])) {
            XCTAssertEqual($0 as? TranscriptionError, .whisperNotFound)
        }
        config.transcription.whisperCpp.binary = "/bin/sh"
        config.transcription.whisperCpp.model = "/models/ggml-medium.en.bin"
        XCTAssertEqual(try config.makeTranscriber(env: [:]).name, "whisper.cpp (ggml-medium.en)")
    }

    func testRelativeModelPathIsInsideTheSettingsDirectory() throws {
        var config = Config()
        config.transcription.engine = .local
        config.transcription.whisperCpp.binary = "/bin/sh"
        let transcriber = try XCTUnwrap(try config.makeTranscriber(env: [:]) as? WhisperCppTranscriber)
        XCTAssertEqual(transcriber.model, AppPaths.directory.appendingPathComponent("models/ggml-small.en.bin").path)
    }

    func testLocalIgnoresKeys() throws {
        var config = Config()
        config.transcription.engine = .local
        config.transcription.whisperCpp.binary = "/bin/sh"
        XCTAssertTrue(try config.makeTranscriber(env: ["GROQ_API_KEY": "g"]) is WhisperCppTranscriber)
    }

    func testForcedProviderNeedsKey() {
        var config = Config()
        config.transcription.engine = .openai
        XCTAssertThrowsError(try config.makeTranscriber(env: ["OPENAI_API_KEY": "  "])) {
            XCTAssertEqual($0 as? SetupError, .missingKey("OPENAI_API_KEY"))
        }
    }

    func testCleanerSelection() throws {
        var config = Config()
        XCTAssertNil(try config.makeCleaner(env: [:]), "no key: cleanup skipped, works offline")
        XCTAssertEqual(try config.makeCleaner(env: ["ANTHROPIC_API_KEY": "a"])?.name, "Anthropic claude-haiku-4-5")
        XCTAssertEqual(try config.makeCleaner(env: ["OPENAI_API_KEY": "o", "ANTHROPIC_API_KEY": "a"])?.name, "OpenAI gpt-4.1-mini")
        config.cleanup.provider = .custom
        config.cleanup.model = "qwen3"
        XCTAssertEqual(try config.makeCleaner(env: [:])?.name, "localhost qwen3")
        config.cleanup.enabled = false
        XCTAssertNil(try config.makeCleaner(env: ["GROQ_API_KEY": "g"]))
    }

    func testAutoUsesLocalWhenNoKeys() throws {
        let config = Config()
        XCTAssertEqual(try config.makeCleaner(env: [:], local: ollama)?.name, "Ollama qwen3:8b")
        XCTAssertEqual(try config.makeCleaner(env: ["GROQ_API_KEY": "g"], local: ollama)?.name, "Groq llama-3.3-70b-versatile",
                       "a key still wins under auto")
        XCTAssertNil(try config.makeCleaner(env: [:], local: nil))
    }

    func testAPinnedLocalModelStaysLocalUnderAuto() throws {
        var config = Config()
        config.compose.model = "qwen3:8b"
        XCTAssertEqual(try config.makeComposer(env: ["GROQ_API_KEY": "g"], local: ollama)?.name, "Ollama qwen3:8b",
                       "the server has it, so the key does not send it to Groq")
        config.compose.model = "llama3.2"
        let latest = LocalLLM(server: "Ollama", baseURL: ollama.baseURL, models: ["llama3.2:latest"])
        XCTAssertEqual(try config.makeComposer(env: ["GROQ_API_KEY": "g"], local: latest)?.name, "Ollama llama3.2")
        config.compose.model = "llama-3.1-8b-instant"
        XCTAssertEqual(try config.makeComposer(env: ["GROQ_API_KEY": "g"], local: ollama)?.name, "Groq llama-3.1-8b-instant",
                       "a model the server does not have goes to the hosted API")
    }

    func testForcedLocal() throws {
        var config = Config()
        config.cleanup.provider = .local
        XCTAssertEqual(try config.makeCleaner(env: ["GROQ_API_KEY": "g"], local: ollama)?.name, "Ollama qwen3:8b")
        config.cleanup.model = "llama3.2:3b"
        XCTAssertEqual(try config.makeCleaner(env: [:], local: ollama)?.name, "Ollama llama3.2:3b")
        XCTAssertThrowsError(try config.makeCleaner(env: [:], local: nil)) {
            XCTAssertEqual($0 as? SetupError, .noLocalLLM)
        }
    }

    func testLocalOllamaUsesTheNativeAPI() throws {
        let local = LocalLLM(server: "Ollama", baseURL: URL(string: "http://127.0.0.1:11434/v1")!, models: ["qwen3:4b"])
        let cleaner = try XCTUnwrap(try Config().makeCleaner(env: [:], local: local) as? LLMCleaner)
        XCTAssertTrue(cleaner.chat is OllamaChat)
        let lmStudio = LocalLLM(server: "LM Studio", baseURL: URL(string: "http://127.0.0.1:1234/v1")!, models: ["qwen2.5-7b-instruct"])
        let other = try XCTUnwrap(try Config().makeCleaner(env: [:], local: lmStudio) as? LLMCleaner)
        XCTAssertTrue(other.chat is OpenAICompatibleChat)
    }

    func testOnlyCleanupSkips() throws {
        let local = LocalLLM(server: "Ollama", baseURL: URL(string: "http://127.0.0.1:11434/v1")!, models: ["qwen3:4b"])
        let cleanup = try XCTUnwrap(try Config().makeChatModel(provider: .local, model: "", env: [:], local: local, purpose: .cleanup) as? OllamaChat)
        let summary = try XCTUnwrap(try Config().makeChatModel(provider: .local, model: "", env: [:], local: local, purpose: .summary) as? OllamaChat)
        XCTAssertTrue(cleanup.skipIfNotLoaded)
        XCTAssertFalse(summary.skipIfNotLoaded, "a meeting summary can wait for the load")
    }

    func testCustomServerOverPlainHTTPIsRefused() {
        var config = Config()
        config.cleanup.provider = .custom
        config.cleanup.baseURL = "http://my-server.example.com/v1"
        XCTAssertThrowsError(try config.makeCleaner(env: [:])) { error in
            XCTAssertEqual(error as? SetupError, .insecureBaseURL("http://my-server.example.com/v1"))
        }
        config.cleanup.baseURL = "http://localhost:8080/v1"
        XCTAssertNoThrow(try config.makeCleaner(env: [:]))
    }

    func testComposeUsesTheCustomServerAndKey() throws {
        var config = Config()
        config.compose.provider = .custom
        config.cleanup.baseURL = "https://llm.example.com/v1"
        let chat = try XCTUnwrap(try config.makeComposer(env: ["CLEANUP_API_KEY": " k "], local: nil)?.chat as? OpenAICompatibleChat)
        XCTAssertEqual(chat.baseURL.absoluteString, "https://llm.example.com/v1")
        XCTAssertEqual(chat.apiKey, "k")
        let keyless = try XCTUnwrap(try config.makeComposer(env: ["CLEANUP_API_KEY": "  "], local: nil)?.chat as? OpenAICompatibleChat)
        XCTAssertNil(keyless.apiKey)
    }
}

final class PipelineTests: XCTestCase {
    let speech: [Float] = (0..<16_000).map { sin(Float($0) / 10) * 0.2 }

    func testCleansTranscript() async throws {
        let pipeline = DictationPipeline(
            transcriber: FakeTranscriber(text: " um so I think we should, uh, ship it [BLANK_AUDIO] "),
            cleaner: FakeCleaner { _ in "\"So I think we should ship it.\"" },
            language: "en", prompt: nil)
        let result = try await pipeline.run(samples: speech, context: TargetContext())
        XCTAssertEqual(result.transcript, "um so I think we should, uh, ship it")
        XCTAssertEqual(result.text, "So I think we should ship it.")
        XCTAssertNil(result.cleanupProblem)
    }

    func testNoCleanerInsertsTranscript() async throws {
        let pipeline = DictationPipeline(transcriber: FakeTranscriber(text: "hello"), cleaner: nil, language: nil, prompt: nil)
        let result = try await pipeline.run(samples: speech, context: TargetContext())
        XCTAssertEqual(result.text, "hello")
    }

    func testCleanupFailureFallsBackToTranscript() async throws {
        struct Offline: Error {}
        let pipeline = DictationPipeline(transcriber: FakeTranscriber(text: "hello there how are you"),
                                         cleaner: FakeCleaner { _ in throw Offline() }, language: nil, prompt: nil)
        let result = try await pipeline.run(samples: speech, context: TargetContext())
        XCTAssertEqual(result.text, "hello there how are you")
        XCTAssertNotNil(result.cleanupProblem)
    }

    func testCleanupThatAnswersInsteadIsRejected() async throws {
        let pipeline = DictationPipeline(
            transcriber: FakeTranscriber(text: "what is the capital of France"),
            cleaner: FakeCleaner { _ in "The capital of France is Paris. It has been the capital since the 10th century and is known for the Eiffel Tower and the Louvre." },
            language: nil, prompt: nil)
        let result = try await pipeline.run(samples: speech, context: TargetContext())
        XCTAssertEqual(result.text, "what is the capital of France")
        XCTAssertEqual(result.cleanupProblem, "Cleanup ignored: output much longer than the dictation")
    }

    func testHallucinationYieldsNothing() async throws {
        let pipeline = DictationPipeline(transcriber: FakeTranscriber(text: " Thanks for watching!"),
                                         cleaner: FakeCleaner { _ in XCTFail("should not clean"); return "" },
                                         language: nil, prompt: nil)
        let result = try await pipeline.run(samples: speech, context: TargetContext())
        XCTAssertEqual(result.text, "")
    }

    func testThanksMadeUpFromNoiseInsertsNothing() async throws {
        // Held the key in a room with a fan, said nothing: louder than silence, so it was transcribed.
        let fan = noise(seconds: 1.5, rms: 0.005)
        XCTAssertFalse(Audio.isSilent(fan))
        let pipeline = DictationPipeline(transcriber: FakeTranscriber(text: " Thank you."), cleaner: nil, language: nil, prompt: nil)
        let result = try await pipeline.run(samples: fan, context: TargetContext())
        XCTAssertEqual(result.text, "")
        // Said out loud, it goes in.
        let said = try await pipeline.run(samples: noise(seconds: 0.5, rms: 0.005) + speech, context: TargetContext())
        XCTAssertEqual(said.text, "Thank you.")
    }

    func testLoopsAndPromptEchoesAreCleanedUp() async throws {
        let looping = DictationPipeline(transcriber: FakeTranscriber(text: " Let's go. Let's go. Let's go. Let's go."),
                                        cleaner: nil, language: nil, prompt: nil)
        let looped = try await looping.run(samples: speech, context: TargetContext())
        XCTAssertEqual(looped.text, "Let's go.")
        let echoing = DictationPipeline(transcriber: FakeTranscriber(text: " Kubernetes, Anthropic, Murmur."),
                                        cleaner: nil, language: nil, prompt: "Kubernetes, Anthropic, Murmur.")
        let echoed = try await echoing.run(samples: speech, context: TargetContext())
        XCTAssertEqual(echoed.text, "")
    }

    func testCleanupThatDropsAVocabularyTermIsIgnored() async throws {
        var pipeline = DictationPipeline(
            transcriber: FakeTranscriber(text: "so um we moved everything to Kubernetes last week"),
            cleaner: FakeCleaner { _ in "So we moved everything to communities last week." },
            language: nil, prompt: "Kubernetes.")
        pipeline.vocabulary = ["Kubernetes"]
        let result = try await pipeline.run(samples: speech, context: TargetContext())
        XCTAssertEqual(result.text, "so um we moved everything to Kubernetes last week")
        XCTAssertEqual(result.cleanupProblem, "Cleanup ignored: it dropped \u{201C}Kubernetes\u{201D}")
    }

    func testCleanupThatUndoesACorrectionIsFixedAndAccepted() async throws {
        var pipeline = DictationPipeline(
            transcriber: FakeTranscriber(text: "um open cloud code and run the tests"),
            cleaner: FakeCleaner { _ in "Open cloud code and run the tests." },
            language: nil, prompt: nil)
        pipeline.corrections = [Correction(heard: "cloud code", write: "Claude Code")]
        pipeline.vocabulary = ["Claude Code"]
        let result = try await pipeline.run(samples: speech, context: TargetContext())
        XCTAssertEqual(result.transcript, "um open Claude Code and run the tests")
        XCTAssertEqual(result.text, "Open Claude Code and run the tests.")
        XCTAssertNil(result.cleanupProblem)
    }

    func testCancellingDuringCleanupThrows() async {
        let pipeline = DictationPipeline(
            transcriber: FakeTranscriber(text: "hello there how are you"),
            cleaner: FakeCleaner { _ in try await Task.sleep(nanoseconds: 5_000_000_000); return "Hello." },
            language: nil, prompt: nil)
        let task = Task { try await pipeline.run(samples: speech, context: TargetContext()) }
        try? await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testConfigBuildsPipeline() throws {
        var config = Config()
        config.transcription.language = "auto"
        config.transcription.vocabulary = ["Murmur", "", "whisper.cpp"]
        let pipeline = try DictationPipeline(config: config, env: ["GROQ_API_KEY": "g"])
        XCTAssertNil(pipeline.language)
        XCTAssertEqual(pipeline.prompt, "Murmur, whisper.cpp.")
        XCTAssertEqual(pipeline.cleaner?.name, "Groq llama-3.3-70b-versatile")
    }

    func testOnlyCleanModeGetsACleaner() throws {
        let env = ["GROQ_API_KEY": "g"]
        XCTAssertNotNil(try DictationPipeline(config: Config(), env: env, mode: .clean).cleaner)
        XCTAssertNil(try DictationPipeline(config: Config(), env: env, mode: .dictate).cleaner)
        XCTAssertNil(try DictationPipeline(config: Config(), env: env, mode: .compose).cleaner)
        XCTAssertNil(try DictationPipeline(config: Config(), env: env, mode: .edit).cleaner)
    }

    func testReportsTimings() async throws {
        let pipeline = DictationPipeline(transcriber: FakeTranscriber(text: "hello there how are you"),
                                         cleaner: FakeCleaner { _ in "Hello there, how are you?" }, language: nil, prompt: nil)
        let result = try await pipeline.run(samples: [Float](repeating: 0.1, count: 16_000), context: TargetContext())
        XCTAssertGreaterThanOrEqual(result.transcribeSeconds, 0)
        XCTAssertNotNil(result.cleanupSeconds)
        let raw = DictationPipeline(transcriber: FakeTranscriber(text: "hi"), cleaner: nil, language: nil, prompt: nil)
        let rawResult = try await raw.run(samples: [0.1], context: TargetContext())
        XCTAssertNil(rawResult.cleanupSeconds)
    }

    func testSaysWhenCleanupStarts() async throws {
        let calls = Counter()
        let clean = DictationPipeline(transcriber: FakeTranscriber(text: "hello there how are you"),
                                      cleaner: FakeCleaner { _ in "Hello there, how are you?" }, language: nil, prompt: nil)
        _ = try await clean.run(samples: [0.1, 0.2], context: TargetContext()) { _ = calls.next() }
        XCTAssertEqual(calls.next(), 2, "called once")
        let raw = DictationPipeline(transcriber: FakeTranscriber(text: "hello"), cleaner: nil, language: nil, prompt: nil)
        _ = try await raw.run(samples: [0.1], context: TargetContext()) { _ = calls.next() }
        XCTAssertEqual(calls.next(), 3, "no cleanup, no call")
    }

    func testReadableFailures() {
        XCTAssertTrue(DictationPipeline.describeCleanupFailure(URLError(.timedOut)).hasPrefix("Cleanup took longer"))
        XCTAssertTrue(DictationPipeline.describeCleanupFailure(ChatError.modelNotLoaded("qwen3:4b")).hasPrefix("qwen3:4b was still loading"))
        XCTAssertFalse(DictationPipeline.describeCleanupFailure(URLError(.timedOut)).contains("NSURLErrorDomain"))
    }
}

final class PipelineCommandTests: XCTestCase {
    private func run(_ heard: String, commands: Bool = true) async throws -> PipelineResult {
        let cleaner = FakeCleaner { _ in "CLEANED" }
        let pipeline = DictationPipeline(transcriber: FakeTranscriber(text: heard), cleaner: cleaner, language: nil, prompt: nil,
                                         snippets: [Snippet(say: "sign off", insert: "Best,\nAlex")], voiceCommands: commands)
        return try await pipeline.run(samples: [Float](repeating: 0.1, count: 16000), context: TargetContext())
    }

    func testSnippetSkipsCleanup() async throws {
        let result = try await run("Sign off.")
        XCTAssertEqual(result.text, "Best,\nAlex")
        XCTAssertEqual(result.command, .snippet)
        XCTAssertNil(result.cleanupSeconds)
    }

    func testScratchAndUndo() async throws {
        let scratched = try await run("Meet at three, scratch that.")
        XCTAssertEqual(scratched.command, .scratched)
        XCTAssertEqual(scratched.text, "")
        let undo = try await run("Scratch that.")
        XCTAssertEqual(undo.command, .undo)
    }

    func testComposeIgnoresCommands() async throws {
        let result = try await run("Meet at three, scratch that.", commands: false)
        XCTAssertNil(result.command)
        XCTAssertEqual(result.text, "CLEANED")
    }

    func testOnlyDictateAndCleanGetVoiceCommands() throws {
        var config = Config()
        config.transcription.engine = .groq
        config.snippets = [Snippet(say: "a", insert: "b")]
        let env = ["GROQ_API_KEY": "k"]
        XCTAssertTrue(try DictationPipeline(config: config, env: env, mode: .dictate).voiceCommands)
        XCTAssertTrue(try DictationPipeline(config: config, env: env, mode: .clean).voiceCommands)
        XCTAssertFalse(try DictationPipeline(config: config, env: env, mode: .compose).voiceCommands)
        XCTAssertFalse(try DictationPipeline(config: config, env: env, mode: .edit).voiceCommands)
        XCTAssertEqual(try DictationPipeline(config: config, env: env).snippets, config.snippets)
    }
}
