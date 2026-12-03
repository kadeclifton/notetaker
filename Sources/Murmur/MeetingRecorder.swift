#if os(macOS)
import AppKit
import MurmurCore

/// Records a meeting: your mic as "Me" and the call's audio as "Others". Audio is transcribed in
/// ~30 s pieces while the meeting runs, and the notes file is rewritten after every piece, so a
/// crash loses at most the last half minute. Stopping adds the summary.
@MainActor
final class MeetingRecorder {
    struct Setup {
        var config: MeetingConfig
        var transcriber: Transcriber
        var language: String?
        var prompt: String?
        var summarizer: ChatModel?
        /// "Always write X as Y", as for dictation.
        var corrections: [Correction] = []
    }

    let fileURL: URL
    let startedAt = Date()
    private var setup: Setup
    private let mic = AudioRecorder()
    private var system: CallAudioSource?
    private var micChunker: AudioChunker
    private var systemChunker: AudioChunker
    private var transcript = MeetingTranscript()
    private var pumpTimer: Timer?
    /// Each side's pieces are transcribed one at a time, in order. When the transcriber takes two
    /// clips at once (a hosted API, Apple's engine), your words and the call's have a queue each and
    /// are transcribed side by side; otherwise they share one (whisper.cpp does one clip at a time).
    private var queueTails: [Speaker: Task<Void, Never>] = [:]
    /// What each speaker said last, carried into the prompt of their next piece (with the
    /// vocabulary), so names and the thread of a sentence survive the cut between pieces.
    private var contexts: [Speaker: PromptContext] = [:]
    private var pendingPieces = 0
    private(set) var warnings: [String] = []
    /// The loudest moment heard from each side so far, to warn when one stayed silent throughout.
    private var loudest: [Speaker: Float] = [:]
    /// What has been transcribed so far, for the live window.
    var liveTranscript: MeetingTranscript { transcript }
    /// Pieces recorded but not transcribed yet.
    var piecesPending: Int { pendingPieces }
    /// When someone (you or the call) was last heard, for "the call seems to be over".
    private(set) lazy var lastSpeech = startedAt

    /// Called with fresh state for the menu: when a warning is added or the pieces waiting to be
    /// transcribed change. The menu bar clock and the live window keep their own time.
    var onChange: (() -> Void)?
    /// Called once when the time limit is reached; the owner should stop the meeting.
    var onTimeLimit: (() -> Void)?
    /// Called when the notes file could not be written, once until a later write succeeds.
    var onSaveFailed: ((String) -> Void)?
    private var saveFailed = false
    /// Set while call audio is missing, so the notes say so once (and again if it comes back).
    private var callAudioStalled = false
    /// What `onChange` last reported, so it is called only when that changes.
    private var reportedWarnings = 0
    private var reportedPending = 0
    /// Set when stopping gave up waiting for the last pieces: those still to come are dropped.
    private var abandoned = false
    /// Where pieces wait on disk while transcription is behind. Made when first needed.
    private var spillFolder: URL?

    /// Pieces kept in memory while they wait to be transcribed; any more wait on disk, so a long
    /// meeting whose transcription falls behind does not pile them up in memory.
    private static let piecesInMemory = 6
    /// Call audio missing this long: ask it to set itself up again.
    private static let callAudioRecoverSeconds: Double = 5
    /// Call audio missing this long: say so in the notes.
    private static let callAudioWarnSeconds: Double = 30

    /// The model that writes the summary at the end. Murmur may find a local one only after the
    /// recording has started, so it can be set until then.
    var summarizer: ChatModel? {
        get { setup.summarizer }
        set {
            setup.summarizer = newValue
            // Its name is in the notes' details; never rewrite notes that are finished.
            if stoppedAt == nil { save(summary: nil) }
        }
    }

    private var stoppedAt: Date?
    var elapsed: TimeInterval { (stoppedAt ?? Date()).timeIntervalSince(startedAt) }

    private init(setup: Setup, fileURL: URL) {
        self.setup = setup
        self.fileURL = fileURL
        micChunker = AudioChunker(target: setup.config.chunkSeconds)
        systemChunker = AudioChunker(target: setup.config.chunkSeconds)
    }

    static func start(_ setup: Setup) async throws -> MeetingRecorder {
        let folder = URL(fileURLWithPath: AppPaths.expandTilde(setup.config.folder), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let recorder = MeetingRecorder(setup: setup, fileURL: MeetingNotes.availableURL(in: folder, for: Date()))
        try await recorder.begin()
        return recorder
    }

    private func begin() async throws {
        // A call app switching the mic to voice processing (FaceTime does) silently stops a
        // recording; for a whole meeting, the recorder notices and starts again.
        mic.keepsRunning = true
        mic.onTrouble = { [weak self] in
            Task { @MainActor [weak self] in self?.micKeepsStopping() }
        }
        // The mic and the call's audio start together: each takes a moment (the call's audio
        // more, the first time macOS sets up its tap) and neither needs the other.
        var callAudio: Task<Result<CallAudioSource, Error>, Never>?
        if setup.config.captureSystemAudio {
            callAudio = Task { () async -> Result<CallAudioSource, Error> in
                do { return .success(try await Self.startCallAudio()) } catch { return .failure(error) }
            }
        }
        let micStarted: Result<Void, Error> = await withCheckedContinuation { continuation in
            mic.start { error in
                if let error { continuation.resume(returning: .failure(error)) } else { continuation.resume(returning: .success(())) }
            }
        }
        let call = await callAudio?.value
        if case let .failure(error) = micStarted {
            // No meeting without the mic: do not leave the call's audio running.
            if case let .success(capture)? = call { await capture.stop() }
            throw error
        }
        do {
            switch call {
            case let .success(capture)?:
                capture.onStop = { [weak self] error in
                    Task { @MainActor [weak self] in
                        self?.warnings.append("Call audio stopped: \(error.localizedDescription)")
                        self?.system = nil
                    }
                }
                system = capture
            case let .failure(error)?:
                // Keep going with the mic alone rather than losing the meeting; say so in the notes.
                warnings.append("\(error)")
                // Most failures here are a missing permission; a Mac without a display is not one.
                if !Self.isMissingDisplay(error) {
                    // Once per launch, not at every meeting start.
                    Permissions.offerScreenRecording()
                }
            case nil:
                break
            }
            try writeFile(summary: nil)
        } catch {
            // The notes cannot be written, so there is no meeting: let go of the microphone and the
            // call's audio rather than leave them running.
            await releaseAudio()
            throw error
        }
        pumpTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.pump() }
        }
    }

    /// Stops the microphone and the call's audio, keeping nothing they recorded.
    private func releaseAudio() async {
        if let system { await system.stop() }
        system = nil
        _ = await withCheckedContinuation { (continuation: CheckedContinuation<[Float], Never>) in
            mic.stop { continuation.resume(returning: $0) }
        }
    }

    private static func isMissingDisplay(_ error: Error) -> Bool {
        if case .noDisplay? = error as? SystemAudioError { return true }
        return false
    }

    /// A Core Audio tap where there is one (it also hears FaceTime and iPhone calls, which
    /// ScreenCaptureKit cannot), else ScreenCaptureKit.
    private static func startCallAudio() async throws -> CallAudioSource {
        if #available(macOS 14.2, *) {
            let tap = SystemAudioTap()
            do {
                try await tap.start()
                return tap
            } catch {
                // Fall through to ScreenCaptureKit, which may still work.
            }
        }
        let capture = SystemAudioCapture()
        try await capture.start()
        return capture
    }

    private func pump() {
        for chunk in micChunker.append(mic.takeRecorded()) { enqueue(chunk, speaker: .me) }
        if let system {
            for chunk in systemChunker.append(system.takeRecorded()) { enqueue(chunk, speaker: .others) }
            if let quiet = system.secondsSinceAudio { watchCallAudio(system, quiet: quiet) }
        }
        if elapsed >= setup.config.maxHours * 3600 {
            onTimeLimit?()
            onTimeLimit = nil
        }
        if warnings.count != reportedWarnings || pendingPieces != reportedPending {
            reportedWarnings = warnings.count
            reportedPending = pendingPieces
            onChange?()
        }
    }

    /// A tap delivers buffers all the time, silent ones included, so a gap means it stopped: usually
    /// because the sound output it was clocked by went away (headphones removed mid-call). It is
    /// asked to set itself up again; the notes say so if that does not bring the audio back soon.
    private func watchCallAudio(_ system: CallAudioSource, quiet: Double) {
        if quiet > Self.callAudioRecoverSeconds { system.recover() }
        if !callAudioStalled, quiet > Self.callAudioWarnSeconds {
            callAudioStalled = true
            warnings.append("Call audio stopped arriving at \(MeetingTranscript.clock(max(0, elapsed - quiet))). Murmur keeps "
                + "trying to get it back; if the sound output changed during the call (headphones connected or removed), "
                + "part of it may be missing.")
            save(summary: nil)
        } else if callAudioStalled, quiet < 2 {
            callAudioStalled = false
            warnings.append("Call audio came back at \(MeetingTranscript.clock(elapsed)).")
            save(summary: nil)
        }
    }

    /// The microphone kept stopping although it was restarted again and again.
    private func micKeepsStopping() {
        guard stoppedAt == nil else { return }
        warnings.append("Your microphone kept stopping from about \(MeetingTranscript.clock(max(0, elapsed - 30))), and "
            + "Murmur keeps restarting it. If a call app took it over, part of what you said may be missing.")
        save(summary: nil)
    }

    private func enqueue(_ chunk: AudioChunk, speaker: Speaker) {
        let level = Audio.loudest(chunk.samples)
        loudest[speaker] = max(loudest[speaker] ?? 0, level)
        guard !Audio.isSilent(chunk.samples) else { return }
        if level >= MeetingNoise.quiet { lastSpeech = Date() }
        let transcriber = setup.transcriber
        let lane: Speaker = transcriber.takesConcurrentRequests ? speaker : .me
        let previous = queueTails[lane]
        let language = setup.language
        let vocabulary = setup.prompt
        let start = chunk.start
        // While transcription is behind, the waiting pieces go to disk. The task below holds only
        // this, not the chunk, so a piece on disk is not kept in memory too.
        let audio: MeetingPieceAudio = pendingPieces >= Self.piecesInMemory ? spill(chunk.samples) : .memory(chunk.samples)
        pendingPieces += 1
        queueTails[lane] = Task { [weak self] in
            await previous?.value
            guard let self, !self.abandoned else {
                audio.discard()
                return
            }
            // Read after the previous piece finished, so it carries what that piece heard.
            let prompt = self.context(for: speaker, vocabulary: vocabulary).prompt
            let result: Result<[TimedText], Error>
            do {
                result = .success(try await Self.transcribe(audio, with: transcriber, language: language, prompt: prompt))
            } catch {
                result = .failure(error)
            }
            guard !self.abandoned else { return }
            self.pendingPieces -= 1
            switch result {
            case let .success(segments):
                let corrections = self.setup.corrections
                let heard = segments.filter { !MeetingNoise.isInvented($0.text, loudest: level) }
                    .map { TimedText(start: $0.start, end: $0.end, text: Corrections.apply(corrections, to: $0.text)) }
                self.transcript.add(heard, chunkStart: start, speaker: speaker)
                var context = self.context(for: speaker, vocabulary: vocabulary)
                context.add(heard)
                self.contexts[speaker] = context
            case let .failure(error):
                self.warnings.append("Could not transcribe \(speaker.rawValue) at \(MeetingTranscript.clock(start)): \(error)")
            }
            self.save(summary: nil)
        }
    }

    private func context(for speaker: Speaker, vocabulary: String?) -> PromptContext {
        contexts[speaker] ?? PromptContext(vocabulary: vocabulary, corrections: setup.corrections)
    }

    /// Writes a piece to disk to wait there; keeps it in memory if that fails.
    private func spill(_ samples: [Float]) -> MeetingPieceAudio {
        do {
            let folder: URL
            if let spillFolder {
                folder = spillFolder
            } else {
                folder = FileManager.default.temporaryDirectory.appendingPathComponent("Murmur meeting \(UUID().uuidString)",
                                                                                       isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                spillFolder = folder
            }
            let url = folder.appendingPathComponent(UUID().uuidString + ".f32")
            try samples.withUnsafeBufferPointer { Data(buffer: $0) }.write(to: url)
            return .file(url)
        } catch {
            return .memory(samples)
        }
    }

    /// Encodes and transcribes one piece off the main thread: half a minute of audio is a few
    /// megabytes of WAV.
    nonisolated private static func transcribe(_ audio: MeetingPieceAudio, with transcriber: Transcriber, language: String?,
                                               prompt: String?) async throws -> [TimedText] {
        defer { audio.discard() }
        let samples = try audio.samples()
        return try await transcriber.transcribeSegments(wav: Audio.wav(samples: samples), language: language, prompt: prompt)
    }

    /// Stops recording, transcribes what is left, and writes the summary. Returns the notes file,
    /// or nil when it could not be written (`onSaveFailed` has said why).
    ///
    /// `waitAtMost` limits how long it waits for the pieces still being transcribed, for quitting:
    /// what is not done by then is left out, and the notes say so. Nil waits for all of them.
    func stop(summarize: Bool, waitAtMost limit: TimeInterval? = nil,
              progress: @escaping @MainActor (String) -> Void) async -> URL? {
        stoppedAt = Date()
        pumpTimer?.invalidate()
        pumpTimer = nil
        // Both sides stop together; neither waits for the other.
        var callStopped: Task<Void, Never>?
        if let system { callStopped = Task { await system.stop() } }
        let rest = await withCheckedContinuation { (continuation: CheckedContinuation<[Float], Never>) in
            mic.stop { continuation.resume(returning: $0) }
        }
        for chunk in micChunker.append(rest) { enqueue(chunk, speaker: .me) }
        if let chunk = micChunker.flush() { enqueue(chunk, speaker: .me) }
        if let system {
            await callStopped?.value
            for chunk in systemChunker.append(system.takeRecorded()) { enqueue(chunk, speaker: .others) }
            if let chunk = systemChunker.flush() { enqueue(chunk, speaker: .others) }
            self.system = nil
        }

        let minutes = elapsed / 60
        if let note = MeetingNoise.warning(for: .me, loudest: loudest[.me], device: mic.deviceName, minutes: minutes) {
            warnings.append(note)
        }
        if setup.config.captureSystemAudio, !warnings.contains(where: { $0.hasPrefix("Call audio") }),
           let note = MeetingNoise.warning(for: .others, loudest: loudest[.others], device: nil, minutes: minutes) {
            warnings.append(note)
        }

        if pendingPieces > 0 { progress("Transcribing the last \(pendingPieces == 1 ? "piece" : "\(pendingPieces) pieces")…") }
        let allDone = await waitForPieces(atMost: limit)
        if !allDone {
            abandoned = true
            warnings.append(pendingPieces == 1
                ? "The last piece of audio could not be transcribed in time, so it is missing from this transcript."
                : "The last \(pendingPieces) pieces of audio could not be transcribed in time, so they are missing from this transcript.")
        }
        if let spillFolder {
            // Pieces still being read finish first or fail quietly: they are dropped either way.
            try? FileManager.default.removeItem(at: spillFolder)
            self.spillFolder = nil
        }

        var summary: String?
        if summarize, setup.config.summarize, !transcript.isEmpty {
            if let chat = setup.summarizer {
                progress("Summarizing with \(chat.name)…")
                do {
                    summary = try await MeetingSummarizer(chat: chat, timeout: setup.config.summaryTimeoutSeconds)
                        .summarize(transcript)
                } catch {
                    summary = MeetingNotes.summaryFailed(error)
                }
            } else {
                summary = MeetingNotes.noModelForSummary
            }
        }
        return save(summary: summary, finished: true) ? fileURL : nil
    }

    /// Waits for every piece being transcribed. False when `limit` passed first.
    private func waitForPieces(atMost limit: TimeInterval?) async -> Bool {
        let tails = Array(queueTails.values)
        guard let limit else {
            for tail in tails { await tail.value }
            return true
        }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let first = FirstAnswer(continuation)
            Task {
                for tail in tails { await tail.value }
                first.answer(true)
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(max(0, limit) * 1_000_000_000))
                first.answer(false)
            }
        }
    }

    /// Writes the notes file. A failure goes to `onSaveFailed` rather than being lost: a full disk
    /// or a deleted folder would otherwise end the meeting with no notes and no word why.
    @discardableResult
    private func save(summary: String?, finished: Bool = false) -> Bool {
        do {
            try writeFile(summary: summary, finished: finished)
            saveFailed = false
            return true
        } catch {
            if !saveFailed { onSaveFailed?("Could not save the meeting notes to \(fileURL.path): \(error)") }
            saveFailed = true
            return false
        }
    }

    private func writeFile(summary: String?, finished: Bool = false) throws {
        let date = DateFormatter.localizedString(from: startedAt, dateStyle: .medium, timeStyle: .short)
        var details = "**Started:** \(date) · **Length:** \(Self.length(elapsed))"
        if !finished { details += " (recording…)" }
        details += " · **Transcribed by:** \(setup.transcriber.name)"
        if let chat = setup.summarizer, setup.config.summarize { details += " · **Summary by:** \(chat.name)" }
        if system == nil && !setup.config.captureSystemAudio { details += "\n\n_Microphone only: call audio recording is off._" }
        for warning in warnings { details += "\n\n> ⚠️ \(warning)" }
        let text = MeetingNotes.markdown(title: "Meeting, \(date)", details: details, summary: summary, transcript: transcript)
        try Data(text.utf8).write(to: fileURL, options: .atomic)
    }

    private static func length(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

/// A piece waiting to be transcribed: in memory, or in a file while many are waiting.
private enum MeetingPieceAudio: Sendable {
    case memory([Float])
    case file(URL)

    /// The samples, read back from disk if they were put there.
    func samples() throws -> [Float] {
        switch self {
        case let .memory(samples):
            return samples
        case let .file(url):
            let data = try Data(contentsOf: url)
            let count = data.count / MemoryLayout<Float>.size
            return [Float](unsafeUninitializedCapacity: count) { buffer, initialized in
                initialized = data.copyBytes(to: buffer) / MemoryLayout<Float>.size
            }
        }
    }

    /// Deletes the file, if the piece is in one.
    func discard() {
        if case let .file(url) = self { try? FileManager.default.removeItem(at: url) }
    }
}

/// Resumes a continuation with whichever answer comes first; later answers are ignored.
private final class FirstAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?

    init(_ continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = continuation
    }

    func answer(_ value: Bool) {
        let continuation = lock.withLock { () -> CheckedContinuation<Bool, Never>? in
            let pending = self.continuation
            self.continuation = nil
            return pending
        }
        continuation?.resume(returning: value)
    }
}
#endif
