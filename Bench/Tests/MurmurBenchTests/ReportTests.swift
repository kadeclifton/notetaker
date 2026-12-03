import XCTest
import MurmurCore
@testable import MurmurBenchKit

final class ReportTests: XCTestCase {
    private let environment = Environment(os: "Ubuntu 24.04", cpu: "Test CPU", cores: 4, threads: 4, engine: "whisper.cpp v1.9.2")

    private func model(_ name: String, wer errors: Int, noise: Int = 0, busy: Double = 1, release: Double = 0.5) -> ModelResult {
        let clips = [
            ClipResult(id: "a", kind: .short, seconds: 10, text: "", words: ErrorCounts(substitutions: errors, referenceWords: 100),
                       namesFound: 3, namesTotal: 4, releaseSeconds: release, busySeconds: busy, requests: 1),
            ClipResult(id: "n", kind: .noise, seconds: 10, text: "", noiseWords: noise, releaseSeconds: 0.2, busySeconds: busy, requests: 1),
        ]
        let configuration = Configuration(id: "whole", title: "Whole clip", mode: .whole)
        let corpus = CorpusInfo(Corpus(source: "test", vocabulary: ["Quilter"], clips: []),
                                clips: [LoadedClip(clip: Clip(id: "a", file: "a.wav", kind: .short, reference: "A"),
                                                   samples: [Float](repeating: 0, count: 160_000))])
        return ModelResult(model: name, date: "2026-12-03T00:00:00Z", commit: "0123456789abcdef", environment: environment,
                           corpus: corpus, configurations: [
                               ConfigurationResult(configuration: configuration, prompt: nil,
                                                   summary: Summary(clips: clips, wallSeconds: 3), clips: clips),
                           ])
    }

    func testSummaryAddsUpTheClips() {
        let summary = model("base.en", wer: 5, noise: 2).configurations[0].summary
        XCTAssertEqual(summary.wer, 0.05)
        XCTAssertEqual(summary.werByKind, ["short": 0.05])
        XCTAssertNil(summary.formattedWER)
        XCTAssertEqual(summary.namesRecall, 0.75)
        XCTAssertEqual(summary.noiseWords, 2)
        XCTAssertEqual(summary.realTimeFactor, 0.1)
        XCTAssertEqual(summary.releaseMedian, 0.5, "noise clips are left out of the latency")
        XCTAssertEqual(summary.requests, 2)
    }

    func testTableWithoutBaseline() {
        let markdown = Report.markdown(BenchResults(models: [model("base.en", wer: 5)]), baseline: nil, tolerances: Tolerances())
        XCTAssertTrue(markdown.contains("### base.en"))
        XCTAssertTrue(markdown.contains("| Whole clip | 5.0% | n/a | 3/4 | 0 (0/1 clips) | 0.10 | 0.50 s |"), markdown)
        XCTAssertTrue(markdown.contains("No baseline for base.en yet"))
        XCTAssertTrue(Report.warnings(BenchResults(models: [model("base.en", wer: 5)]), baseline: nil, tolerances: Tolerances()).isEmpty)
    }

    func testComparisonWarnsOnlyBeyondTolerances() {
        let baseline = BenchResults(models: [model("base.en", wer: 5)])
        let same = BenchResults(models: [model("base.en", wer: 5, busy: 1.1)])
        XCTAssertTrue(Report.warnings(same, baseline: baseline, tolerances: Tolerances()).isEmpty)
        XCTAssertTrue(Report.markdown(same, baseline: baseline, tolerances: Tolerances()).contains("Nothing moved beyond"))

        let worse = BenchResults(models: [model("base.en", wer: 7, noise: 5, busy: 2, release: 1)])
        let warnings = Report.warnings(worse, baseline: baseline, tolerances: Tolerances())
        XCTAssertEqual(warnings.count, 4, "\(warnings)")
        XCTAssertTrue(warnings[0].contains("WER rose from 5.0% to 7.0%"), warnings[0])
        let markdown = Report.markdown(worse, baseline: baseline, tolerances: Tolerances())
        XCTAssertTrue(markdown.contains("7.0% (**+2.0 pt**)"), markdown)

        let otherModel = BenchResults(models: [model("small.en", wer: 9)])
        XCTAssertTrue(Report.warnings(otherModel, baseline: baseline, tolerances: Tolerances()).isEmpty)
    }

    func testBaselineMergeKeepsSummariesOnly() throws {
        let first = BenchResults(models: [model("base.en", wer: 5)])
        let merged = BenchResults(models: []).merging([first, BenchResults(models: [model("small.en", wer: 3)]),
                                                       BenchResults(models: [model("base.en", wer: 4)])])
        XCTAssertEqual(merged.models.map(\.model), ["base.en", "small.en"])
        XCTAssertEqual(merged.models[0].configurations[0].summary.wer, 0.04)
        XCTAssertNil(merged.models[0].configurations[0].clips)
        let decoded = try JSONDecoder().decode(BenchResults.self, from: merged.encoded())
        XCTAssertEqual(decoded.models.count, 2)
    }

    func testMatrixFileLoads() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("matrix.json")
        let matrix = try Matrix.load(file)
        XCTAssertEqual(try matrix.configurations(set: "auto", model: "base.en").count, matrix.configurations.count)
        XCTAssertEqual(try matrix.configurations(set: "auto", model: "large-v3-turbo-q5_0").map(\.id),
                       try matrix.configurations(set: "quick", model: "").map(\.id))
        XCTAssertTrue(matrix.configurations.contains { $0.mode == .incremental && $0.pieceSeconds == 20 && $0.prompt == .off })
        XCTAssertThrowsError(try matrix.configurations(set: "nope", model: "base.en"))
    }

    func testMatrixRejectsWhatCannotRun() throws {
        let json = #"{"configurations": [{"id": "x", "mode": "incremental", "pieceSeconds": 20, "audio": "raw"}], "sets": {"full": ["x"]}}"#
        let matrix = try JSONDecoder().decode(Matrix.self, from: Data(json.utf8))
        XCTAssertNotNil(matrix.problem)
        XCTAssertEqual(matrix.configurations[0].title, "x")
        XCTAssertEqual(matrix.tolerances, Tolerances())
        XCTAssertNotNil(Configuration(id: "y", title: "", mode: .incremental, pieceSeconds: 3).problem)
        XCTAssertNil(Configuration(id: "z", title: "", mode: .incremental, pieceSeconds: 5).problem)
    }

    func testWAVFilesRoundTrip() throws {
        let samples: [Float] = [0, 0.5, -0.5, 0.25, -1]
        let decoded = try WAVFile.samples(from: Audio.wav(samples: samples))
        XCTAssertEqual(decoded.count, samples.count)
        for (a, b) in zip(decoded, samples) { XCTAssertEqual(a, b, accuracy: 1.0 / 16_000) }
        XCTAssertThrowsError(try WAVFile.samples(from: Audio.wav(samples: samples, sampleRate: 44_100)))
        XCTAssertThrowsError(try WAVFile.samples(from: Data("not a wav file".utf8)))
    }
}
