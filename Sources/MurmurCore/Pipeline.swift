import Foundation

/// A hosted API: where it lives and which `.env` key unlocks it.
public struct HostedAPI: Sendable, Equatable {
    public let name: String
    public let baseURL: URL
    public let keyName: String

    public static let groq = HostedAPI(name: "Groq", baseURL: URL(string: "https://api.groq.com/openai/v1")!, keyName: "GROQ_API_KEY")
    public static let openAI = HostedAPI(name: "OpenAI", baseURL: URL(string: "https://api.openai.com/v1")!, keyName: "OPENAI_API_KEY")
    public static let anthropic = HostedAPI(name: "Anthropic", baseURL: URL(string: "https://api.anthropic.com/v1")!, keyName: "ANTHROPIC_API_KEY")

    public func key(in env: [String: String]) -> String? {
        guard let value = env[keyName]?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        return value
    }

    func requireKey(in env: [String: String]) throws -> String {
        guard let key = key(in: env) else { throw SetupError.missingKey(keyName) }
        return key
    }
}

extension ChatProvider {
    public var hostedAPI: HostedAPI? {
        switch self {
        case .groq: return .groq
        case .openai: return .openAI
        case .anthropic: return .anthropic
        case .auto, .local, .custom: return nil
        }
    }

    public var defaultModel: String {
        switch self {
        case .groq: return "llama-3.3-70b-versatile"
        case .openai: return "gpt-4.1-mini"
        case .anthropic: return "claude-haiku-4-5"
        case .custom: return "llama3.2"
        case .auto, .local: return ""
        }
    }
}

public enum SetupError: Error, CustomStringConvertible, Equatable {
    case missingKey(String)
    case badBaseURL(String)
    case insecureBaseURL(String)
    case noLocalLLM

    public var description: String {
        switch self {
        case let .missingKey(name):
            return "\(name) is not set. Add it to the API keys file (Settings → About → Open API Keys), or pick another provider."
        case let .badBaseURL(value):
            return "cleanup.baseURL \"\(value)\" is not a valid URL."
        case let .insecureBaseURL(value):
            return "cleanup.baseURL \"\(value)\" sends your text unencrypted over the internet. Use https://, or a server on this Mac or your home network."
        case .noLocalLLM:
            return "No Ollama or LM Studio with a chat model is running on this Mac. Start one, or pick another provider."
        }
    }
}

extension Config {
    /// Builds the transcriber the settings ask for, using API keys from `env`.
    public func makeTranscriber(env: [String: String], client: HTTPClient = URLSessionHTTPClient()) throws -> Transcriber {
        let t = transcription
        let api: HostedAPI?
        switch t.engine {
        case .auto: api = [HostedAPI.groq, .openAI].first { $0.key(in: env) != nil }
        case .groq: api = .groq
        case .openai: api = .openAI
        case .local, .apple: api = nil
        }
        if t.engine == .apple {
            guard let make = SystemSpeech.makeTranscriber else { throw TranscriptionError.appleSpeechUnavailable }
            return make(t.language)
        }
        if let api {
            return WhisperAPITranscriber(service: api.name, baseURL: api.baseURL, apiKey: try api.requireKey(in: env),
                                         model: api == .groq ? t.groqModel : t.openaiModel,
                                         timeout: t.timeoutSeconds, client: client)
        }
        let model = AppPaths.resolve(t.whisperCpp.model)
        if t.whisperCpp.keepModelLoaded,
           let server = WhisperCppTranscriber.locateServer(configuredCli: t.whisperCpp.binary, environment: env) {
            let settings = WhisperServer.Settings(
                binary: server, model: model, port: WhisperServer.port(forSetting: t.whisperCpp.serverPort),
                threads: t.whisperCpp.threads > 0 ? t.whisperCpp.threads : WhisperCppTranscriber.defaultThreads,
                language: t.language.isEmpty ? "auto" : t.language.lowercased())
            return WhisperServerTranscriber(server: WhisperServer.shared(settings),
                                            modelName: ((model as NSString).lastPathComponent as NSString).deletingPathExtension,
                                            timeout: max(t.timeoutSeconds, 120), client: client)
        }
        guard let binary = WhisperCppTranscriber.locateBinary(configured: t.whisperCpp.binary, environment: env) else {
            throw TranscriptionError.whisperNotFound
        }
        return WhisperCppTranscriber(binary: binary, model: model, threads: t.whisperCpp.threads)
    }

    /// Builds the cleanup LLM, or nil when cleanup is off or `auto` finds nothing to use.
    public func makeCleaner(env: [String: String], local: LocalLLM? = nil,
                            client: HTTPClient = URLSessionHTTPClient()) throws -> TextCleaner? {
        let c = cleanup
        guard c.enabled,
              let chat = try makeChatModel(provider: c.provider, model: c.model, env: env, local: local, client: client)
        else { return nil }
        return LLMCleaner(chat: chat, timeout: c.timeoutSeconds, extraInstructions: c.extraInstructions,
                          vocabulary: transcription.termsToKeep)
    }

    /// Builds the Compose writer, or nil when `auto` finds no model to use. Editing a selection
    /// uses the same model.
    public func makeComposer(env: [String: String], local: LocalLLM? = nil,
                             client: HTTPClient = URLSessionHTTPClient()) throws -> Composer? {
        let c = compose
        guard let chat = try makeChatModel(provider: c.provider, model: c.model, env: env, local: local,
                                           purpose: .compose, client: client) else { return nil }
        return Composer(chat: chat, timeout: c.timeoutSeconds, extraInstructions: c.extraInstructions)
    }

    /// Resolves a provider setting to a chat model. `local` is what `LocalLLM.detect` found, if
    /// anything. The `custom` provider uses `cleanup.baseURL` and `CLEANUP_API_KEY`, whichever job
    /// asks. Returns nil only for `auto` with nothing available.
    public func makeChatModel(provider: ChatProvider, model: String, env: [String: String], local: LocalLLM?,
                              purpose: LocalLLM.Purpose = .cleanup,
                              client: HTTPClient = URLSessionHTTPClient()) throws -> ChatModel? {
        guard let provider = resolve(provider, model: model, env: env, local: local, purpose: purpose) else { return nil }
        let modelName = model.isEmpty ? provider.defaultModel : model

        switch provider {
        case .groq, .openai:
            let api: HostedAPI = provider == .groq ? .groq : .openAI
            return OpenAICompatibleChat(service: api.name, baseURL: api.baseURL, apiKey: try api.requireKey(in: env),
                                        model: modelName, client: client)
        case .anthropic:
            let api = HostedAPI.anthropic
            return AnthropicChat(apiKey: try api.requireKey(in: env), model: modelName, baseURL: api.baseURL, client: client)
        case .custom:
            let base = cleanup.baseURL.isEmpty ? "http://localhost:11434/v1" : cleanup.baseURL
            guard let url = URL(string: base), url.scheme != nil else { throw SetupError.badBaseURL(base) }
            guard NetworkSafety.isAllowed(url) else { throw SetupError.insecureBaseURL(base) }
            let key = env["CLEANUP_API_KEY"]?.trimmingCharacters(in: .whitespaces)
            return OpenAICompatibleChat(service: url.host ?? "custom", baseURL: url, apiKey: key?.isEmpty == false ? key : nil,
                                        model: modelName, client: client)
        case .local, .auto:
            // `resolve` never returns `auto`. Asked for local explicitly: take the best there is,
            // even if it is big or a code model.
            guard let local, let picked = local.pickModel(preferred: model, for: purpose)
                    ?? local.pickModel(preferred: model, for: .summary) else { throw SetupError.noLocalLLM }
            if local.isOllama {
                return OllamaChat(model: picked, client: client, skipIfNotLoaded: purpose == .cleanup,
                                  contextTokens: purpose == .summary ? MeetingSummarizer.contextTokens : nil)
            }
            return OpenAICompatibleChat(service: local.server, baseURL: local.baseURL, apiKey: nil, model: picked, client: client)
        }
    }

    /// The provider `auto` stands for: a pinned model that Ollama or LM Studio has runs there;
    /// otherwise the first hosted API with a key, then a local model. Nil when there is nothing.
    /// Any other provider is returned as it is.
    func resolve(_ provider: ChatProvider, model: String, env: [String: String], local: LocalLLM?,
                 purpose: LocalLLM.Purpose) -> ChatProvider? {
        guard provider == .auto else { return provider }
        if !model.isEmpty, let local, local.models.contains(model) || local.models.contains(model + ":latest") {
            return .local
        }
        if let hosted = [ChatProvider.groq, .openai, .anthropic].first(where: { $0.hostedAPI?.key(in: env) != nil }) {
            return hosted
        }
        return local?.pickModel(preferred: model, for: purpose) != nil ? .local : nil
    }
}

public struct PipelineResult: Sendable, Equatable {
    /// What the speech engine heard, after dropping non-speech markers.
    public var transcript: String
    /// What gets inserted.
    public var text: String
    /// Set when cleanup was attempted but its output was not used.
    public var cleanupProblem: String?
    /// How long each step took, for the menu's "Last dictation" line.
    public var transcribeSeconds: TimeInterval = 0
    public var cleanupSeconds: TimeInterval?
    /// Set when what was said was a command to Murmur rather than text.
    public var command: SpokenCommand?
}

/// Things said to Murmur instead of dictated.
public enum SpokenCommand: Sendable, Equatable {
    /// "Scratch that" on its own: take back the last dictation.
    case undo
    /// Ended in "scratch that": nothing is inserted.
    case scratched
    /// A snippet's phrase: its text is inserted as is.
    case snippet
}

/// Audio in, text out: transcribe, then clean up. Cancelling the task stops whichever step is running.
public struct DictationPipeline: Sendable {
    public var transcriber: Transcriber
    public var cleaner: TextCleaner?
    public var language: String?
    public var prompt: String?
    /// Phrases that insert saved text, used when `voiceCommands` is on.
    public var snippets: [Snippet]
    /// Whether snippets, "scratch that" and "new line" are obeyed. Only dictate and clean do;
    /// Compose and Edit read everything as it was said.
    public var voiceCommands: Bool
    /// "Always write X as Y", applied to every transcript and to the cleaned-up text.
    public var corrections: [Correction] = []
    /// Names and terms cleanup must not drop: the vocabulary and what corrections write.
    public var vocabulary: [String] = []

    public init(transcriber: Transcriber, cleaner: TextCleaner?, language: String?, prompt: String?,
                snippets: [Snippet] = [], voiceCommands: Bool = false) {
        self.transcriber = transcriber
        self.cleaner = cleaner
        self.language = language
        self.prompt = prompt
        self.snippets = snippets
        self.voiceCommands = voiceCommands
    }

    /// Only `clean` gets a cleaner: `dictate` inserts what was heard, and `compose` and `edit` hand
    /// the transcript to a language model of their own.
    public init(config: Config, env: [String: String], local: LocalLLM? = nil, mode: DictationMode = .clean,
                client: HTTPClient = URLSessionHTTPClient()) throws {
        let language = config.transcription.language.trimmingCharacters(in: .whitespaces).lowercased()
        let vocabulary = config.transcription.vocabulary.filter { !$0.isEmpty }
        self.init(
            transcriber: try config.makeTranscriber(env: env, client: client),
            cleaner: mode == .clean ? try config.makeCleaner(env: env, local: local, client: client) : nil,
            language: language.isEmpty || language == "auto" ? nil : language,
            prompt: vocabulary.isEmpty ? nil : vocabulary.joined(separator: ", ") + ".",
            snippets: config.snippets,
            voiceCommands: mode == .dictate || mode == .clean
        )
        corrections = config.transcription.corrections
        self.vocabulary = config.transcription.termsToKeep
    }

    /// A sentence for the menu's "Last issue" line, not an NSError dump.
    static func describeCleanupFailure(_ error: Error) -> String {
        if let chat = error as? ChatError { return chat.description }
        if let url = error as? URLError {
            switch url.code {
            case .timedOut:
                return "Cleanup took longer than its time limit, so the raw text was inserted. A smaller model, or keeping it loaded, helps."
            case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet:
                return "Cleanup could not reach its model (\(url.localizedDescription)), so the raw text was inserted."
            default:
                break
            }
        }
        return "Cleanup failed, so the raw text was inserted: \(error)"
    }

    /// Phrases this short go in as heard: cleanup would only cost time.
    static let shortPhraseWords = 4

    /// - Parameters:
    ///   - incremental: pieces of a long recording already transcribed while it ran.
    ///   - onCleanupStarted: called once transcription is done and cleanup begins, so the pill can
    ///     say so. Not called when there is no cleanup.
    public func run(samples: [Float], incremental: IncrementalTranscription? = nil, context: TargetContext,
                    onCleanupStarted: (@Sendable () -> Void)? = nil) async throws -> PipelineResult {
        let transcribeStart = Date()
        let heard: String
        if let early = try await incremental?.finish() {
            // Each piece was checked against its own audio and prompt.
            heard = early
        } else {
            let text = try await transcriber.transcribe(wav: Audio.preparedWAV(samples), language: language, prompt: prompt)
            heard = TranscriptFilter.clean(text, levels: AudioLevels(samples), prompts: [prompt].compactMap { $0 })
        }
        let transcribeSeconds = Date().timeIntervalSince(transcribeStart)
        try Task.checkCancellation()
        var transcript = Corrections.apply(corrections, to: TranscriptFilter.clean(heard))
        guard !transcript.isEmpty else {
            return PipelineResult(transcript: "", text: "", cleanupProblem: nil, transcribeSeconds: transcribeSeconds)
        }
        if voiceCommands {
            var command: PipelineResult?
            if VoiceCommands.isUndo(transcript) {
                command = PipelineResult(transcript: transcript, text: "", command: .undo)
            } else if VoiceCommands.isScratched(transcript) {
                command = PipelineResult(transcript: transcript, text: "", command: .scratched)
            } else if let text = VoiceCommands.snippet(for: transcript, in: snippets) {
                command = PipelineResult(transcript: transcript, text: text, command: .snippet)
            }
            if var command {
                command.transcribeSeconds = transcribeSeconds
                return command
            }
            transcript = VoiceCommands.applyFormatting(transcript)
        }
        guard let cleaner, transcript.wordCount >= Self.shortPhraseWords else {
            return PipelineResult(transcript: transcript, text: transcript, cleanupProblem: nil, transcribeSeconds: transcribeSeconds)
        }
        onCleanupStarted?()
        let cleanupStart = Date()
        var result: PipelineResult
        do {
            let output = try await cleaner.clean(transcript, context: context)
            try Task.checkCancellation()
            // Cleanup may "fix" a corrected word back; the corrections go on once more before the check.
            let cleaned = Corrections.apply(corrections, to: CleanupPrompt.unwrap(output, raw: transcript))
            switch CleanupGuard.check(raw: transcript, cleaned: cleaned, vocabulary: vocabulary) {
            case let .accept(text):
                result = PipelineResult(transcript: transcript, text: text, cleanupProblem: nil)
            case let .reject(reason):
                result = PipelineResult(transcript: transcript, text: transcript, cleanupProblem: "Cleanup ignored: \(reason)")
            }
        } catch {
            // Esc while the LLM is running cancels everything; any other failure (offline,
            // timeout, bad key) still inserts the raw transcript rather than losing it.
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            result = PipelineResult(transcript: transcript, text: transcript, cleanupProblem: Self.describeCleanupFailure(error))
        }
        result.transcribeSeconds = transcribeSeconds
        result.cleanupSeconds = Date().timeIntervalSince(cleanupStart)
        return result
    }
}
