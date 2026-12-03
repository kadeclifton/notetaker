import Foundation

public enum Speaker: String, Sendable, Equatable {
    /// Your microphone.
    case me = "Me"
    /// Everyone else: the call's audio as it plays on this Mac.
    case others = "Others"
}

// MARK: - Chunking

/// A stretch of meeting audio, cut out for transcription.
public struct AudioChunk: Sendable, Equatable {
    /// Seconds from the start of the meeting.
    public var start: TimeInterval
    public var samples: [Float]

    public var duration: TimeInterval { Audio.duration(of: samples) }
}

/// Cuts a continuous 16 kHz stream into pieces of about `target` seconds for transcription.
/// Each cut lands in the longest pause of the last third, so words are not split in half and a
/// piece tends to end where a sentence does.
public struct AudioChunker: Sendable {
    public let target: TimeInterval
    private var buffer: [Float] = []
    private var emitted = 0

    public init(target: TimeInterval = 30) {
        self.target = max(5, target)
    }

    /// Seconds of audio waiting for the next cut.
    public var pending: TimeInterval { Audio.duration(of: buffer) }

    public mutating func append(_ samples: [Float]) -> [AudioChunk] {
        buffer += samples
        let targetCount = Int(target * Double(Audio.sampleRate))
        var chunks: [AudioChunk] = []
        while buffer.count >= targetCount {
            let cut = Self.cutPoint(in: buffer, from: targetCount * 2 / 3, to: targetCount)
            chunks.append(take(cut))
        }
        return chunks
    }

    /// Whatever is left, at the end of the meeting.
    public mutating func flush() -> AudioChunk? {
        buffer.isEmpty ? nil : take(buffer.count)
    }

    private mutating func take(_ count: Int) -> AudioChunk {
        let chunk = AudioChunk(start: Double(emitted) / Double(Audio.sampleRate), samples: Array(buffer[..<count]))
        buffer.removeFirst(count)
        emitted += count
        return chunk
    }

    /// A pause is at least this many 20 ms frames: 100 ms.
    static let minimumPauseFrames = 5
    /// A frame this quiet (about -56 dBFS) counts as a pause even in a silent room.
    static let pauseFloor: Float = 0.0015
    /// A frame louder than this (about -36 dBFS) is never a pause, however noisy the room.
    static let pauseCeiling: Float = 0.0158

    /// Index in `from..<to` to cut at: the middle of the longest pause there, so the cut falls
    /// where the speaker stopped rather than at a breath in the middle of a sentence. A pause is a
    /// run of 20 ms frames within about 12 dB of the quietest frame of the piece, which is the
    /// room's own noise. Ties go to the later pause. With no pause of 100 ms or more, the middle of
    /// the quietest 200 ms.
    static func cutPoint(in samples: [Float], from: Int, to: Int) -> Int {
        let upper = min(to, samples.count)
        let frame = Audio.sampleRate / 50
        let frames = upper / frame
        let first = (max(0, from) + frame - 1) / frame
        guard frames - first >= minimumPauseFrames else { return quietestCut(in: samples, from: from, to: to) }
        var levels = [Float](repeating: 0, count: frames)
        for index in 0..<frames {
            levels[index] = Audio.rms(samples[(index * frame)..<((index + 1) * frame)])
        }
        let floor = levels.min() ?? 0
        let threshold = min(max(floor * 4, pauseFloor), pauseCeiling)
        var bestStart = 0
        var bestLength = 0
        var runStart: Int?
        for index in first..<frames {
            guard levels[index] <= threshold else {
                runStart = nil
                continue
            }
            let start = runStart ?? index
            runStart = start
            let length = index - start + 1
            if length >= bestLength {
                bestStart = start
                bestLength = length
            }
        }
        guard bestLength >= minimumPauseFrames else { return quietestCut(in: samples, from: from, to: to) }
        return bestStart * frame + bestLength * frame / 2
    }

    /// Index in `from..<to` at the middle of the quietest 200 ms window.
    static func quietestCut(in samples: [Float], from: Int, to: Int) -> Int {
        let window = Audio.sampleRate / 5
        let upper = min(to, samples.count)
        guard upper - from > window else { return upper }
        var best = upper
        var bestLevel = Float.greatestFiniteMagnitude
        var start = from
        while start + window <= upper {
            let level = Audio.rms(samples[start..<(start + window)])
            if level < bestLevel {
                bestLevel = level
                best = start + window / 2
            }
            start += window / 2
        }
        return best
    }
}

// MARK: - Noise

/// Whisper fills near-silent audio with polite filler ("Thank you." again and again), and a meeting
/// has long quiet stretches: pieces with a little room noise or a faint sound get past the silence
/// check and come back as that. Such text is dropped when the piece was too quiet to be speech.
public enum MeetingNoise {
    /// A piece whose loudest 50 ms stays under this (about -40 dBFS) holds no speech meant to be heard.
    public static let quiet: Float = 0.01

    static let fillers: Set<String> = [
        "thank you", "thanks", "thank you very much", "thank you so much", "thanks for watching",
        "bye", "bye bye", "bye-bye", "you", "okay", "ok", "so", "oh", "hmm", "mm",
    ]

    /// True when `text` is only filler and the piece it came from was quiet.
    public static func isInvented(_ text: String, loudest: Float) -> Bool {
        loudest < quiet && isOnlyFiller(text)
    }

    /// True when every sentence of `text` is one of the polite fillers Whisper makes up.
    static func isOnlyFiller(_ text: String) -> Bool {
        let sentences = text.lowercased()
            .split(whereSeparator: { ".!?,…".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return sentences.allSatisfy(fillers.contains)
    }

    /// A note for the meeting file when one side stayed quiet for the whole meeting, or nil.
    /// `loudest` is the loudest moment heard from that side, nil if it recorded nothing at all.
    public static func warning(for speaker: Speaker, loudest: Float?, device: String?, minutes: Double) -> String? {
        guard minutes >= 2, (loudest ?? 0) < quiet else { return nil }
        switch speaker {
        case .me:
            let mic = device.map { "“\($0)”" } ?? "The microphone"
            return "\(mic) picked up no speech during this meeting. If you talked, check its input level in "
                + "System Settings → Sound → Input, or pick another in Settings → Speech → Microphone."
        case .others:
            return "The call's audio was silent during this meeting, so the other people are missing. If they "
                + "spoke, check that Murmur is allowed in System Settings → Privacy & Security → Screen & System "
                + "Audio Recording, in both lists (turn it off and on again after an update), then restart Murmur."
        }
    }
}

// MARK: - Transcript

/// One piece of transcribed text from one side of the meeting.
public struct MeetingSegment: Sendable, Equatable {
    /// Seconds from the start of the meeting.
    public var start: TimeInterval
    public var speaker: Speaker
    public var text: String

    public init(start: TimeInterval, speaker: Speaker, text: String) {
        self.start = start
        self.speaker = speaker
        self.text = text
    }
}

/// Everything said in a meeting, from both sides, in time order.
public struct MeetingTranscript: Sendable, Equatable {
    public private(set) var segments: [MeetingSegment] = []

    public init(segments: [MeetingSegment] = []) {
        segments.forEach { add($0) }
    }

    public var isEmpty: Bool { segments.isEmpty }

    /// Adds timed text from one chunk, offset by where the chunk sits in the meeting.
    public mutating func add(_ timed: [TimedText], chunkStart: TimeInterval, speaker: Speaker) {
        for piece in timed {
            let text = TranscriptFilter.clean(piece.text)
            guard !text.isEmpty else { continue }
            add(MeetingSegment(start: chunkStart + piece.start, speaker: speaker, text: text))
        }
    }

    public mutating func add(_ segment: MeetingSegment) {
        let index = segments.firstIndex { $0.start > segment.start } ?? segments.endIndex
        segments.insert(segment, at: index)
    }

    /// Without headphones the mic also hears the call. A "Me" segment that mostly repeats
    /// what "Others" said around the same time is that echo, so it is left out.
    ///
    /// The segments are in time order, so the "Others" segments near each "Me" segment are found
    /// with a window that only moves forward, rather than by checking every pair: a long meeting
    /// has thousands of segments.
    public func withoutEcho(window: TimeInterval = 20) -> [MeetingSegment] {
        let others = segments.filter { $0.speaker == .others }
        var lower = 0
        var upper = 0
        return segments.filter { segment in
            guard segment.speaker == .me else { return true }
            // Skip what is too long before this segment; it is too early for every later one too.
            while lower < others.count, others[lower].start < segment.start,
                  abs(others[lower].start - segment.start) > window {
                lower += 1
            }
            upper = max(upper, lower)
            // Take in everything up to the last segment close enough after this one.
            while upper < others.count,
                  others[upper].start <= segment.start || abs(others[upper].start - segment.start) <= window {
                upper += 1
            }
            let nearby = others[lower..<upper].filter { abs($0.start - segment.start) <= window }
                .map(\.text).joined(separator: " ")
            return !Self.isEcho(segment.text, of: nearby)
        }
    }

    static func words(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    /// True when most of `mine` also appears in `theirs`.
    static func isEcho(_ mine: String, of theirs: String) -> Bool {
        let mineWords = words(mine)
        guard !mineWords.isEmpty else { return false }
        let theirWords = Set(words(theirs))
        guard !theirWords.isEmpty else { return false }
        // One or two words ("yeah", "sounds good") are too common to call an echo.
        guard mineWords.count >= 3 else { return false }
        let shared = mineWords.filter { theirWords.contains($0) }.count
        return Double(shared) / Double(mineWords.count) >= 0.7
    }

    /// Consecutive segments by the same speaker, joined into turns. A turn covers at most two
    /// minutes, so a long stretch of one speaker still gets a timestamp now and then.
    public func turns() -> [MeetingSegment] {
        var turns: [MeetingSegment] = []
        for segment in withoutEcho() {
            if var last = turns.last, last.speaker == segment.speaker, segment.start - last.start < 120 {
                last.text += " " + segment.text
                turns[turns.count - 1] = last
            } else {
                turns.append(segment)
            }
        }
        return turns
    }

    /// "[12:03] Me: …" lines, for the summarizer.
    public func plainText() -> String {
        turns().map { "[\(Self.clock($0.start))] \($0.speaker.rawValue): \($0.text)" }.joined(separator: "\n")
    }

    public func markdown() -> String {
        turns().map { "**[\(Self.clock($0.start))] \($0.speaker.rawValue):** \($0.text)" }.joined(separator: "\n\n")
    }

    public static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%02d:%02d", s / 60, s % 60)
    }
}

// MARK: - Notes file

/// The Markdown file a meeting is saved as: title, details, summary, then the transcript.
public enum MeetingNotes {
    public static let summaryPlaceholder = "_The summary is written when the meeting ends._"

    /// What the Summary section says when the summary could not be written.
    public static func summaryFailed(_ error: Error) -> String {
        "_The summary failed: \(error). The full transcript is below._"
    }

    /// What the Summary section says when there was no language model to write one.
    public static let noModelForSummary =
        "_No summary: no language model was found. Start Ollama or LM Studio (or add an API key) before your next meeting._"

    /// Whether a Summary section holds one of Murmur's notes rather than a summary. The notes
    /// above are written in italics, which is how they are told apart.
    static func isNote(_ summary: String) -> Bool {
        summary.hasPrefix("_")
    }

    public static func markdown(title: String, details: String, summary: String?, transcript: MeetingTranscript) -> String {
        var text = "# \(title)\n\n\(details)\n\n## Summary\n\n"
        text += (summary?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? summaryPlaceholder
        text += "\n\n## Transcript\n\n"
        text += transcript.isEmpty ? "_Nothing transcribed yet._" : transcript.markdown()
        return text + "\n"
    }

    /// "2026-09-23 1530 Meeting.md", in the given time zone.
    public static func fileName(for date: Date, timeZone: TimeZone = .current) -> String {
        fileNameDateFormatter(timeZone: timeZone).string(from: date) + " Meeting.md"
    }

    /// A file name in `folder` that does not exist yet.
    public static func availableURL(in folder: URL, for date: Date) -> URL {
        FileManager.default.availableURL(in: folder, fileName: fileName(for: date))
    }

    /// Reads and writes the "2026-09-23 1530" a meeting's file name starts with.
    static func fileNameDateFormatter(timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        return formatter
    }
}

// MARK: - Summary

/// Turns a transcript into notes: summary, decisions, action items, open questions.
/// Long meetings are summarized in parts first so they fit a local model's context.
public struct MeetingSummarizer: Sendable {
    public var chat: ChatModel
    public var timeout: TimeInterval
    /// About 4,000 tokens per part: fits the default context of most local models.
    public var wordsPerPart: Int

    /// The context window a local model needs for one part: about 4,000 tokens of transcript, the
    /// instructions, and a reply of up to 2,048 tokens.
    public static let contextTokens = 8192

    public init(chat: ChatModel, timeout: TimeInterval = 600, wordsPerPart: Int = 3000) {
        self.chat = chat
        self.timeout = timeout
        self.wordsPerPart = wordsPerPart
    }

    static let speakers = """
    "Me" is the person who recorded the meeting. "Others" is everyone else on the call; the transcript \
    cannot tell them apart, so use people's names when the conversation makes them clear.
    """

    static let notesSystem = """
    You write meeting notes from a transcript. \(speakers)

    Reply in Markdown with exactly these four sections, in this order:
    ### Summary
    3 to 6 bullets on what was discussed and concluded.
    ### Decisions
    Bullets. Write "None." if there were none.
    ### Action items
    One "- [ ] **Owner**: task (due date if one was said)" per line. Use "Me" or a name as the owner. Write "None." if there were none.
    ### Open questions
    Bullets. Write "None." if there were none.

    Only use what is in the transcript; do not invent names, numbers or dates. The transcript comes from \
    speech recognition, so read past obvious mis-hearings. No preamble, nothing after the last section.
    """

    static let partSystem = """
    You are taking notes on one part of a longer meeting transcript. \(speakers)
    Write concise bullets covering the topics discussed, any decisions, any action items with their \
    owners, and open questions. Only use what is in this part. No preamble.
    """

    public func summarize(_ transcript: MeetingTranscript) async throws -> String {
        let lines = transcript.plainText().split(separator: "\n").map(String.init)
        guard !lines.isEmpty else { return "" }
        let parts = Self.split(lines, wordsPerPart: wordsPerPart)
        if parts.count == 1 {
            return try await chat.complete(system: Self.notesSystem, user: "<transcript>\n\(parts[0])\n</transcript>",
                                           maxTokens: 2048, timeout: timeout)
        }
        let labeled = try await partNotes(parts).enumerated().map { "Notes on part \($0.offset + 1):\n\($0.element)" }
        return try await chat.complete(
            system: Self.notesSystem,
            user: "These are notes on each part of one meeting, in order. Combine them into the final notes.\n\n"
                + labeled.joined(separator: "\n\n"),
            maxTokens: 2048, timeout: timeout)
    }

    /// Notes on each part, in order. As many parts at once as the model takes (`parallelRequests`):
    /// a hosted API writes them side by side, a model on this Mac one after another.
    func partNotes(_ parts: [String]) async throws -> [String] {
        let chat = chat
        let timeout = timeout
        let width = max(1, chat.parallelRequests)
        return try await withThrowingTaskGroup(of: (Int, String).self) { group in
            var notes = [String](repeating: "", count: parts.count)
            for (index, part) in parts.enumerated() {
                try Task.checkCancellation()
                // At most `width` in flight: wait for one to finish before starting the next.
                if index >= width, let (done, text) = try await group.next() { notes[done] = text }
                let user = "Part \(index + 1) of \(parts.count):\n<transcript>\n\(part)\n</transcript>"
                group.addTask {
                    (index, try await chat.complete(system: Self.partSystem, user: user, maxTokens: 1024, timeout: timeout))
                }
            }
            for try await (index, text) in group { notes[index] = text }
            return notes
        }
    }

    static func split(_ lines: [String], wordsPerPart: Int) -> [String] {
        var parts: [String] = []
        var current: [String] = []
        var count = 0
        for line in lines {
            let words = line.wordCount
            if count + words > wordsPerPart, !current.isEmpty {
                parts.append(current.joined(separator: "\n"))
                current = []
                count = 0
            }
            current.append(line)
            count += words
        }
        if !current.isEmpty { parts.append(current.joined(separator: "\n")) }
        return parts
    }
}
