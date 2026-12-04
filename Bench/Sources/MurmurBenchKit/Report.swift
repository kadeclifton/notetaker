import Foundation

/// The Markdown summary of a run (for `$GITHUB_STEP_SUMMARY`), and its comparison with the baseline.
public enum Report {
    public static func markdown(_ results: BenchResults, baseline: BenchResults?, tolerances: Tolerances) -> String {
        var lines = ["## Speech benchmark", ""]
        if let first = results.models.first {
            let corpus = first.corpus
            let kinds = Clip.Kind.allCases.compactMap { kind in corpus.clipsByKind[kind.rawValue].map { "\($0) \(kind.rawValue)" } }
            lines.append("Murmur's own transcription code on \(corpus.clips) clips (\(minutes(corpus.seconds))): "
                         + kinds.joined(separator: ", ") + ". \(first.environment.engine), \(first.environment.threads) threads, "
                         + "\(first.environment.cpu), \(first.environment.os).")
            lines.append("")
            lines.append("Timings on a Linux CPU only compare these configurations with each other; how fast it feels "
                         + "on a Mac needs Apple Silicon. The columns are explained at the end.")
            lines.append("")
        }
        for model in results.models {
            lines += table(model)
            if let base = baseline?.models.first(where: { $0.model == model.model }) {
                lines += comparison(model, base, tolerances: tolerances).lines
            } else {
                lines += ["No baseline for \(model.model) yet (Bench/baseline.json).", ""]
            }
        }
        if !results.models.isEmpty { lines += legend }
        return lines.joined(separator: "\n")
    }

    /// What each column means, under the tables.
    static let legend = [
        "<details><summary>The columns</summary>", "",
        "- **WER**: word error rate over the short, long and quiet clips, weighted by words, after normalizing "
            + "both texts (lower case, no punctuation, numbers as words, Mr., Dr. and St. spelled out).",
        "- **Formatted WER**: the same with case and punctuation kept, against LibriSpeech-PC. Higher by "
            + "nature: compare it between configurations, not with the WER.",
        "- **Names**: vocabulary names in the references that came out spelled right.",
        "- **Noise words**: words written for the clips of silence, room tone and noise, and in how many "
            + "of them. A silent recording is skipped before transcribing, as in the app.",
        "- **RTF**: time spent waiting on whisper-server per second of audio.",
        "- **Release p50, p90**: from the last second of audio (the key let go) to the final text, over the "
            + "speech clips. **Release, long clips**: the mean for the long clips alone.",
        "- **Requests**: requests sent to whisper-server.",
        "", "</details>", "",
    ]

    /// The changes beyond the tolerances, one sentence each, for warnings in the log.
    public static func warnings(_ results: BenchResults, baseline: BenchResults?, tolerances: Tolerances) -> [String] {
        results.models.flatMap { model -> [String] in
            guard let base = baseline?.models.first(where: { $0.model == model.model }) else { return [] }
            return comparison(model, base, tolerances: tolerances).warnings
        }
    }

    static func table(_ model: ModelResult) -> [String] {
        var lines = [
            "### \(model.model)", "",
            "| Configuration | WER | Formatted WER | Names | Noise words | RTF | Release p50 | Release p90 | Release, long clips | Requests |",
            "|:--|--:|--:|--:|--:|--:|--:|--:|--:|--:|",
        ]
        for result in model.configurations {
            let s = result.summary
            var title = result.configuration.title
            if s.failures > 0 { title += " (\(s.failures) failed)" }
            let names = s.namesTotal > 0 ? "\(s.namesFound)/\(s.namesTotal)" : "n/a"
            let noise = s.noiseClips > 0 ? "\(s.noiseWords) (\(s.noiseClipsWithWords)/\(s.noiseClips) clips)" : "n/a"
            lines.append("| \(title) | \(percent(s.wer)) | \(percent(s.formattedWER)) | \(names) | \(noise) | "
                         + "\(number(s.realTimeFactor)) | \(seconds(s.releaseMedian)) | \(seconds(s.releaseP90)) | "
                         + "\(seconds(s.releaseLongMean)) | \(s.requests) |")
        }
        lines += ["", "<details><summary>WER by kind of clip, and time taken</summary>", "",
                  "| Configuration | Short | Long | Quiet | Audio | Waiting on the engine | Wall time |",
                  "|:--|--:|--:|--:|--:|--:|--:|"]
        for result in model.configurations {
            let s = result.summary
            lines.append("| \(result.configuration.title) | \(percent(s.werByKind["short"])) | \(percent(s.werByKind["long"])) | "
                         + "\(percent(s.werByKind["quiet"])) | \(minutes(s.audioSeconds)) | \(minutes(s.busySeconds)) | "
                         + "\(minutes(s.wallSeconds)) |")
        }
        let paced = model.configurations.map(\.summary.realTimePacedClips).reduce(0, +)
        if paced > 0 {
            lines += ["", "\(paced) clips were fed in real time because the pieces did not go out where expected; "
                      + "their numbers are right, the run only took longer."]
        }
        lines += ["", "</details>", ""]
        return lines
    }

    static func comparison(_ model: ModelResult, _ base: ModelResult, tolerances: Tolerances) -> (lines: [String], warnings: [String]) {
        var lines = ["**Against the baseline** (\(base.commit.map { String($0.prefix(7)) + ", " } ?? "")\(base.date))", ""]
        var notes: [String] = []
        if base.corpus.clips != model.corpus.clips || abs(base.corpus.seconds - model.corpus.seconds) > 0.5 {
            notes.append("The corpus has changed since the baseline, so part of any difference comes from that.")
        }
        if base.environment.engine != model.environment.engine || base.environment.threads != model.environment.threads
            || base.environment.cpu != model.environment.cpu {
            notes.append("The baseline ran on \(base.environment.engine), \(base.environment.threads) threads, "
                         + "\(base.environment.cpu); compare timings with care.")
        }
        lines += notes.map { "- \($0)" }
        if !notes.isEmpty { lines.append("") }
        lines += ["| Configuration | WER | Names | Noise words | RTF | Release p50 | Release, long clips |",
                  "|:--|--:|--:|--:|--:|--:|--:|"]
        var warnings: [String] = []
        for result in model.configurations {
            guard let old = base.configurations.first(where: { $0.configuration.id == result.configuration.id })?.summary else {
                lines.append("| \(result.configuration.title) | new | | | | | |")
                continue
            }
            let new = result.summary
            let label = "\(model.model) · \(result.configuration.title)"
            func check(_ worse: Bool, _ what: String) -> Bool {
                if worse { warnings.append("\(label): \(what)") }
                return worse
            }
            let wer = delta(points: new.wer, old.wer)
            let werWorse = check((wer ?? 0) > tolerances.werPoints,
                                 "WER rose from \(percent(old.wer)) to \(percent(new.wer)).")
            let names = delta(points: new.namesRecall, old.namesRecall)
            let namesWorse = check((names ?? 0) < -tolerances.namesPoints,
                                   "names spelled right fell from \(percent(old.namesRecall)) to \(percent(new.namesRecall)).")
            let noise = new.noiseWords - old.noiseWords
            let noiseWorse = check(noise > tolerances.noiseWords,
                                   "words made up for noise rose from \(old.noiseWords) to \(new.noiseWords).")
            let rtf = change(new.realTimeFactor, old.realTimeFactor)
            let rtfWorse = check((rtf ?? 0) > tolerances.timePercent,
                                 "real-time factor rose from \(number(old.realTimeFactor)) to \(number(new.realTimeFactor)).")
            let release = change(new.releaseMedian, old.releaseMedian)
            let releaseWorse = check((release ?? 0) > tolerances.timePercent,
                                     "median release latency rose from \(seconds(old.releaseMedian)) to \(seconds(new.releaseMedian)).")
            let long = change(new.releaseLongMean, old.releaseLongMean)
            let longWorse = check((long ?? 0) > tolerances.timePercent,
                                  "release latency on long clips rose from \(seconds(old.releaseLongMean)) to \(seconds(new.releaseLongMean)).")
            lines.append("| \(result.configuration.title) "
                         + "| \(cell(percent(new.wer), wer.map { signed($0, unit: " pt") }, werWorse)) "
                         + "| \(cell(percent(new.namesRecall), names.map { signed($0, unit: " pt") }, namesWorse)) "
                         + "| \(cell("\(new.noiseWords)", signed(Double(noise), unit: "", decimals: 0), noiseWorse)) "
                         + "| \(cell(number(new.realTimeFactor), rtf.map { signed($0, unit: "%", decimals: 0) }, rtfWorse)) "
                         + "| \(cell(seconds(new.releaseMedian), release.map { signed($0, unit: "%", decimals: 0) }, releaseWorse)) "
                         + "| \(cell(seconds(new.releaseLongMean), long.map { signed($0, unit: "%", decimals: 0) }, longWorse)) |")
        }
        lines.append("")
        if warnings.isEmpty {
            lines += ["Nothing moved beyond the tolerances in Bench/matrix.json.", ""]
        } else {
            lines += ["Beyond the tolerances in Bench/matrix.json (a warning only; the check does not fail):", ""]
            lines += warnings.map { "- \($0)" } + [""]
        }
        return (lines, warnings)
    }

    /// Difference in percentage points between two rates.
    static func delta(points new: Double?, _ old: Double?) -> Double? {
        guard let new, let old else { return nil }
        return (new - old) * 100
    }

    /// Change in percent.
    static func change(_ new: Double?, _ old: Double?) -> Double? {
        guard let new, let old, old > 0 else { return nil }
        return (new / old - 1) * 100
    }

    static func cell(_ value: String, _ change: String?, _ worse: Bool) -> String {
        guard let change else { return value }
        return worse ? "\(value) (**\(change)**)" : "\(value) (\(change))"
    }

    static func signed(_ value: Double, unit: String, decimals: Int = 1) -> String {
        let text = String(format: "%.\(decimals)f", abs(value))
        let zero = String(format: "%.\(decimals)f", 0.0)
        if text == zero { return "±" + zero + unit }
        return (value < 0 ? "−" : "+") + text + unit
    }

    public static func percent(_ value: Double?) -> String {
        value.map { String(format: "%.1f%%", $0 * 100) } ?? "n/a"
    }

    public static func number(_ value: Double?) -> String {
        value.map { String(format: "%.2f", $0) } ?? "n/a"
    }

    public static func seconds(_ value: Double?) -> String {
        value.map { String(format: "%.2f s", $0) } ?? "n/a"
    }

    public static func minutes(_ value: Double) -> String {
        let total = Int(value.rounded())
        return total < 60 ? "\(total) s" : "\(total / 60) min \(total % 60) s"
    }
}
