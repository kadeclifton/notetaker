import Foundation

/// One way of running Murmur's transcription over the corpus.
public struct Configuration: Codable, Sendable, Equatable {
    public enum Mode: String, Codable, Sendable {
        /// The recording is transcribed in one request when the key is let go, as for a short dictation.
        case whole
        /// `IncrementalTranscription`: pieces go out while the recording runs, as for a long dictation.
        case incremental
    }

    public enum Prompt: String, Codable, Sendable {
        case off
        /// The corpus's names in `transcription.vocabulary`, sent as Murmur's prompt.
        case vocabulary
    }

    /// What happens to the audio before it is sent. Only the whole-clip path can change it: the
    /// incremental path always prepares its pieces the app's way.
    public enum AudioPreparation: String, Codable, Sendable {
        /// `Audio.preparedWAV`, as the app does: silence trimmed at both ends.
        case prepared
        /// Sent as recorded.
        case raw
        /// `Audio.trimmingSilence` only.
        case trim
        /// `Audio.boosted` only.
        case boost
        /// Trimmed, then boosted: what the app sent before 0.3.5.
        case trimAndBoost
    }

    public var id: String
    public var title: String
    public var mode: Mode
    /// For `incremental`: the piece length passed as `chunkSeconds`.
    public var pieceSeconds: Double?
    public var prompt: Prompt
    public var audio: AudioPreparation

    public init(id: String, title: String, mode: Mode, pieceSeconds: Double? = nil, prompt: Prompt = .off,
                audio: AudioPreparation = .prepared) {
        self.id = id
        self.title = title
        self.mode = mode
        self.pieceSeconds = pieceSeconds
        self.prompt = prompt
        self.audio = audio
    }

    enum CodingKeys: String, CodingKey { case id, title, mode, pieceSeconds, prompt, audio }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? id
        mode = try container.decode(Mode.self, forKey: .mode)
        pieceSeconds = try container.decodeIfPresent(Double.self, forKey: .pieceSeconds)
        prompt = try container.decodeIfPresent(Prompt.self, forKey: .prompt) ?? .off
        audio = try container.decodeIfPresent(AudioPreparation.self, forKey: .audio) ?? .prepared
    }

    /// Why this configuration cannot run, or nil.
    public var problem: String? {
        switch mode {
        case .whole:
            return pieceSeconds == nil ? nil : "\(id): pieceSeconds only applies to mode \"incremental\""
        case .incremental:
            // AudioChunker never cuts pieces shorter than 5 s.
            guard let pieceSeconds, pieceSeconds >= 5 else { return "\(id): mode \"incremental\" needs pieceSeconds of 5 or more" }
            return audio == .prepared ? nil : "\(id): the incremental path always prepares audio the app's way; use audio \"prepared\""
        }
    }
}

/// Bench/matrix.json: the configurations, named sets of them, and when a change from the baseline
/// is worth a warning.
public struct Matrix: Codable, Sendable {
    public var configurations: [Configuration]
    /// Set name → configuration ids, in the order of the report.
    public var sets: [String: [String]]
    /// Model id → the set `--set auto` runs for it; "*" for any other model.
    public var defaultSets: [String: String]
    public var tolerances: Tolerances

    public init(configurations: [Configuration], sets: [String: [String]], defaultSets: [String: String] = [:],
                tolerances: Tolerances = Tolerances()) {
        self.configurations = configurations
        self.sets = sets
        self.defaultSets = defaultSets
        self.tolerances = tolerances
    }

    enum CodingKeys: String, CodingKey { case configurations, sets, defaultSets, tolerances }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        configurations = try container.decode([Configuration].self, forKey: .configurations)
        sets = try container.decode([String: [String]].self, forKey: .sets)
        defaultSets = try container.decodeIfPresent([String: String].self, forKey: .defaultSets) ?? [:]
        tolerances = try container.decodeIfPresent(Tolerances.self, forKey: .tolerances) ?? Tolerances()
    }

    public static func load(_ url: URL) throws -> Matrix {
        let matrix = try JSONDecoder().decode(Matrix.self, from: Data(contentsOf: url))
        if let problem = matrix.problem { throw BenchError.invalid("\(url.path): \(problem)") }
        return matrix
    }

    var problem: String? {
        var seen = Set<String>()
        for configuration in configurations {
            if let problem = configuration.problem { return problem }
            if !seen.insert(configuration.id).inserted { return "configuration \(configuration.id) is listed twice" }
        }
        for (name, ids) in sets.sorted(by: { $0.key < $1.key }) {
            if let unknown = ids.first(where: { !seen.contains($0) }) { return "set \(name) names unknown configuration \(unknown)" }
        }
        if let unknown = defaultSets.values.sorted().first(where: { sets[$0] == nil }) { return "defaultSets names unknown set \(unknown)" }
        return nil
    }

    /// The configurations of a set, or of the set `defaultSets` picks for `model` when `name` is "auto".
    public func configurations(set name: String, model: String) throws -> [Configuration] {
        let setName = name == "auto" ? (defaultSets[model] ?? defaultSets["*"] ?? "full") : name
        guard let ids = sets[setName] else {
            throw BenchError.usage("No set \"\(setName)\" in the matrix; it has \(sets.keys.sorted().joined(separator: ", ")).")
        }
        return ids.compactMap { id in configurations.first { $0.id == id } }
    }
}

/// How far a number may move from the baseline before the report warns about it.
public struct Tolerances: Codable, Sendable, Equatable {
    /// Word error rate, in percentage points.
    public var werPoints: Double = 0.5
    /// Names spelled right, in percentage points.
    public var namesPoints: Double = 5
    /// Words made up for the noise clips.
    public var noiseWords: Int = 3
    /// Real-time factor and release latency, in percent. CI machines vary, so this is loose.
    public var timePercent: Double = 25

    public init(werPoints: Double = 0.5, namesPoints: Double = 5, noiseWords: Int = 3, timePercent: Double = 25) {
        self.werPoints = werPoints
        self.namesPoints = namesPoints
        self.noiseWords = noiseWords
        self.timePercent = timePercent
    }

    enum CodingKeys: String, CodingKey { case werPoints, namesPoints, noiseWords, timePercent }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Tolerances()
        werPoints = try container.decodeIfPresent(Double.self, forKey: .werPoints) ?? defaults.werPoints
        namesPoints = try container.decodeIfPresent(Double.self, forKey: .namesPoints) ?? defaults.namesPoints
        noiseWords = try container.decodeIfPresent(Int.self, forKey: .noiseWords) ?? defaults.noiseWords
        timePercent = try container.decodeIfPresent(Double.self, forKey: .timePercent) ?? defaults.timePercent
    }
}
