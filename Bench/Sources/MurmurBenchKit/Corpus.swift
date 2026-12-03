import Foundation

/// The clips to transcribe, as scripts/bench-fetch.py writes them: `manifest.json` next to an
/// `audio` folder of 16 kHz mono 16-bit WAV files.
public struct Corpus: Codable, Sendable {
    public var version: Int
    /// Where the audio came from, for the report.
    public var source: String?
    /// Names to put in the vocabulary prompt; the "vocabulary" configurations send them as Murmur
    /// does when they are in `transcription.vocabulary`.
    public var vocabulary: [String]
    public var clips: [Clip]

    public init(version: Int = 1, source: String? = nil, vocabulary: [String] = [], clips: [Clip]) {
        self.version = version
        self.source = source
        self.vocabulary = vocabulary
        self.clips = clips
    }

    public static func load(_ url: URL) throws -> Corpus {
        let corpus = try JSONDecoder().decode(Corpus.self, from: Data(contentsOf: url))
        guard corpus.version == 1 else { throw BenchError.invalid("\(url.path): manifest version \(corpus.version), expected 1") }
        guard !corpus.clips.isEmpty else { throw BenchError.invalid("\(url.path) lists no clips") }
        return corpus
    }
}

public struct Clip: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// One utterance, the length of a dictated message.
        case short
        /// Consecutive utterances joined into a minute or two: long dictation.
        case long
        /// Speech turned down, like a microphone across the room.
        case quiet
        /// Silence or noise with nobody talking: every word heard is made up.
        case noise
    }

    public var id: String
    /// Relative to the manifest.
    public var file: String
    public var kind: Kind
    /// What was said, as the dataset writes it (LibriSpeech: upper case, no punctuation). Empty for noise.
    public var reference: String
    /// The same with case and punctuation, when the corpus has it.
    public var formattedReference: String?

    public init(id: String, file: String, kind: Kind, reference: String, formattedReference: String? = nil) {
        self.id = id
        self.file = file
        self.kind = kind
        self.reference = reference
        self.formattedReference = formattedReference
    }
}

/// A clip with its audio loaded.
public struct LoadedClip: Sendable {
    public var clip: Clip
    public var samples: [Float]

    public init(clip: Clip, samples: [Float]) {
        self.clip = clip
        self.samples = samples
    }

    public var seconds: Double { Double(samples.count) / Double(WAVFile.sampleRate) }
}

public enum BenchError: Error, CustomStringConvertible, Equatable {
    case invalid(String)
    case usage(String)

    public var description: String {
        switch self {
        case let .invalid(message), let .usage(message): return message
        }
    }
}

/// Reads the WAV files of the corpus: 16 kHz, mono, 16-bit PCM, as Murmur records and sends audio.
public enum WAVFile {
    public static let sampleRate = 16_000

    public static func read(_ url: URL) throws -> [Float] {
        try samples(from: Data(contentsOf: url), name: url.lastPathComponent)
    }

    public static func samples(from data: Data, name: String = "audio") throws -> [Float] {
        let bytes = [UInt8](data)
        func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
        guard bytes.count >= 12, bytes[0..<4].elementsEqual("RIFF".utf8), bytes[8..<12].elementsEqual("WAVE".utf8) else {
            throw BenchError.invalid("\(name) is not a WAV file")
        }
        var format: (channels: Int, rate: Int, bits: Int, encoding: Int)?
        var offset = 12
        while offset + 8 <= bytes.count {
            let id = String(decoding: bytes[offset..<(offset + 4)], as: UTF8.self)
            let size = u32(offset + 4)
            let body = offset + 8
            if id == "fmt ", body + 16 <= bytes.count {
                format = (u16(body + 2), u32(body + 4), u16(body + 14), u16(body))
            } else if id == "data" {
                guard let format, format.encoding == 1, format.channels == 1, format.bits == 16, format.rate == sampleRate else {
                    throw BenchError.invalid("\(name) is not 16 kHz mono 16-bit PCM")
                }
                let end = min(bytes.count, body + size)
                var samples = [Float]()
                samples.reserveCapacity((end - body) / 2)
                var index = body
                while index + 1 < end {
                    samples.append(Float(Int16(bitPattern: UInt16(u16(index)))) / 32768)
                    index += 2
                }
                return samples
            }
            // Chunks are padded to an even length.
            offset = body + size + (size % 2)
        }
        throw BenchError.invalid("\(name) has no audio data")
    }
}
