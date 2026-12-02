import XCTest
@testable import MurmurCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class LocalLLMTests: XCTestCase {
    let ollama = LocalLLM(server: "Ollama", baseURL: URL(string: "http://127.0.0.1:11434/v1")!,
                          models: ["nomic-embed-text:latest", "deepseek-r1:14b", "llama3.2:3b", "qwen3:8b"])

    func testPicksPreferredChatModel() {
        XCTAssertEqual(ollama.pickModel(), "qwen3:8b")
        XCTAssertEqual(ollama.pickModel(preferred: "llama3.2:3b"), "llama3.2:3b")
        let odd = LocalLLM(server: "LM Studio", baseURL: ollama.baseURL, models: ["text-embedding-bge", "some-custom-model"])
        XCTAssertEqual(odd.pickModel(), "some-custom-model")
        let embeddingsOnly = LocalLLM(server: "Ollama", baseURL: ollama.baseURL, models: ["nomic-embed-text"])
        XCTAssertNil(embeddingsOnly.pickModel())
    }

    func testDetectsOllama() async {
        let client = FakeHTTPClient { request in
            if request.url?.absoluteString == "http://127.0.0.1:11434/api/tags" {
                return (200, #"{"models":[{"name":"llama3.2:3b","size":2019393189}]}"#)
            }
            throw URLError(.cannotConnectToHost)
        }
        let found = await LocalLLM.detect(client: client)
        XCTAssertEqual(found, LocalLLM(server: "Ollama", baseURL: URL(string: "http://127.0.0.1:11434/v1")!,
                                       models: ["llama3.2:3b"], sizes: ["llama3.2:3b": 2_019_393_189]))
    }

    func testFallsBackToLMStudio() async {
        let client = FakeHTTPClient { request in
            if request.url?.absoluteString == "http://127.0.0.1:1234/v1/models" {
                return (200, #"{"data":[{"id":"qwen2.5-7b-instruct","object":"model"}]}"#)
            }
            throw URLError(.cannotConnectToHost)
        }
        let found = await LocalLLM.detect(client: client)
        XCTAssertEqual(found?.server, "LM Studio")
        XCTAssertEqual(found?.models, ["qwen2.5-7b-instruct"])
    }

    func testPrefersOllamaWhenBothRun() async {
        let client = FakeHTTPClient { request in
            switch request.url?.absoluteString {
            case "http://127.0.0.1:11434/api/tags"?: return (200, #"{"models":[{"name":"llama3.2:3b"}]}"#)
            case "http://127.0.0.1:1234/v1/models"?: return (200, #"{"data":[{"id":"qwen2.5-7b-instruct"}]}"#)
            default: throw URLError(.cannotConnectToHost)
            }
        }
        let found = await LocalLLM.detect(client: client)
        XCTAssertEqual(found?.server, "Ollama")
    }

    func testNothingRunning() async {
        let client = FakeHTTPClient { _ in throw URLError(.cannotConnectToHost) }
        let found = await LocalLLM.detect(client: client)
        XCTAssertNil(found)
    }
}

final class LocalModelChoiceTests: XCTestCase {
    let url = URL(string: "http://127.0.0.1:11434/v1")!

    func testBigCodeModelIsNotUsedForCleanup() throws {
        let only = LocalLLM(server: "Ollama", baseURL: url, models: ["qwen3-coder:30b"], sizes: ["qwen3-coder:30b": 18_556_700_000])
        XCTAssertNil(only.pickModel(for: .cleanup), "too big and a code model: dictation would crawl")
        XCTAssertEqual(only.pickModel(for: .summary), "qwen3-coder:30b", "fine for a once-per-meeting summary")
        XCTAssertNil(try Config().makeCleaner(env: [:], local: only), "auto skips cleanup rather than slowing dictation")
        var forced = Config()
        forced.cleanup.provider = .local
        XCTAssertEqual(try forced.makeCleaner(env: [:], local: only)?.name, "Ollama qwen3-coder:30b",
                       "asking for local explicitly still uses what is there")
    }

    func testCleanupPicksTheSmallGeneralModel() {
        let mix = LocalLLM(server: "Ollama", baseURL: url,
                           models: ["qwen3-coder:30b", "qwen3:14b", "qwen3:4b", "llama3.2:3b"],
                           sizes: ["qwen3-coder:30b": 18_000_000_000, "qwen3:14b": 9_300_000_000,
                                   "qwen3:4b": 2_600_000_000, "llama3.2:3b": 2_000_000_000])
        XCTAssertEqual(mix.pickModel(for: .cleanup), "qwen3:4b")
        XCTAssertEqual(mix.pickModel(for: .summary), "qwen3:14b")
    }

    func testSizeFromTheNameWhenTheServerDoesNotSay() {
        let lmStudio = LocalLLM(server: "LM Studio", baseURL: url, models: ["qwen2.5-32b-instruct", "qwen2.5-7b-instruct"])
        XCTAssertEqual(lmStudio.pickModel(for: .cleanup), "qwen2.5-7b-instruct")
        XCTAssertEqual(lmStudio.pickModel(for: .summary), "qwen2.5-32b-instruct")
        XCTAssertEqual(LocalLLM.parameterBillions(in: "llama3.2:3b"), 3)
        XCTAssertEqual(LocalLLM.parameterBillions(in: "qwen2.5-7b-instruct"), 7)
        XCTAssertEqual(LocalLLM.parameterBillions(in: "qwen3-coder:30b"), 30)
        XCTAssertNil(LocalLLM.parameterBillions(in: "phi3"))
    }

    func testUnknownFamiliesStillGetTheBiggestModel() {
        let other = LocalLLM(server: "Ollama", baseURL: url, models: ["granite3.3:2b", "command-r:35b", "olmo2:13b"])
        XCTAssertEqual(other.pickModel(for: .summary), "command-r:35b", "not just the first one listed")
        XCTAssertEqual(other.pickModel(for: .cleanup), "granite3.3:2b")
    }
}

final class ComposeModelChoiceTests: XCTestCase {
    let gb: Int64 = 1_000_000_000
    var local: LocalLLM {
        LocalLLM(server: "Ollama", baseURL: URL(string: "http://127.0.0.1:11434/v1")!,
                 models: ["qwen3:4b", "qwen3:30b", "qwen3-coder:30b", "nomic-embed-text"],
                 sizes: ["qwen3:4b": 2_600_000_000, "qwen3:30b": 18_600_000_000, "qwen3-coder:30b": 18_600_000_000,
                         "nomic-embed-text": 274_000_000])
    }

    func testBiggestGeneralModelThatFits() {
        XCTAssertEqual(local.pickModel(for: .compose, memoryBytes: 36 * gib), "qwen3:30b")
        XCTAssertEqual(local.pickModel(for: .compose, memoryBytes: 16 * gib), "qwen3:4b", "a 16 GB Air gets the small one")
        XCTAssertEqual(local.pickModel(preferred: "qwen3:30b", for: .compose, memoryBytes: 8 * gib), "qwen3:30b", "a pinned model wins")
        let onlyBig = LocalLLM(server: "Ollama", baseURL: local.baseURL, models: ["qwen3:30b", "llama3.1:70b"],
                               sizes: ["qwen3:30b": 18_600_000_000, "llama3.1:70b": 40 * gb])
        XCTAssertEqual(onlyBig.pickModel(for: .compose, memoryBytes: 8 * gib), "qwen3:30b", "nothing fits: the smallest")
    }

    func testSuggestionsByMemory() {
        XCTAssertEqual(LocalLLM.suggestedComposeModel(memoryBytes: 8 * gib), "qwen3:4b")
        XCTAssertEqual(LocalLLM.suggestedComposeModel(memoryBytes: 16 * gib), "qwen3:8b")
        XCTAssertEqual(LocalLLM.suggestedComposeModel(memoryBytes: 24 * gib), "qwen3:14b")
        XCTAssertEqual(LocalLLM.suggestedComposeModel(memoryBytes: 32 * gib), "qwen3:30b")
        XCTAssertEqual(local.sizeDescription(of: "qwen3:30b"), "18.6 GB")
    }

    func testComposerUsesOllamaAndNeverSkips() throws {
        let composer = try XCTUnwrap(try Config().makeComposer(env: [:], local: local))
        let chat = try XCTUnwrap(composer.chat as? OllamaChat)
        XCTAssertFalse(chat.skipIfNotLoaded, "compose waits for the model to load")
        XCTAssertEqual(composer.timeout, 180)
        XCTAssertNil(try Config().makeComposer(env: [:], local: nil), "nothing to use")
        XCTAssertEqual(try Config().makeComposer(env: ["ANTHROPIC_API_KEY": "a"], local: nil)?.name, "Anthropic claude-haiku-4-5")
    }
}

final class ThinkingPreferenceTests: XCTestCase {
    func testNonThinkingBuildsWinWhenThereIsAChoice() {
        let local = LocalLLM(server: "Ollama", baseURL: URL(string: "http://127.0.0.1:11434/v1")!,
                             models: ["qwen3:30b-a3b-thinking-2507-q4_K_M", "qwen3:30b-a3b-instruct-2507-q4_K_M", "qwen3:4b"],
                             sizes: ["qwen3:30b-a3b-thinking-2507-q4_K_M": 18_600_000_000,
                                     "qwen3:30b-a3b-instruct-2507-q4_K_M": 18_600_000_000, "qwen3:4b": 2_600_000_000])
        XCTAssertEqual(local.pickModel(for: .compose, memoryBytes: 36 * gib, thinking: ThinkingModels(defaults: nil)),
                       "qwen3:30b-a3b-instruct-2507-q4_K_M")
    }

    func testModelsSeenThinkingAreAvoided() {
        let thinking = ThinkingModels(defaults: nil)
        let local = LocalLLM(server: "Ollama", baseURL: URL(string: "http://127.0.0.1:11434/v1")!,
                             models: ["qwen3:30b", "qwen3:8b"], sizes: ["qwen3:30b": 18_600_000_000, "qwen3:8b": 5_200_000_000])
        XCTAssertEqual(local.pickModel(for: .compose, memoryBytes: 36 * gib, thinking: thinking), "qwen3:30b")
        thinking.insert("qwen3:30b")
        XCTAssertEqual(local.pickModel(for: .compose, memoryBytes: 36 * gib, thinking: thinking), "qwen3:8b")
        let onlyThinking = LocalLLM(server: "Ollama", baseURL: local.baseURL, models: ["qwen3:30b"], sizes: ["qwen3:30b": 18_600_000_000])
        XCTAssertEqual(onlyThinking.pickModel(for: .compose, memoryBytes: 36 * gib, thinking: thinking), "qwen3:30b",
                       "still used when it is all there is")
    }
}

final class KeepAliveTests: XCTestCase {
    func testRequestBody() throws {
        let request = LocalLLM.keepAliveRequest(model: "qwen3:4b", keepAlive: .oneHour)
        XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:11434/api/generate")
        XCTAssertEqual(request.httpMethod, "POST")
        let body = jsonBody(request)
        XCTAssertEqual(body["model"] as? String, "qwen3:4b")
        XCTAssertEqual(body["keep_alive"] as? String, "1h")
        XCTAssertNil(body["prompt"], "no prompt: just load and set the timer")
        XCTAssertEqual(jsonBody(LocalLLM.keepAliveRequest(model: "m", keepAlive: .always))["keep_alive"] as? Int, -1)
    }

    func testDefaultsAndTitles() {
        XCTAssertEqual(KeepAlive.default, .thirtyMinutes)
        XCTAssertEqual(KeepAlive(rawValue: "4h"), .fourHours)
        XCTAssertTrue(KeepAlive.allCases.allSatisfy { !$0.title.isEmpty })
    }
}
