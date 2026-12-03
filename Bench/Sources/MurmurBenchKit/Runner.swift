import Foundation
import MurmurCore

/// Wraps the transcriber under test: counts and times its requests, and can send other audio in
/// place of what the pipeline prepared (the whole-clip trim and boost variants).
public final class MeteredTranscriber: Transcriber, @unchecked Sendable {
    public let base: Transcriber
    private let replacement: Data?
    private let lock = NSLock()
    private var started = 0
    private var finished = 0
    private var busy: Double = 0

    public init(_ base: Transcriber, replacing wav: Data? = nil) {
        self.base = base
        replacement = wav
    }

    public var name: String { base.name }
    public var takesConcurrentRequests: Bool { base.takesConcurrentRequests }

    public func transcribe(wav: Data, language: String?, prompt: String?) async throws -> String {
        lock.withLock { started += 1 }
        let clock = ContinuousClock()
        let start = clock.now
        defer {
            let elapsed = (clock.now - start).inSeconds
            lock.withLock {
                finished += 1
                busy += elapsed
            }
        }
        return try await base.transcribe(wav: replacement ?? wav, language: language, prompt: prompt)
    }

    /// Requests started and finished so far, and the time spent in them.
    public var state: (started: Int, finished: Int, busySeconds: Double) {
        lock.withLock { (started, finished, busy) }
    }
}

extension Duration {
    var inSeconds: Double {
        Double(components.seconds) + Double(components.attoseconds) * 1e-18
    }
}

/// Runs one configuration over the corpus through Murmur's own code: `DictationPipeline` as Config
/// builds it for dictation, and `IncrementalTranscription` fed the way the app feeds it.
public struct BenchRunner: Sendable {
    /// The engine under test (in the benchmark, `WhisperServerTranscriber`).
    public var transcriber: Transcriber
    /// Whisper's language, as in `transcription.language`.
    public var language: String
    /// The corpus's names, for the vocabulary prompt and for scoring.
    public var vocabulary: [String]
    /// How much audio the app hands over at a time while recording: it drains the microphone every second.
    public var blockSeconds: Double

    public init(transcriber: Transcriber, language: String = "en", vocabulary: [String] = [], blockSeconds: Double = 1) {
        self.transcriber = transcriber
        self.language = language
        self.vocabulary = vocabulary
        self.blockSeconds = blockSeconds
    }

    /// The pipeline the app would use for dictation without cleanup, with these settings. Config
    /// builds it (language, vocabulary prompt, voice commands); its transcriber is then replaced by
    /// the one under test. A hosted engine is named only so that building it starts no server.
    public func pipeline(for configuration: Configuration) throws -> DictationPipeline {
        var config = Config()
        config.transcription.engine = .groq
        config.transcription.language = language
        config.transcription.vocabulary = configuration.prompt == .vocabulary ? vocabulary : []
        var pipeline = try DictationPipeline(config: config, env: [HostedAPI.groq.keyName: "not used"], mode: .dictate)
        pipeline.transcriber = transcriber
        return pipeline
    }

    public func run(_ configuration: Configuration, clips: [LoadedClip],
                    progress: (@Sendable (ClipResult) -> Void)? = nil) async throws -> ConfigurationResult {
        if let problem = configuration.problem { throw BenchError.invalid(problem) }
        let pipeline = try pipeline(for: configuration)
        let clock = ContinuousClock()
        let start = clock.now
        var results: [ClipResult] = []
        for loaded in clips {
            let result = await run(configuration, clip: loaded, pipeline: pipeline)
            progress?(result)
            results.append(result)
        }
        return ConfigurationResult(configuration: configuration, prompt: pipeline.prompt,
                                   summary: Summary(clips: results, wallSeconds: (clock.now - start).inSeconds),
                                   clips: results)
    }

    func run(_ configuration: Configuration, clip loaded: LoadedClip, pipeline: DictationPipeline) async -> ClipResult {
        var result = ClipResult(id: loaded.clip.id, kind: loaded.clip.kind, seconds: loaded.seconds, text: "")
        // The app drops a recording that is too short or silent before transcribing it.
        if loaded.seconds < 0.2 || Audio.isSilent(loaded.samples) {
            result.skipped = "silent"
            score(&result, clip: loaded.clip)
            return result
        }
        let metered: MeteredTranscriber
        let outcome: Result<(text: String, release: Double), Error>
        switch configuration.mode {
        case .whole:
            metered = MeteredTranscriber(transcriber, replacing: Self.replacementAudio(loaded.samples, configuration.audio))
            outcome = await runWhole(loaded, pipeline: pipeline, transcriber: metered)
        case .incremental:
            metered = MeteredTranscriber(transcriber)
            let paced = await runIncremental(loaded, pieceSeconds: configuration.pieceSeconds ?? 20, pipeline: pipeline,
                                             transcriber: metered)
            outcome = paced.outcome
            result.realTimePacing = paced.realTime
        }
        let state = metered.state
        result.requests = state.started
        result.busySeconds = state.busySeconds
        switch outcome {
        case let .success((text, release)):
            result.text = text
            result.releaseSeconds = release
        case let .failure(error):
            result.error = "\(error)"
        }
        score(&result, clip: loaded.clip)
        return result
    }

    /// The audio sent instead of `Audio.preparedWAV` for the whole-clip variants; nil sends what the
    /// pipeline prepared.
    static func replacementAudio(_ samples: [Float], _ preparation: Configuration.AudioPreparation) -> Data? {
        switch preparation {
        case .prepared: return nil
        case .raw: return Audio.wav(samples: samples)
        case .trim: return Audio.wav(samples: Audio.trimmingSilence(samples))
        case .boost: return Audio.wav(samples: Audio.boosted(samples))
        case .trimAndBoost: return Audio.wav(samples: Audio.boosted(Audio.trimmingSilence(samples)))
        }
    }

    /// The whole recording in one request, timed from the moment the key is let go.
    func runWhole(_ loaded: LoadedClip, pipeline: DictationPipeline,
                  transcriber: MeteredTranscriber) async -> Result<(text: String, release: Double), Error> {
        var pipeline = pipeline
        pipeline.transcriber = transcriber
        let clock = ContinuousClock()
        let start = clock.now
        do {
            let output = try await pipeline.run(samples: loaded.samples, context: TargetContext())
            return .success((output.text, (clock.now - start).inSeconds))
        } catch {
            return .failure(error)
        }
    }

    /// Feeds the recording to `IncrementalTranscription` a block at a time, as the app does while you
    /// talk, then finishes it through the pipeline as the app does when you let go.
    ///
    /// The blocks follow real time only while a piece is being transcribed: when nothing is in
    /// flight, the time until the next block changes nothing and is skipped. A copy of the
    /// pieces' `AudioChunker` says when a piece goes out. If the requests do not match what it
    /// predicts, the rest of the clip is fed in real time, which is slower but always right.
    func runIncremental(_ loaded: LoadedClip, pieceSeconds: Double, pipeline: DictationPipeline,
                        transcriber: MeteredTranscriber) async -> (outcome: Result<(text: String, release: Double), Error>, realTime: Bool) {
        let incremental = IncrementalTranscription(transcriber: transcriber, language: pipeline.language,
                                                   prompt: pipeline.prompt, chunkSeconds: pieceSeconds,
                                                   corrections: pipeline.corrections)
        var chunker = AudioChunker(target: pieceSeconds)
        var expected = 0
        var realTime = false
        let samples = loaded.samples
        let blockSize = max(1, Int(blockSeconds * Double(WAVFile.sampleRate)))
        let clock = ContinuousClock()
        var released = clock.now
        var offset = 0
        while offset < samples.count {
            let end = min(samples.count, offset + blockSize)
            let block = Array(samples[offset..<end])
            let blockStart = clock.now
            offset = end
            if offset == samples.count {
                // The last block arrives when the key is let go.
                released = blockStart
                await incremental.append(block)
                break
            }
            await incremental.append(block)
            // Silent pieces are never sent (see IncrementalTranscription).
            expected += chunker.append(block).filter { !Audio.isSilent($0.samples) }.count
            let next = blockStart + .seconds(blockSeconds)
            while clock.now < next {
                let state = transcriber.state
                if state.started > expected { realTime = true }
                if !realTime, state.started == state.finished, state.finished >= expected { break }
                try? await Task.sleep(for: .milliseconds(2))
            }
        }
        var pipeline = pipeline
        pipeline.transcriber = transcriber
        do {
            let output = try await pipeline.run(samples: samples, incremental: incremental, context: TargetContext())
            return (.success((output.text, (clock.now - released).inSeconds)), realTime)
        } catch {
            return (.failure(error), realTime)
        }
    }

    func score(_ result: inout ClipResult, clip: Clip) {
        guard result.error == nil else { return }
        if clip.kind == .noise {
            result.noiseWords = TextNormalizer.words(result.text).count
            return
        }
        result.words = WordErrorRate.normalized(reference: clip.reference, hypothesis: result.text)
        if let formatted = clip.formattedReference, !formatted.isEmpty {
            result.formattedWords = WordErrorRate.formatted(reference: formatted, hypothesis: result.text)
        }
        let names = TermRecall.score(terms: vocabulary, reference: clip.reference, hypothesis: result.text)
        result.namesFound = names.found
        result.namesTotal = names.total
    }
}
