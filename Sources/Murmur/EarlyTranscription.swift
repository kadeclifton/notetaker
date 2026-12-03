#if os(macOS)
import Foundation
import MurmurCore

/// A long dictation transcribed in pieces while you talk (see `IncrementalTranscription`), so most
/// of it is done by the time you let go. One per recording: the recording keeps its own audio
/// and transcription even when the next one starts before the microphone has stopped.
@MainActor
final class EarlyTranscription {
    private let transcription: IncrementalTranscription
    /// Feeds the pieces in the order they were recorded.
    private var feed: Task<Void, Never>?
    /// Everything recorded so far; the recorder's own buffer is drained into this every second.
    private var recorded: [Float] = []

    init(transcriber: Transcriber, language: String?, prompt: String?, pieceSeconds: TimeInterval,
         corrections: [Correction] = []) {
        transcription = IncrementalTranscription(transcriber: transcriber, language: language, prompt: prompt,
                                                 chunkSeconds: pieceSeconds, corrections: corrections)
    }

    /// Adds what the microphone recorded since the last call.
    func append(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        recorded += samples
        let previous = feed
        let transcription = self.transcription
        feed = Task { await previous?.value; await transcription.append(samples) }
    }

    /// The words heard so far, for the pill.
    func textSoFar() async -> String {
        await transcription.textSoFar
    }

    /// The whole recording, given its last samples, and the transcription once it has every sample.
    func finish(with rest: [Float]) -> (samples: [Float], transcription: Task<IncrementalTranscription?, Never>) {
        append(rest)
        let feed = self.feed
        let transcription = self.transcription
        let done: Task<IncrementalTranscription?, Never> = Task { await feed?.value; return transcription }
        return (recorded, done)
    }

    func cancel() {
        let transcription = self.transcription
        Task { await transcription.cancel() }
    }
}
#endif
