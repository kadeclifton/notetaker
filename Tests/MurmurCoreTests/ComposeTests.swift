import XCTest
@testable import MurmurCore

final class ComposeStyleTests: XCTestCase {
    func testSpokenCues() {
        XCTAssertEqual(ComposeStyle.spokenCue(in: "As bullet points: we need milk, eggs and a new plan for Q4."), .bullets)
        XCTAssertEqual(ComposeStyle.spokenCue(in: "Okay so make this an email to Sam saying the launch moves to Friday"), .email)
        XCTAssertEqual(ComposeStyle.spokenCue(in: "Write an email to the team about the offsite"), .email)
        XCTAssertEqual(ComposeStyle.spokenCue(in: "Turn this into a Slack message for Dana, the build is green"), .message)
        XCTAssertEqual(ComposeStyle.spokenCue(in: "I want Claude to refactor the parser, keep the API, add tests. Write it as a prompt."), .prompt)
        let long = Array(repeating: "and then we talked about the budget", count: 10).joined(separator: " ")
        XCTAssertEqual(ComposeStyle.spokenCue(in: long + " put that in bullet points please"), .bullets, "at the end")
        XCTAssertNil(ComposeStyle.spokenCue(in: long))
        XCTAssertNil(ComposeStyle.spokenCue(in: "He said in a message yesterday that the email server was down"),
                     "mentioning messages and email is not asking for one")
        XCTAssertNil(ComposeStyle.spokenCue(in: long + " email " + long), "only near the start and end")
    }

    func testAppsAndPages() {
        XCTAssertEqual(ComposeStyle.forApp(TargetContext(appName: "Slack")), .message)
        XCTAssertEqual(ComposeStyle.forApp(TargetContext(appName: "Mail")), .email)
        XCTAssertEqual(ComposeStyle.forApp(TargetContext(appName: "Notion")), .document)
        XCTAssertEqual(ComposeStyle.forApp(TargetContext(appName: "Cursor")), .prompt)
        XCTAssertEqual(ComposeStyle.forApp(TargetContext(appName: "Google Chrome", windowTitle: "Inbox (3) - me@x.com - Gmail")), .email)
        XCTAssertEqual(ComposeStyle.forApp(TargetContext(appName: "Safari", windowTitle: "ChatGPT")), .prompt)
        XCTAssertNil(ComposeStyle.forApp(TargetContext(appName: "Finder")))
        XCTAssertNil(ComposeStyle.forApp(TargetContext()))
    }

    func testResolveOrder() {
        let slack = TargetContext(appName: "Slack")
        XCTAssertEqual(ComposeStyle.resolve(chosen: nil, transcript: "hey so", context: slack, defaultStyle: .auto).style, .message)
        XCTAssertEqual(ComposeStyle.resolve(chosen: nil, transcript: "hey so", context: slack, defaultStyle: .auto).source, .app("Slack"))
        XCTAssertEqual(ComposeStyle.resolve(chosen: nil, transcript: "as bullet points, a b c", context: slack, defaultStyle: .auto).style, .bullets)
        XCTAssertEqual(ComposeStyle.resolve(chosen: .email, transcript: "as bullet points", context: slack, defaultStyle: .auto).style, .email)
        XCTAssertEqual(ComposeStyle.resolve(chosen: nil, transcript: "hey", context: slack, defaultStyle: .document).source, .setting)
        let nothing = ComposeStyle.resolve(chosen: nil, transcript: "hey", context: TargetContext(), defaultStyle: .auto)
        XCTAssertEqual(nothing.style, .auto)
        XCTAssertEqual(nothing.source, .fallback)
    }

    func testPrompts() {
        let system = ComposePrompt.system(style: .bullets, extraInstructions: "British spelling.")
        XCTAssertTrue(system.contains("Format: A bulleted list"))
        XCTAssertTrue(system.hasSuffix("British spelling."))
        XCTAssertTrue(system.contains("never answer it"))
        XCTAssertEqual(ComposePrompt.user("hi", context: TargetContext(appName: "Chrome", windowTitle: "Gmail")),
                       "It will be pasted into Chrome (window: \"Gmail\").\n\n<transcript>\nhi\n</transcript>")
        XCTAssertEqual(ComposePrompt.user("hi", context: TargetContext()), "<transcript>\nhi\n</transcript>")
    }
}

final class ComposerTests: XCTestCase {
    func testStreamsTheWholeTextSoFar() async throws {
        let client = FakeHTTPClient { _ in
            (200, [#"{"message":{"content":"Hi Sam,"},"done":false}"#,
                   #"{"message":{"content":"\n\nThe launch"},"done":false}"#,
                   #"{"message":{"content":" moves to Friday."},"done":false}"#,
                   #"{"message":{"content":""},"done":true}"#].joined(separator: "\n"))
        }
        let chat = OllamaChat(model: "qwen3:30b", client: client, thinkingModels: ThinkingModels(defaults: nil))
        let composer = Composer(chat: chat)
        let updates = try await collect(composer.write("so um tell sam", style: .email, context: TargetContext(appName: "Mail")))
        XCTAssertEqual(updates, ["Hi Sam,", "Hi Sam,\n\nThe launch", "Hi Sam,\n\nThe launch moves to Friday."])
        let body = jsonBody(try XCTUnwrap(client.requests.first))
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual(body["think"] as? Bool, false)
        XCTAssertEqual((body["options"] as? [String: Any])?["temperature"] as? Double, 0.3)
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertTrue(messages[0]["content"]?.contains("Format: An email") ?? false)
        XCTAssertTrue(messages[1]["content"]?.hasPrefix("It will be pasted into Mail.") ?? false)
    }

    func testOpenAICompatibleServerSentEvents() async throws {
        let client = FakeHTTPClient { _ in
            (200, [#"data: {"choices":[{"delta":{"role":"assistant"}}]}"#,
                   #"data: {"choices":[{"delta":{"content":"- Milk"}}]}"#,
                   ": keep-alive",
                   #"data: {"choices":[{"delta":{"content":"\n- Eggs"}}]}"#,
                   "data: [DONE]"].joined(separator: "\n"))
        }
        let chat = OpenAICompatibleChat(service: "Groq", baseURL: HostedAPI.groq.baseURL, apiKey: "g", model: "llama", client: client)
        let updates = try await collect(Composer(chat: chat).write("milk eggs", style: .bullets, context: TargetContext()))
        XCTAssertEqual(updates.last, "- Milk\n- Eggs")
        XCTAssertEqual(jsonBody(try XCTUnwrap(client.requests.first))["stream"] as? Bool, true)
    }

    func testModelsWithoutStreamingGiveOnePiece() async throws {
        let chat = FakeChat { _, _ in "<think>hmm</think>Done." }
        let updates = try await collect(Composer(chat: chat).write("x", style: .auto, context: TargetContext()))
        XCTAssertEqual(updates, ["Done."])
    }

    func testNothingWrittenIsAnError() async {
        let chat = FakeChat { _, _ in "<think>only thinking</think>  " }
        do {
            _ = try await collect(Composer(chat: chat).write("x", style: .auto, context: TargetContext()))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? ComposeError, .empty)
        }
    }

    func testStreamErrorsCarryTheMessage() async {
        let client = FakeHTTPClient { _ in (404, #"{"error":"model \"qwen3:30b\" not found, try pulling it first"}"#) }
        do {
            _ = try await collect(Composer(chat: OllamaChat(model: "qwen3:30b", client: client))
                .write("x", style: .auto, context: TargetContext()))
            XCTFail("expected an error")
        } catch let error as APIError {
            XCTAssertEqual(error.status, 404)
            XCTAssertTrue(error.message.contains("try pulling it first"))
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testOlderOllamaStreamsWithoutTheThinkFlag() async throws {
        let calls = Counter()
        let client = FakeHTTPClient { _ in
            if calls.next() == 1 { return (400, #"{"error":"invalid option: think"}"#) }
            return (200, #"{"message":{"content":"Hi."},"done":true}"#)
        }
        let updates = try await collect(Composer(chat: OllamaChat(model: "qwen3:8b", client: client))
            .write("x", style: .auto, context: TargetContext()))
        XCTAssertEqual(updates, ["Hi."])
        XCTAssertNil(jsonBody(client.requests[1])["think"])
    }
}
