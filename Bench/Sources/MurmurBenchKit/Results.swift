import Foundation

/// What happened to one clip in one configuration.
public struct ClipResult: Codable, Sendable, Equatable {
    public var id: String
    public var kind: Clip.Kind
    public var seconds: Double
    /// What Murmur would insert.
    public var text: String
    /// Against the normalized reference; nil for noise clips.
    public var words: ErrorCounts?
    /// Against the formatted reference, when the clip has one.
    public var formattedWords: ErrorCounts?
    public var namesFound: Int
    public var namesTotal: Int
    /// Noise clips: words heard where nobody spoke.
    public var noiseWords: Int?
    /// From the last block of audio (the key let go) to the final text. Nil when nothing was sent.
    public var releaseSeconds: Double?
    /// Time spent waiting on the speech engine, over all requests.
    public var busySeconds: Double
    public var requests: Int
    /// Why nothing was sent, such as "silent": the app skips silent recordings too.
    public var skipped: String?
    public var error: String?
    /// Incremental path: true when the pacing could not follow the pieces and fed the audio in real time.
    public var realTimePacing: Bool?

    public init(id: String, kind: Clip.Kind, seconds: Double, text: String, words: ErrorCounts? = nil,
                formattedWords: ErrorCounts? = nil, namesFound: Int = 0, namesTotal: Int = 0, noiseWords: Int? = nil,
                releaseSeconds: Double? = nil, busySeconds: Double = 0, requests: Int = 0, skipped: String? = nil,
                error: String? = nil, realTimePacing: Bool? = nil) {
        self.id = id
        self.kind = kind
        self.seconds = seconds
        self.text = text
        self.words = words
        self.formattedWords = formattedWords
        self.namesFound = namesFound
        self.namesTotal = namesTotal
        self.noiseWords = noiseWords
        self.releaseSeconds = releaseSeconds
        self.busySeconds = busySeconds
        self.requests = requests
        self.skipped = skipped
        self.error = error
        self.realTimePacing = realTimePacing
    }
}

/// The numbers for one configuration over the whole corpus.
public struct Summary: Codable, Sendable, Equatable {
    /// Normalized word error rate over the speech clips (short, long and quiet).
    public var wer: Double?
    /// The same per kind of clip ("short", "long", "quiet").
    public var werByKind: [String: Double]
    /// Word error rate with case and punctuation, over the clips that have a formatted reference.
    public var formattedWER: Double?
    public var formattedClips: Int
    public var namesFound: Int
    public var namesTotal: Int
    /// Words made up for the noise clips, in total, and how many of those clips got any.
    public var noiseWords: Int
    public var noiseClipsWithWords: Int
    public var noiseClips: Int
    /// Time waiting on the engine per second of audio. Below 1 is faster than real time.
    public var realTimeFactor: Double?
    /// Release latency over the speech clips.
    public var releaseMedian: Double?
    public var releaseP90: Double?
    /// Mean release latency of the long clips, where transcribing in pieces should help most.
    public var releaseLongMean: Double?
    public var requests: Int
    public var audioSeconds: Double
    public var busySeconds: Double
    public var wallSeconds: Double
    public var failures: Int
    /// Clips whose pacing fell back to real time (see `ClipResult.realTimePacing`).
    public var realTimePacedClips: Int

    public var namesRecall: Double? { namesTotal > 0 ? Double(namesFound) / Double(namesTotal) : nil }

    public init(clips: [ClipResult], wallSeconds: Double) {
        let scored = clips.filter { $0.error == nil }
        let speech = scored.filter { $0.kind != .noise }
        wer = speech.compactMap(\.words).reduce(ErrorCounts(), +).rate
        var byKind: [String: Double] = [:]
        for kind in Clip.Kind.allCases where kind != .noise {
            if let rate = speech.filter({ $0.kind == kind }).compactMap(\.words).reduce(ErrorCounts(), +).rate {
                byKind[kind.rawValue] = rate
            }
        }
        werByKind = byKind
        let formatted = speech.compactMap(\.formattedWords)
        formattedWER = formatted.reduce(ErrorCounts(), +).rate
        formattedClips = formatted.count
        namesFound = speech.map(\.namesFound).reduce(0, +)
        namesTotal = speech.map(\.namesTotal).reduce(0, +)
        let noise = scored.filter { $0.kind == .noise }
        noiseWords = noise.compactMap(\.noiseWords).reduce(0, +)
        noiseClipsWithWords = noise.filter { ($0.noiseWords ?? 0) > 0 }.count
        noiseClips = noise.count
        audioSeconds = scored.map(\.seconds).reduce(0, +)
        busySeconds = scored.map(\.busySeconds).reduce(0, +)
        realTimeFactor = audioSeconds > 0 ? busySeconds / audioSeconds : nil
        let releases = speech.compactMap(\.releaseSeconds)
        releaseMedian = Statistics.percentile(releases, 0.5)
        releaseP90 = Statistics.percentile(releases, 0.9)
        releaseLongMean = Statistics.mean(speech.filter { $0.kind == .long }.compactMap(\.releaseSeconds))
        requests = clips.map(\.requests).reduce(0, +)
        self.wallSeconds = wallSeconds
        failures = clips.count - scored.count
        realTimePacedClips = clips.filter { $0.realTimePacing == true }.count
    }
}

public struct ConfigurationResult: Codable, Sendable {
    public var configuration: Configuration
    /// The prompt the pipeline sent, if any.
    public var prompt: String?
    public var summary: Summary
    /// Left out of a baseline file.
    public var clips: [ClipResult]?

    public init(configuration: Configuration, prompt: String?, summary: Summary, clips: [ClipResult]?) {
        self.configuration = configuration
        self.prompt = prompt
        self.summary = summary
        self.clips = clips
    }
}

/// Where the numbers were measured. Timings only compare between runs on the same kind of machine.
public struct Environment: Codable, Sendable, Equatable {
    public var os: String
    public var cpu: String
    public var cores: Int
    public var threads: Int
    public var engine: String

    public init(os: String, cpu: String, cores: Int, threads: Int, engine: String) {
        self.os = os
        self.cpu = cpu
        self.cores = cores
        self.threads = threads
        self.engine = engine
    }
}

public struct CorpusInfo: Codable, Sendable, Equatable {
    public var source: String?
    public var clips: Int
    public var seconds: Double
    public var clipsByKind: [String: Int]
    public var vocabulary: [String]

    public init(_ corpus: Corpus, clips: [LoadedClip]) {
        source = corpus.source
        self.clips = clips.count
        seconds = clips.map(\.seconds).reduce(0, +)
        clipsByKind = Dictionary(grouping: clips, by: { $0.clip.kind.rawValue }).mapValues(\.count)
        vocabulary = corpus.vocabulary
    }
}

public struct ModelResult: Codable, Sendable {
    public var model: String
    public var date: String
    public var commit: String?
    public var environment: Environment
    public var corpus: CorpusInfo
    public var configurations: [ConfigurationResult]

    public init(model: String, date: String, commit: String?, environment: Environment, corpus: CorpusInfo,
                configurations: [ConfigurationResult]) {
        self.model = model
        self.date = date
        self.commit = commit
        self.environment = environment
        self.corpus = corpus
        self.configurations = configurations
    }
}

/// results.json, and the shape of Bench/baseline.json (without the per-clip results).
public struct BenchResults: Codable, Sendable {
    public var version = 1
    public var models: [ModelResult]

    public init(models: [ModelResult]) {
        self.models = models
    }

    public static func load(_ url: URL) throws -> BenchResults {
        try JSONDecoder().decode(BenchResults.self, from: Data(contentsOf: url))
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self) + Data("\n".utf8)
    }

    /// `self` with each model in `newer` added, or replacing the entry for the same model, and
    /// without per-clip results: what Bench/baseline.json keeps.
    public func merging(_ newer: [BenchResults]) -> BenchResults {
        var models = self.models
        for model in newer.flatMap(\.models) {
            if let index = models.firstIndex(where: { $0.model == model.model }) {
                models[index] = model
            } else {
                models.append(model)
            }
        }
        for index in models.indices {
            for configuration in models[index].configurations.indices {
                models[index].configurations[configuration].clips = nil
            }
        }
        return BenchResults(models: models)
    }
}

public enum Statistics {
    /// Linear interpolation between the nearest ranks, as numpy does by default. Nil when empty.
    public static func percentile(_ values: [Double], _ fraction: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let position = fraction * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = min(sorted.count - 1, lower + 1)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Double(lower))
    }

    public static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}
