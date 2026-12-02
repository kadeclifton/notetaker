#if os(macOS)
import AppKit
import MurmurCore

/// Meeting notes: starting and stopping the recorder, and the model that writes the summary.
extension DictationController {
    func startMeeting() {
        guard meeting == nil, meetingStatus == nil else { return }
        meetingStatus = "Starting…"
        onChange?()
        Task { [weak self] in
            guard let self else { return }
            // A local model may have been started since launch. Look while the recording starts
            // rather than before: only the summary at the end needs it.
            async let detected = LocalLLM.detect()
            do {
                let language = self.config.transcription.language.lowercased()
                let vocabulary = self.config.transcription.vocabulary.filter { !$0.isEmpty }
                let setup = MeetingRecorder.Setup(
                    config: self.config.meeting,
                    transcriber: try self.config.makeTranscriber(env: self.env),
                    language: language.isEmpty || language == "auto" ? nil : language,
                    prompt: vocabulary.isEmpty ? nil : vocabulary.joined(separator: ", ") + ".",
                    summarizer: self.meetingSummarizer(),
                    corrections: self.config.transcription.corrections)
                let recorder = try await MeetingRecorder.start(setup)
                recorder.onChange = { [weak self] in self?.onChange?() }
                recorder.onTimeLimit = { [weak self] in self?.stopMeeting() }
                recorder.onSaveFailed = { [weak self] message in self?.fail(message) }
                self.meeting = recorder
                self.updateWidget(urgent: true)
                self.callWatcher.watchMeeting(self.config.meeting.offerToStopWhenCallEnds)
                self.play("Tink")
                self.flash("Meeting notes are recording")
            } catch {
                self.fail("Could not start meeting notes: \(error)")
                if Permissions.microphone == .denied { Permissions.open(.microphone) }
            }
            self.meetingStatus = nil
            self.onChange?()
            let found = await detected
            if self.useLocalLLM(found) {
                self.meeting?.summarizer = self.meetingSummarizer()
            }
        }
    }

    /// The model that writes a meeting's summary, or nil when summaries are off or none is set up.
    func meetingSummarizer() -> ChatModel? {
        let m = config.meeting
        guard m.summarize else { return nil }
        return try? config.makeChatModel(provider: m.summaryProvider, model: m.summaryModel,
                                         env: env, local: localLLM, purpose: .summary)
    }

    /// The Meeting Notes shortcut: starts notes, or stops and summarizes the meeting being recorded.
    func toggleMeeting() {
        guard meetingStatus == nil else { return }
        if meeting != nil { stopMeeting() } else { startMeeting() }
    }

    /// "⌃⌥M", or nil when meeting.shortcut is off.
    var meetingShortcutName: String? {
        (try? HotkeySpec.parse(config.meeting.shortcut))?.displayName
    }

    func stopMeeting(summarize: Bool = true, then: (@MainActor () -> Void)? = nil) {
        guard let meeting, meetingStatus == nil else {
            // Nothing to stop, or it is already finishing (the transcript is saved as it goes).
            then?()
            return
        }
        meetingStatus = "Finishing…"
        play("Pop")
        onChange?()
        Task { [weak self] in
            let url = await meeting.stop(summarize: summarize) { message in
                self?.meetingStatus = message
                if self?.config.feedback.pill == true { self?.pill.show(.status(message)) }
                self?.onChange?()
            }
            guard let self else { return }
            self.meeting = nil
            self.callWatcher.watchMeeting(false)
            self.scheduleIdleUnload()
            self.meetingStatus = nil
            self.library.refresh()
            self.meetingNotesSaved()
            if self.config.feedback.pill, url != nil {
                self.pill.done("Meeting notes saved", seconds: 1.6) { [weak self] in self?.refreshPill() }
            }
            self.onChange?()
            if let then {
                then()
            } else if let url {
                NSWorkspace.shared.open(url)
            }
        }
    }
}
#endif
