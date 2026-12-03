import XCTest
@testable import MurmurCore

final class WhisperModelsTests: XCTestCase {
    func testCatalog() {
        XCTAssertEqual(WhisperModelOption.catalog.map(\.id), ["base.en", "small.en", "large-v3-turbo-q5_0"])
        XCTAssertEqual(WhisperModelOption.small.configPath, "models/ggml-small.en.bin")
        XCTAssertTrue(WhisperModelOption.turbo.url.absoluteString.hasPrefix("https://huggingface.co/ggerganov/whisper.cpp/resolve/"))
        XCTAssertEqual(WhisperModelOption.turbo.url.lastPathComponent, "ggml-large-v3-turbo-q5_0.bin")
        XCTAssertFalse(WhisperModelOption.turbo.url.absoluteString.contains("/resolve/main/"), "downloads come from a pinned revision")
        XCTAssertEqual(WhisperModelOption.matching(path: "~/.config/murmur/models/ggml-base.en.bin"), .base)
        XCTAssertNil(WhisperModelOption.matching(path: "/custom/ggml-medium.bin"))
        XCTAssertEqual(WhisperModelOption.matching(path: WhisperCppConfig().model), .small, "the default is in the catalog")
    }

    func testHashesAreSHA256WhenKnown() {
        for option in WhisperModelOption.catalog {
            for hash in [option.sha256, option.encoderSHA256].compactMap({ $0 }) {
                XCTAssertEqual(hash.count, 64, option.id)
                XCTAssertTrue(hash.allSatisfy { "0123456789abcdef".contains($0) }, "lowercase hex: \(option.id)")
            }
        }
    }

    func testRecommendedByMemory() {
        XCTAssertEqual(WhisperModelOption.recommended(memoryBytes: 4 * gib), .base)
        XCTAssertEqual(WhisperModelOption.recommended(memoryBytes: 8 * gib), .small, "an 8 GB MacBook Air gets the balanced model")
        XCTAssertEqual(WhisperModelOption.recommended(memoryBytes: 16 * gib), .small)
    }

    func testEnglishOnlyModels() {
        XCTAssertTrue(WhisperModelOption.small.isEnglishOnly)
        XCTAssertFalse(WhisperModelOption.turbo.isEnglishOnly)
    }
}

final class CoreMLEncoderTests: XCTestCase {
    func testEncoderPathFollowsWhisperCpp() {
        XCTAssertEqual(CoreMLEncoder.path(forModel: "/m/ggml-small.en.bin"), "/m/ggml-small.en-encoder.mlmodelc")
        XCTAssertEqual(CoreMLEncoder.path(forModel: "/m/ggml-large-v3-turbo-q5_0.bin"), "/m/ggml-large-v3-turbo-encoder.mlmodelc")
        XCTAssertEqual(CoreMLEncoder.path(forModel: "/m.d/model"), "/m.d/model-encoder.mlmodelc")
        XCTAssertEqual(WhisperModelOption.turbo.coreMLURL.lastPathComponent, "ggml-large-v3-turbo-encoder.mlmodelc.zip")
        XCTAssertEqual(WhisperModelOption.small.coreMLURL.lastPathComponent, "ggml-small.en-encoder.mlmodelc.zip")
    }

    func testInstalledOnlyAsAFolder() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = dir.appendingPathComponent("ggml-base.en.bin").path
        XCTAssertFalse(CoreMLEncoder.isInstalled(forModel: model))
        try FileManager.default.createDirectory(atPath: CoreMLEncoder.path(forModel: model), withIntermediateDirectories: true)
        XCTAssertTrue(CoreMLEncoder.isInstalled(forModel: model))
    }
}
