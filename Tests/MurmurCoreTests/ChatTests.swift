import XCTest
@testable import MurmurCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class ChatTextTests: XCTestCase {
    func testVisibleText() {
        XCTAssertEqual(ChatText.visible("<think>planning"), "")
        XCTAssertEqual(ChatText.visible("<think>plan</think>\n\nHello"), "Hello")
        XCTAssertEqual(ChatText.visible("  Hello\n"), "Hello")
        XCTAssertEqual(ChatText.visible("<transcript>\nHello\n</transcript>"), "Hello")
        // A "thinking" build: its template opens the block, so only the closing tag arrives.
        XCTAssertEqual(ChatText.visible("Okay, the user wants me to transform…\nWait, keep \"Hopefully\".\n</think>\n\nThis is a test. Hopefully it works."),
                       "This is a test. Hopefully it works.")
        XCTAssertEqual(ChatText.visible("<think>a</think>draft </think> Final."), "Final.", "the last closing tag wins")
    }
}

final class OpenAICompatibleChatTests: XCTestCase {
    func testChatCompletionsRequest() async throws {
        let client = FakeHTTPClient { _ in (200, #"{"choices":[{"message":{"role":"assistant","content":"Hello, world."}}]}"#) }
        let cleaner = LLMCleaner(chat: OpenAICompatibleChat(service: "OpenAI", baseURL: HostedAPI.openAI.baseURL, apiKey: "sk",
                                                             model: "gpt-4.1-mini", client: client),
                                 extraInstructions: "Use British spelling.")
        let output = try await cleaner.clean("um hello world", context: TargetContext(appName: "Slack"))
        XCTAssertEqual(output, "Hello, world.")
        let request = try XCTUnwrap(client.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk")
        let body = jsonBody(request)
        XCTAssertEqual(body["model"] as? String, "gpt-4.1-mini")
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.map { $0["role"] }, ["system", "user"])
        XCTAssertTrue(messages[0]["content"]!.hasSuffix("- Use British spelling."))
        XCTAssertEqual(messages[1]["content"], "The text will be inserted into Slack.\n\n<transcript>\num hello world\n</transcript>")
    }

    func testQwen3AnswersDirectlyAndThinkingIsStripped() async throws {
        let client = FakeHTTPClient { _ in (200, #"{"choices":[{"message":{"content":"<think>\nhmm\n</think>\n\nHello."}}]}"#) }
        let chat = OpenAICompatibleChat(service: "Ollama", baseURL: URL(string: "http://127.0.0.1:11434/v1")!, apiKey: nil,
                                        model: "qwen3:8b", client: client)
        let reply = try await chat.complete(system: "s", user: "u", maxTokens: 10, timeout: 5)
        XCTAssertEqual(reply, "Hello.")
        let request = try XCTUnwrap(client.requests.first)
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        let messages = try XCTUnwrap(jsonBody(request)["messages"] as? [[String: String]])
        XCTAssertEqual(messages[1]["content"], "u\n/no_think")
    }

    func testCoderModelGetsNoThinkingSwitch() async throws {
        let client = FakeHTTPClient { _ in (200, #"{"choices":[{"message":{"content":"ok"}}]}"#) }
        let chat = OpenAICompatibleChat(service: "Ollama", baseURL: URL(string: "http://127.0.0.1:11434/v1")!, apiKey: nil,
                                        model: "qwen3-coder:30b", client: client)
        _ = try await chat.complete(system: "s", user: "u", maxTokens: 10, timeout: 5)
        let messages = try XCTUnwrap(jsonBody(try XCTUnwrap(client.requests.first))["messages"] as? [[String: String]])
        XCTAssertEqual(messages[1]["content"], "u")
    }

    func testParallelRequestsByWhereTheModelRuns() {
        XCTAssertEqual(OpenAICompatibleChat(service: "Groq", baseURL: HostedAPI.groq.baseURL, apiKey: "k", model: "m").parallelRequests, 3)
        XCTAssertEqual(OpenAICompatibleChat(service: "LM Studio", baseURL: LocalLLM.lmStudio.root, apiKey: nil, model: "m").parallelRequests, 1)
        XCTAssertEqual(OpenAICompatibleChat(service: "llama.cpp", baseURL: URL(string: "http://192.168.1.20:8080/v1")!,
                                            apiKey: nil, model: "m").parallelRequests, 1)
        XCTAssertEqual(AnthropicChat(apiKey: "k", model: "m").parallelRequests, 3)
        XCTAssertEqual(OllamaChat(model: "m").parallelRequests, 1)
    }
}

final class AnthropicChatTests: XCTestCase {
    func testAnthropicRequest() async throws {
        let client = FakeHTTPClient { _ in (200, #"{"content":[{"type":"text","text":"Hi there."}],"stop_reason":"end_turn"}"#) }
        let cleaner = LLMCleaner(chat: AnthropicChat(apiKey: "sk-ant", model: "claude-haiku-4-5", client: client))
        let output = try await cleaner.clean("uh hi there", context: TargetContext())
        XCTAssertEqual(output, "Hi there.")
        let request = try XCTUnwrap(client.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "sk-ant")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
        let body = jsonBody(request)
        XCTAssertEqual(body["model"] as? String, "claude-haiku-4-5")
        XCTAssertNotNil(body["system"] as? String)
        XCTAssertNotNil(body["max_tokens"] as? Int)
    }
}

final class OllamaChatTests: XCTestCase {
    func testSwitchesThinkingOffWithTheRealFlag() async throws {
        let client = FakeHTTPClient { _ in (200, #"{"model":"qwen3:4b","message":{"role":"assistant","content":"So I was thinking we could meet tomorrow at 3."},"done":true}"#) }
        let chat = OllamaChat(model: "qwen3:4b", client: client, thinkingModels: ThinkingModels(defaults: nil))
        let reply = try await chat.complete(system: "clean", user: "so um", maxTokens: 64, timeout: 5)
        XCTAssertEqual(reply, "So I was thinking we could meet tomorrow at 3.")
        let request = try XCTUnwrap(client.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:11434/api/chat")
        let body = jsonBody(request)
        XCTAssertEqual(body["think"] as? Bool, false)
        XCTAssertEqual(body["stream"] as? Bool, false)
        XCTAssertEqual((body["options"] as? [String: Any])?["num_predict"] as? Int, 64)
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.map { $0["content"] }, ["clean", "so um"], "no /no_think text added")
        XCTAssertNil((body["options"] as? [String: Any])?["num_ctx"], "Ollama's own context size unless asked")
    }

    func testAsksForTheContextASummaryNeeds() async throws {
        let client = FakeHTTPClient { _ in (200, #"{"message":{"content":"Notes."}}"#) }
        let chat = OllamaChat(model: "qwen3:14b", client: client, thinkingModels: ThinkingModels(defaults: nil),
                              contextTokens: 8192)
        _ = try await chat.complete(system: "s", user: "u", maxTokens: 2048, timeout: 5)
        let options = try XCTUnwrap(jsonBody(try XCTUnwrap(client.requests.first))["options"] as? [String: Any])
        XCTAssertEqual(options["num_ctx"] as? Int, 8192)
        XCTAssertEqual(options["num_predict"] as? Int, 2048)
    }

    func testSummariesOnOllamaGetALargerContextCleanupDoesNot() throws {
        let local = LocalLLM(server: "Ollama", baseURL: URL(string: "http://127.0.0.1:11434/v1")!,
                             models: ["llama3.2:3b", "qwen3:14b"])
        let summary = try XCTUnwrap(try Config().makeChatModel(provider: .local, model: "", env: [:], local: local,
                                                               purpose: .summary) as? OllamaChat)
        XCTAssertEqual(summary.contextTokens, MeetingSummarizer.contextTokens)
        // A part is about 4,000 tokens of transcript plus a 2,048-token reply.
        XCTAssertGreaterThanOrEqual(MeetingSummarizer.contextTokens, 3000 * 4 / 3 + 2048 + 500)
        let cleanup = try XCTUnwrap(try Config().makeChatModel(provider: .local, model: "", env: [:], local: local,
                                                               purpose: .cleanup) as? OllamaChat)
        XCTAssertNil(cleanup.contextTokens)
    }

    func testOlderOllamaWithoutTheFlag() async throws {
        let calls = Counter()
        let client = FakeHTTPClient { _ in
            if calls.next() == 1 { return (400, #"{"error":"invalid option: think"}"#) }
            return (200, #"{"message":{"content":"<think>x</think>Hi."}}"#)
        }
        let reply = try await OllamaChat(model: "qwen3:4b", client: client, thinkingModels: ThinkingModels(defaults: nil))
            .complete(system: "s", user: "u", maxTokens: 8, timeout: 5)
        XCTAssertEqual(reply, "Hi.")
        XCTAssertEqual(client.requests.count, 2)
        XCTAssertNil(jsonBody(client.requests[1])["think"])
    }

    func testAnErrorPartwayThroughTheReply() async {
        let client = FakeHTTPClient { _ in
            (200, [#"{"message":{"content":"Hi"},"done":false}"#, #"{"error":"out of memory"}"#].joined(separator: "\n"))
        }
        let chat = OllamaChat(model: "qwen3:30b", client: client, thinkingModels: ThinkingModels(defaults: nil))
        do {
            _ = try await collect(chat.stream(system: "s", user: "u", maxTokens: 8, temperature: 0, timeout: 5))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? ChatError, .failedWhileWriting(service: "Ollama", message: "out of memory"))
            XCTAssertEqual((error as? ChatError)?.description, "Ollama stopped while writing: out of memory")
        }
    }
}

final class ThinkingModelTests: XCTestCase {
    func testReasoningWithoutAnOpeningTagIsNotInserted() async throws {
        let client = FakeHTTPClient { _ in
            (200, [#"{"message":{"content":"Okay, the user wants"},"done":false}"#,
                   #"{"message":{"content":" a test.\n</think>\n\n"},"done":false}"#,
                   #"{"message":{"content":"This is a test."},"done":false}"#,
                   #"{"message":{"content":""},"done":true}"#].joined(separator: "\n"))
        }
        let thinking = ThinkingModels(defaults: nil)
        let chat = OllamaChat(model: "qwen3:30b-thinking-test", client: client, thinkingModels: thinking)
        let updates = try await collect(Composer(chat: chat).write("x", style: .auto, context: TargetContext()))
        XCTAssertEqual(updates.last, "This is a test.")
        XCTAssertEqual(jsonBody(client.requests[0])["think"] as? Bool, false)

        // Seen reasoning anyway: next time Ollama is asked to separate it.
        XCTAssertTrue(thinking.contains("qwen3:30b-thinking-test"))
        _ = try await collect(Composer(chat: chat).write("x", style: .auto, context: TargetContext()))
        XCTAssertEqual(jsonBody(client.requests[1])["think"] as? Bool, true)
    }

    func testSeparatedReasoningIsIgnored() async throws {
        let thinking = ThinkingModels(defaults: nil)
        thinking.insert("qwen3:30b-thinking-test")
        let client = FakeHTTPClient { _ in
            (200, [#"{"message":{"thinking":"Okay, the user","content":""},"done":false}"#,
                   #"{"message":{"thinking":" wants a test.","content":""},"done":false}"#,
                   #"{"message":{"content":"This is a test."},"done":false}"#,
                   #"{"message":{"content":""},"done":true}"#].joined(separator: "\n"))
        }
        let chat = OllamaChat(model: "qwen3:30b-thinking-test", client: client, thinkingModels: thinking)
        let updates = try await collect(Composer(chat: chat).write("x", style: .auto, context: TargetContext()))
        XCTAssertEqual(updates, ["This is a test."])
    }

    func testCleanupStripsItToo() async throws {
        let client = FakeHTTPClient { _ in (200, #"{"message":{"content":"Reasoning here.\n</think>\nHi there."}}"#) }
        let thinking = ThinkingModels(defaults: nil)
        let chat = OllamaChat(model: "qwen3:30b-thinking-test", client: client, thinkingModels: thinking)
        let reply = try await chat.complete(system: "s", user: "u", maxTokens: 8, timeout: 5)
        XCTAssertEqual(reply, "Hi there.")
        XCTAssertTrue(thinking.contains("qwen3:30b-thinking-test"))
        XCTAssertFalse(thinking.contains("qwen3:4b"), "other models keep thinking off")
    }

    func testRememberedAcrossLaunches() throws {
        let suite = "murmur-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        ThinkingModels(defaults: defaults).insert("qwen3:30b")
        XCTAssertTrue(ThinkingModels(defaults: defaults).contains("qwen3:30b"))
        XCTAssertFalse(ThinkingModels(defaults: nil).contains("qwen3:30b"))
    }
}

final class OllamaLoadedTests: XCTestCase {
    func chat(_ ps: @escaping @Sendable () -> (Int, String)) -> (OllamaChat, FakeHTTPClient) {
        let client = FakeHTTPClient { request in
            if request.url?.path == "/api/ps" { return ps() }
            return (200, #"{"message":{"content":"Hello."}}"#)
        }
        return (OllamaChat(model: "qwen3:4b", client: client, skipIfNotLoaded: true), client)
    }

    func testSkipsWhileTheModelIsLoading() async {
        let (ollama, client) = chat { (200, #"{"models":[{"name":"qwen3-coder:30b","model":"qwen3-coder:30b"}]}"#) }
        do {
            _ = try await ollama.complete(system: "s", user: "u", maxTokens: 8, timeout: 10)
            XCTFail("expected a skip")
        } catch {
            XCTAssertEqual(error as? ChatError, .modelNotLoaded("qwen3:4b"))
        }
        XCTAssertEqual(client.requests.count, 1, "no chat request that would wait for the load")
    }

    func testRunsWhenLoaded() async throws {
        let (ollama, _) = chat { (200, #"{"models":[{"name":"qwen3:4b","model":"qwen3:4b"}]}"#) }
        let reply = try await ollama.complete(system: "s", user: "u", maxTokens: 8, timeout: 10)
        XCTAssertEqual(reply, "Hello.")
    }

    func testRunsWhenOllamaCannotSay() async throws {
        let (ollama, _) = chat { (404, "not found") }
        let reply = try await ollama.complete(system: "s", user: "u", maxTokens: 8, timeout: 10)
        XCTAssertEqual(reply, "Hello.")
    }

    func testLatestTagMatches() async {
        let client = FakeHTTPClient { _ in (200, #"{"models":[{"name":"llama3.2:latest","model":"llama3.2:latest"}]}"#) }
        let loaded = await OllamaChat(model: "llama3.2", client: client).isLoaded()
        XCTAssertEqual(loaded, true)
    }
}
