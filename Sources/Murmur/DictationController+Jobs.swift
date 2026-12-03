#if os(macOS)
import AppKit
import MurmurCore

/// Turning a finished recording into text where you are: dictation and cleanup, Compose, and
/// editing the selected text.
extension DictationController {
    func transcribe(_ samples: [Float], early: Task<IncrementalTranscription?, Never>?, reason: FinishReason,
                    context: TargetContext, mode: DictationMode, target: NSRunningApplication?) {
        let pipeline: DictationPipeline
        do {
            pipeline = try DictationPipeline(config: config, env: env, local: localLLM, mode: mode)
        } catch {
            if let early { Task { await early.value?.cancel() } }
            fail("\(error)")
            return
        }
        if mode == .edit {
            editSelection(samples, early: early, pipeline: pipeline, context: context, target: target)
            return
        }
        if mode == .compose {
            let composer: Composer?
            do {
                composer = try config.makeComposer(env: env, local: localLLM)
            } catch {
                composer = nil
                lastFailure = "Compose: \(error)"
            }
            compose.start(samples: samples, early: early,
                          setup: .init(pipeline: pipeline, composer: composer, store: LibraryStore(config: config.compose),
                                       insertion: config.insertion, defaultStyle: config.compose.defaultStyle),
                          context: context, target: target)
            refreshPill()
            onChange?()
            return
        }
        let insertion = config.insertion
        let limitNote = reason == .timeLimit ? "Hands-free stopped at the time limit" : nil
        let previous = lastJob
        let targetPID = target?.processIdentifier

        let id = UUID()
        processingStep = "Transcribing"
        let job = Task { [weak self] in
            do {
                let result = try await pipeline.run(samples: samples, incremental: await early?.value, context: context) {
                    Task { @MainActor [weak self] in
                        guard let self, self.jobs[id] != nil else { return }
                        self.processingStep = "Cleaning up"
                        self.refreshPill()
                    }
                }
                // Insert in dictation order: wait for the job before this one to finish.
                await previous?.value
                try Task.checkCancellation()
                guard let self else { return }
                if let problem = result.cleanupProblem {
                    self.lastFailure = problem
                    // Ollama or LM Studio may have quit or moved: look again for the next dictation.
                    self.detectLocalLLM()
                }
                self.lastTiming = Self.describeTiming(result, cleaner: pipeline.cleaner?.name)
                // Each cleanup request resets Ollama's timer to its 5-minute default; set ours again.
                if result.cleanupSeconds != nil { self.keepCleanupModelLoaded() }
                switch result.command {
                case .undo?:
                    self.finishJob(id, message: self.undoLastDictation().message)
                    return
                case .scratched?:
                    self.finishJob(id, message: "Scratched")
                    return
                case .snippet?, nil:
                    break
                }
                if result.text.isEmpty {
                    self.finishJob(id, message: "No speech heard")
                    return
                }
                let outcome = await self.inserter.insert(result.text, config: insertion)
                // Text that went to a password field is kept out of Recent: it may be a password said out loud.
                if outcome != .passwordField { self.remember(result.text, mode: mode, spoken: Audio.duration(of: samples)) }
                if outcome == .inserted { self.noteInsertion(into: targetPID) }
                if let message = Self.insertionMessage(for: outcome) {
                    self.finishJob(id, message: message)
                } else {
                    self.finishJob(id, message: limitNote, done: Self.wordsTyped(result.text))
                }
            } catch {
                guard let self else { return }
                self.finishJob(id, message: nil)
                if !Self.isCancellation(error) { self.fail("\(error)") }
                if Self.isConnectionError(error) { self.detectLocalLLM() }
            }
        }
        track(job, id: id)
    }

    /// A server that could not be reached, such as a local model server that has quit.
    static func isConnectionError(_ error: Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        return [.cannotConnectToHost, .networkConnectionLost, .cannotFindHost, .notConnectedToInternet, .timedOut]
            .contains(code)
    }

    /// Hotkey + ⇧: what was said is an instruction for the selected text, which is replaced.
    private func editSelection(_ samples: [Float], early: Task<IncrementalTranscription?, Never>?, pipeline: DictationPipeline,
                               context: TargetContext, target: NSRunningApplication?) {
        guard let chat = (try? config.makeComposer(env: env, local: localLLM))?.chat else {
            if let early { Task { await early.value?.cancel() } }
            fail(EditError.noModel.description)
            return
        }
        let editor = Editor(chat: chat, timeout: config.compose.timeoutSeconds)
        let insertion = config.insertion
        let targetPID = target?.processIdentifier
        let spoken = Audio.duration(of: samples)
        let previous = lastJob
        let id = UUID()
        processingStep = "Transcribing"
        let job = Task { [weak self] in
            guard let self else { return }
            do {
                // What you said is transcribed while the selection is read; neither needs the other.
                // (Without a selection, leaving this scope cancels the transcription.)
                async let transcribed = pipeline.run(samples: samples, incremental: await early?.value, context: context)
                // Read the selection before anything else can change it.
                guard let selection = await self.inserter.selectedText() else {
                    if let early { await early.value?.cancel() }
                    self.finishJob(id, message: nil)
                    self.fail(EditError.noSelection.description)
                    return
                }
                let result = try await transcribed
                try Task.checkCancellation()
                guard !result.transcript.isEmpty else {
                    self.finishJob(id, message: "No speech heard")
                    return
                }
                self.processingStep = "Editing"
                self.refreshPill()
                let started = Date()
                let edited = try await editor.edit(selection, instruction: result.transcript)
                // Like dictation, replace in order: wait for the job before this one to finish.
                await previous?.value
                try Task.checkCancellation()
                self.lastTiming = String(format: "%.1f s transcribe + %.1f s edit (%@)",
                                         result.transcribeSeconds, Date().timeIntervalSince(started), chat.name)
                // Moved to another app while the model worked: don't paste over something else.
                if let targetPID, NSWorkspace.shared.frontmostApplication?.processIdentifier != targetPID {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(edited, forType: .string)
                    self.remember(edited, mode: .edit, spoken: spoken)
                    self.finishJob(id, message: "Edited text copied: press ⌘V where you want it.")
                    return
                }
                let outcome = await self.inserter.insert(edited, config: insertion)
                self.remember(edited, mode: .edit, spoken: spoken)
                if outcome == .inserted { self.noteInsertion(into: targetPID) }
                if outcome == .copiedOnly {
                    self.finishJob(id, message: "Copied: the selection was gone. Press ⌘V where you want it.")
                } else if let message = Self.insertionMessage(for: outcome) {
                    self.finishJob(id, message: message)
                } else {
                    self.finishJob(id, message: nil, done: "Edited")
                }
            } catch {
                self.finishJob(id, message: nil)
                if !Self.isCancellation(error) { self.fail("\(error)") }
                if Self.isConnectionError(error) { self.detectLocalLLM() }
            }
        }
        track(job, id: id)
    }

    /// What to tell you when text could not be typed where you are; nil when it was.
    static func insertionMessage(for outcome: TextInserter.Outcome) -> String? {
        switch outcome {
        case .inserted:
            return nil
        case .copiedOnly:
            return "Copied: no text field to paste into. Press ⌘V where you want it."
        case .passwordField:
            return "Not typed into a password field. It's on the clipboard if you meant it: press ⌘V."
        }
    }

    /// Esc, or a request the job's cancellation cut short: nothing to report.
    private static func isCancellation(_ error: Error) -> Bool {
        Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    private static func wordsTyped(_ text: String) -> String {
        let count = UsageStats.wordCount(text)
        return count == 1 ? "1 word" : "\(count.formatted()) words"
    }

    private static func describeTiming(_ result: PipelineResult, cleaner: String?) -> String {
        var text = String(format: "%.1f s transcribe", result.transcribeSeconds)
        if let cleanup = result.cleanupSeconds {
            text += String(format: " + %.1f s cleanup", cleanup)
            if let cleaner { text += " (\(cleaner))" }
        }
        return text
    }
}
#endif
