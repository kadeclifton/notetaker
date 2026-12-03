import Foundation

/// The whisper.cpp models Murmur offers, from fastest to most accurate.
public struct WhisperModelOption: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var detail: String
    public var megabytes: Int
    /// SHA-256 of the model file as lowercase hex, checked after a download when it is known.
    /// Hugging Face lists it as the file's LFS object id.
    public var sha256: String? = nil
    /// SHA-256 of the zipped Core ML encoder (`coreMLURL`), checked the same way.
    public var encoderSHA256: String? = nil

    /// Where whisper.cpp's models are published, at a fixed revision so the files (and their hashes
    /// below) can't change underneath the app. scripts/check-model-hashes.py, run by CI, checks the
    /// hashes against this revision and prints the values for a new one.
    static let downloadBase = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/")!

    public var fileName: String { "ggml-\(id).bin" }
    /// What goes in `transcription.whisperCpp.model` (relative to the settings folder).
    public var configPath: String { "models/\(fileName)" }
    public var url: URL { Self.downloadBase.appendingPathComponent(fileName) }

    public static let base = WhisperModelOption(
        id: "base.en", title: "Fastest", detail: "base.en · good for short, clear dictation · any Mac", megabytes: 142,
        sha256: "a03779c86df3323075f5e796cb2ce5029f00ec8869eee3fdfb897afe36c6d002",
        encoderSHA256: "8cf860309e2449e2bdc8be834cf838ab2565747ecc8c0ef914ef5975115e192b")
    public static let small = WhisperModelOption(
        id: "small.en", title: "Balanced", detail: "small.en · accurate and quick on any Apple Silicon Mac", megabytes: 466,
        sha256: "c6138d6d58ecc8322097e0f987c32f1be8bb0a18532a3f88f734d1bbf9c41e5d",
        encoderSHA256: "b2ef1c506378b825b4b4341979a93e1656b5d6c129f17114cfb8fb78aabc2f89")
    public static let turbo = WhisperModelOption(
        id: "large-v3-turbo-q5_0", title: "Most accurate",
        detail: "large-v3-turbo · best with names and jargon, any language · slower on a MacBook Air", megabytes: 547,
        sha256: "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2",
        encoderSHA256: "84bedfe895bd7b5de6e8e89a0803dfc5addf8c0c5bc4c937451716bf7cf7988a")

    public static let catalog = [base, small, turbo]

    /// Which catalog entry a configured model path points at, if any.
    public static func matching(path: String) -> WhisperModelOption? {
        let file = (path as NSString).lastPathComponent
        return catalog.first { $0.fileName == file }
    }

    public func localURL(in directory: URL = AppPaths.directory) -> URL {
        directory.appendingPathComponent("models").appendingPathComponent(fileName)
    }

    /// The Core ML encoder for this model, zipped, from the same place as the model.
    public var coreMLURL: URL {
        let name = (CoreMLEncoder.path(forModel: fileName) as NSString).lastPathComponent
        return Self.downloadBase.appendingPathComponent(name + ".zip")
    }

    /// Roughly how big that download is.
    public var coreMLMegabytes: Int {
        switch id {
        case "base.en": return 40
        case "small.en": return 165
        default: return 1200
        }
    }

    /// The ".en" models (Fastest, Balanced) only understand English.
    public var isEnglishOnly: Bool { id.hasSuffix(".en") }

    /// The speech model to start with on a Mac with this much memory. The balanced model needs
    /// under 1 GB loaded and makes noticeably fewer mistakes than the fastest, so every Mac with
    /// 8 GB or more gets it; only a Mac with less starts on the fastest.
    public static func recommended(memoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory) -> WhisperModelOption {
        Double(memoryBytes) / Double(1 << 30) < 8 ? .base : .small
    }
}

/// whisper.cpp built with Core ML runs the encoder on the Neural Engine when it finds
/// `<model>-encoder.mlmodelc` next to the model, and on the GPU when it does not.
public enum CoreMLEncoder {
    /// whisper.cpp's rule: the model path without its extension and without a "-q5_0" style
    /// quantization suffix, plus "-encoder.mlmodelc".
    public static func path(forModel model: String) -> String {
        var base = model
        if let dot = base.lastIndex(of: "."), !base[dot...].contains("/") { base = String(base[..<dot]) }
        if let dash = base.lastIndex(of: "-") {
            let suffix = Array(base[dash...])
            if suffix.count == 5, suffix[1] == "q", suffix[3] == "_" { base = String(base[..<dash]) }
        }
        return base + "-encoder.mlmodelc"
    }

    public static func isInstalled(forModel model: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path(forModel: model), isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
