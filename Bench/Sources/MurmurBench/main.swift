import Foundation
import MurmurBenchKit
import MurmurCore

// The speech benchmark: runs Murmur's transcription code against a corpus of real speech and
// reports accuracy and latency per configuration. The usage below lists the commands, and
// .github/workflows/bench.yml sets everything up from scratch on Linux.

let usage = """
    Usage:
      MurmurBench run [options]       Transcribe the corpus with each model and configuration.
      MurmurBench models              Print the app's speech models: id, URL and SHA-256, tab-separated.
      MurmurBench baseline <results.json>... [--into Bench/baseline.json]
                                      Merge results into the baseline file (without per-clip results).

    Options for run (defaults in brackets):
      --corpus <manifest.json>   made by scripts/bench-fetch.py [build/bench/corpus/manifest.json]
      --server <path>            the whisper-server binary [build/bench/whisper/bin/whisper-server]
      --models <folder>          holds ggml-<model>.bin [build/bench/models]
      --model <id>               a model to run; repeat, or separate with commas [base.en]
      --matrix <file>            the configurations [Bench/matrix.json]
      --set <name>               which set of configurations; "auto" picks one per model [auto]
      --only <id,...>            only these configurations
      --limit <n>                only the first n clips of each kind, for a quick try
      --threads <n>              whisper-server threads [all cores, at most 8]
      --port <n>                 whisper-server port [47990]
      --out <folder>             results.json, results.md and the server logs [build/bench/results]
      --baseline <file>          compare with this; a missing file is skipped [Bench/baseline.json]
      --verbose                  print every clip's transcript
    """

func say(_ text: String) {
    FileHandle.standardOutput.write(Data((text + "\n").utf8))
}

func fail(_ text: String, status: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data(("MurmurBench: " + text + "\n").utf8))
    exit(status)
}

/// "--name value" options and bare arguments.
struct Arguments {
    var options: [String: [String]] = [:]
    var flags: Set<String> = []
    var positional: [String] = []

    static let flagNames: Set<String> = ["--verbose", "--help"]

    init(_ arguments: [String]) throws {
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if Self.flagNames.contains(argument) {
                flags.insert(argument)
            } else if argument.hasPrefix("--") {
                guard index + 1 < arguments.count else { throw BenchError.usage("\(argument) needs a value") }
                options[argument, default: []].append(arguments[index + 1])
                index += 1
            } else {
                positional.append(argument)
            }
            index += 1
        }
    }

    func value(_ name: String, default fallback: String) -> String { options[name]?.last ?? fallback }

    /// Every value given for `name`, split at commas and spaces.
    func list(_ name: String) -> [String] {
        (options[name] ?? []).flatMap { $0.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init) }
    }

    func number(_ name: String, default fallback: Int) throws -> Int {
        guard let text = options[name]?.last else { return fallback }
        guard let value = Int(text), value > 0 else { throw BenchError.usage("\(name) wants a positive whole number, not \(text)") }
        return value
    }

    func check(known: Set<String>) throws {
        if let unknown = options.keys.sorted().first(where: { !known.contains($0) }) {
            throw BenchError.usage("Unknown option \(unknown)")
        }
    }
}

func absoluteURL(_ path: String) -> URL {
    URL(fileURLWithPath: AppPaths.expandTilde(path), relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
        .standardizedFileURL
}

func shell(_ arguments: [String]) async -> String? {
    guard let result = try? await ProcessRunner.run("/usr/bin/env", arguments: arguments), result.status == 0 else { return nil }
    let text = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
}

func describeMachine(threads: Int, server: URL) async -> Environment {
    var os = ProcessInfo.processInfo.operatingSystemVersionString
    var cpu = "unknown CPU"
    if let release = try? String(contentsOfFile: "/etc/os-release", encoding: .utf8),
       let line = release.split(separator: "\n").first(where: { $0.hasPrefix("PRETTY_NAME=") }) {
        os = line.dropFirst("PRETTY_NAME=".count).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    } else if let version = await shell(["sw_vers", "-productVersion"]) {
        os = "macOS \(version)"
    }
    if let info = try? String(contentsOfFile: "/proc/cpuinfo", encoding: .utf8),
       let line = info.split(separator: "\n").first(where: { $0.hasPrefix("model name") }),
       let name = line.split(separator: ":", maxSplits: 1).last {
        cpu = name.trimmingCharacters(in: .whitespaces)
    } else if let name = await shell(["sysctl", "-n", "machdep.cpu.brand_string"]) {
        cpu = name
    }
    // scripts/build-whisper.sh and scripts/bench-build-whisper.sh leave a VERSION file next to bin/.
    let versionFile = server.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("VERSION")
    let version = (try? String(contentsOf: versionFile, encoding: .utf8))?.split(separator: " ").first
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    return Environment(os: os, cpu: cpu, cores: ProcessInfo.processInfo.activeProcessorCount, threads: threads,
                       engine: "whisper.cpp" + (version.map { " \($0)" } ?? ""))
}

func loadClips(_ corpus: Corpus, from manifest: URL, limit: Int?) throws -> [LoadedClip] {
    var perKind: [Clip.Kind: Int] = [:]
    var clips: [LoadedClip] = []
    for clip in corpus.clips {
        perKind[clip.kind, default: 0] += 1
        if let limit, perKind[clip.kind]! > limit { continue }
        let file = manifest.deletingLastPathComponent().appendingPathComponent(clip.file)
        clips.append(LoadedClip(clip: clip, samples: try WAVFile.read(file)))
    }
    return clips
}

func run(_ arguments: Arguments) async throws -> Int32 {
    try arguments.check(known: ["--corpus", "--server", "--models", "--model", "--matrix", "--set", "--only", "--limit",
                                "--threads", "--port", "--out", "--baseline"])
    let manifest = absoluteURL(arguments.value("--corpus", default: "build/bench/corpus/manifest.json"))
    let server = absoluteURL(arguments.value("--server", default: "build/bench/whisper/bin/whisper-server"))
    let modelsFolder = absoluteURL(arguments.value("--models", default: "build/bench/models"))
    let matrixFile = absoluteURL(arguments.value("--matrix", default: "Bench/matrix.json"))
    let out = absoluteURL(arguments.value("--out", default: "build/bench/results"))
    let baselineFile = absoluteURL(arguments.value("--baseline", default: "Bench/baseline.json"))
    let threads = try arguments.number("--threads", default: min(8, ProcessInfo.processInfo.activeProcessorCount))
    let port = try arguments.number("--port", default: 47990)
    var limit: Int?
    if arguments.options["--limit"] != nil { limit = try arguments.number("--limit", default: 1) }
    let setName = arguments.value("--set", default: "auto")
    let only = Set(arguments.list("--only"))
    let verbose = arguments.flags.contains("--verbose")
    var models = arguments.list("--model")
    if models.isEmpty { models = ["base.en"] }
    if let bad = models.first(where: { $0.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) == nil }) {
        throw BenchError.usage("\(bad) is not a model id such as base.en")
    }

    let corpus = try Corpus.load(manifest)
    let clips = try loadClips(corpus, from: manifest, limit: limit)
    let matrix = try Matrix.load(matrixFile)
    guard FileManager.default.isExecutableFile(atPath: server.path) else {
        throw BenchError.usage("No whisper-server at \(server.path). Build one with scripts/bench-build-whisper.sh "
                               + "(Linux) or scripts/build-whisper.sh (Mac), or pass --server.")
    }
    var plans: [(model: String, file: URL, configurations: [Configuration])] = []
    for model in models {
        let fileName = WhisperModelOption.catalog.first { $0.id == model }?.fileName ?? "ggml-\(model).bin"
        let file = modelsFolder.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw BenchError.usage("No model at \(file.path). scripts/bench-models.sh downloads the app's models.")
        }
        var configurations = try matrix.configurations(set: setName, model: model)
        if !only.isEmpty { configurations = matrix.configurations.filter { only.contains($0.id) } }
        guard !configurations.isEmpty else { throw BenchError.usage("No configurations to run for \(model).") }
        plans.append((model, file, configurations))
    }
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

    let environment = await describeMachine(threads: threads, server: server)
    let corpusInfo = CorpusInfo(corpus, clips: clips)
    let commit: String?
    if let sha = ProcessInfo.processInfo.environment["GITHUB_SHA"], !sha.isEmpty {
        commit = sha
    } else {
        commit = await shell(["git", "rev-parse", "HEAD"])
    }
    say("Corpus: \(corpusInfo.clips) clips, \(Int(corpusInfo.seconds)) s; \(environment.engine), \(threads) threads, \(environment.cpu)")

    var results = BenchResults(models: [])
    var failures = 0
    for plan in plans {
        let settings = WhisperServer.Settings(binary: server.path, model: plan.file.path, port: port, threads: threads,
                                              language: "en", stateDirectory: out.appendingPathComponent("server-\(plan.model)"))
        let whisper = WhisperServer.shared(settings)
        defer { WhisperServer.stopShared() }
        #if canImport(Glibc)
        // URLSession on Linux keeps a core busy while it waits; see LocalHTTPClient.
        let client: HTTPClient = LocalHTTPClient()
        #else
        let client: HTTPClient = URLSessionHTTPClient()
        #endif
        let transcriber = WhisperServerTranscriber(server: whisper, modelName: plan.model, timeout: 900, client: client)
        let clock = ContinuousClock()
        let loadStart = clock.now
        try await whisper.ensureRunning()
        say("\(plan.model): whisper-server ready in \(Report.minutes(Double((clock.now - loadStart).components.seconds)))")
        // One request before measuring, so the first clip does not pay for anything warming up.
        if let first = clips.first(where: { $0.clip.kind == .short }) ?? clips.first {
            _ = try await transcriber.transcribe(wav: Audio.wav(samples: Array(first.samples.prefix(3 * WAVFile.sampleRate))),
                                                 language: "en", prompt: nil)
        }

        let runner = BenchRunner(transcriber: transcriber, language: "en", vocabulary: corpus.vocabulary)
        var configurationResults: [ConfigurationResult] = []
        for configuration in plan.configurations {
            let result = try await runner.run(configuration, clips: clips) { clip in
                if let error = clip.error {
                    say("  \(clip.id): failed: \(error)")
                } else if verbose {
                    let release = clip.releaseSeconds.map { String(format: "%.2f s", $0) } ?? clip.skipped ?? ""
                    say("  \(clip.id) [\(release)] \(clip.text)")
                }
            }
            let s = result.summary
            failures += s.failures
            say("\(plan.model) · \(configuration.title): WER \(Report.percent(s.wer)), names \(s.namesFound)/\(s.namesTotal), "
                + "noise words \(s.noiseWords), RTF \(Report.number(s.realTimeFactor)), "
                + "release p50 \(Report.seconds(s.releaseMedian)), long \(Report.seconds(s.releaseLongMean)) "
                + "(\(Report.minutes(s.wallSeconds)))")
            configurationResults.append(result)
        }
        results.models.append(ModelResult(model: plan.model, date: ISO8601DateFormatter().string(from: Date()), commit: commit,
                                          environment: environment, corpus: corpusInfo, configurations: configurationResults))
    }

    try results.encoded().write(to: out.appendingPathComponent("results.json"))
    let inActions = ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true"
    var baseline: BenchResults?
    if FileManager.default.fileExists(atPath: baselineFile.path) {
        do {
            baseline = try BenchResults.load(baselineFile)
        } catch {
            say((inActions ? "::warning title=Speech benchmark::" : "Warning: ") + "\(baselineFile.path) is unreadable, so "
                + "nothing is compared: \(error)")
        }
    }
    let markdown = Report.markdown(results, baseline: baseline, tolerances: matrix.tolerances)
    try Data(markdown.utf8).write(to: out.appendingPathComponent("results.md"))
    for warning in Report.warnings(results, baseline: baseline, tolerances: matrix.tolerances) {
        say(inActions ? "::warning title=Speech benchmark::\(warning)" : "Warning: \(warning)")
    }
    say("Wrote \(out.appendingPathComponent("results.json").path) and results.md")
    if failures > 0 {
        say(inActions ? "::error title=Speech benchmark::\(failures) clips failed to transcribe; see the log above."
                      : "\(failures) clips failed to transcribe.")
        return 1
    }
    return 0
}

func printModels() {
    for model in WhisperModelOption.catalog {
        say([model.id, model.url.absoluteString, model.sha256 ?? ""].joined(separator: "\t"))
    }
}

func mergeBaseline(_ arguments: Arguments) throws {
    try arguments.check(known: ["--into"])
    guard !arguments.positional.isEmpty else { throw BenchError.usage("Name at least one results.json to merge.") }
    let into = absoluteURL(arguments.value("--into", default: "Bench/baseline.json"))
    let existing = FileManager.default.fileExists(atPath: into.path) ? try BenchResults.load(into) : BenchResults(models: [])
    let newer = try arguments.positional.map { try BenchResults.load(absoluteURL($0)) }
    let merged = existing.merging(newer)
    try merged.encoded().write(to: into)
    say("Wrote \(into.path): \(merged.models.map(\.model).joined(separator: ", "))")
}

let commandLine = Array(CommandLine.arguments.dropFirst())
let command = commandLine.first ?? "--help"
do {
    let arguments = try Arguments(Array(commandLine.dropFirst()))
    switch command {
    case "run":
        exit(try await run(arguments))
    case "models":
        printModels()
    case "baseline":
        try mergeBaseline(arguments)
    case "help", "--help", "-h":
        say(usage)
    default:
        fail("unknown command \(command)\n\n\(usage)", status: 2)
    }
} catch let error as BenchError {
    if case .usage = error { fail("\(error)\n\n\(usage)", status: 2) }
    fail("\(error)")
} catch {
    fail("\(error)")
}
