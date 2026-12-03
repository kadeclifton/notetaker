import XCTest
@testable import MurmurCore

final class AudioChunkerTests: XCTestCase {
    func tone(_ seconds: Double, level: Float = 0.2) -> [Float] {
        (0..<Int(seconds * 16_000)).map { sin(Float($0) / 5) * level }
    }

    func testCutsAtThePauseInTheLastThird() {
        var chunker = AudioChunker(target: 30)
        // 25 s of speech, a 0.5 s pause, then more speech.
        let audio = tone(25) + [Float](repeating: 0, count: 8_000) + tone(10)
        let chunks = chunker.append(audio)
        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunks[0].start, 0)
        XCTAssertEqual(chunks[0].duration, 25.25, accuracy: 0.2, "cut inside the pause")
        let rest = chunker.flush()
        XCTAssertEqual(rest?.start ?? 0, chunks[0].duration, accuracy: 0.001)
        XCTAssertEqual((rest?.duration ?? 0) + chunks[0].duration, 35.5, accuracy: 0.001)
        XCTAssertNil(chunker.flush())
    }

    func testCutsAtTheLongestPauseNotTheQuietestMoment() {
        // In a room with a little noise: a short, very quiet gap (a breath mid-sentence), then a
        // long pause at the room's level (the end of a sentence). Both are in the last third.
        let rate = 16_000
        let audio = tone(22) + noise(seconds: 0.25, rms: 0.0005) + tone(3)
            + noise(seconds: 0.8, rms: 0.0015, seed: 2) + tone(10)
        let from = 20 * rate
        let to = 30 * rate
        let old = AudioChunker.quietestCut(in: audio, from: from, to: to)
        XCTAssertEqual(Double(old) / Double(rate), 22.125, accuracy: 0.15, "the quietest 200 ms is the breath")
        let cut = AudioChunker.cutPoint(in: audio, from: from, to: to)
        XCTAssertEqual(Double(cut) / Double(rate), 25.65, accuracy: 0.1, "the middle of the long pause")
    }

    func testFindsPausesAgainstTheRoomsOwnNoise() {
        // A fan at about -42 dBFS everywhere: no frame is anywhere near digital silence.
        let rate = 16_000
        let fan = { (seconds: Double, seed: UInt64) in noise(seconds: seconds, rms: 0.008, seed: seed) }
        let speech = { (seconds: Double) in zip(self.tone(seconds), fan(seconds, 9)).map { $0 + $1 } }
        let audio = speech(23) + fan(0.6, 3) + speech(4) + fan(0.3, 4) + speech(5)
        let cut = AudioChunker.cutPoint(in: audio, from: 20 * rate, to: 30 * rate)
        XCTAssertEqual(Double(cut) / Double(rate), 23.3, accuracy: 0.1)
    }

    func testWithoutAPauseCutsAtTheQuietestMomentAsBefore() {
        let audio = tone(30)
        XCTAssertEqual(AudioChunker.cutPoint(in: audio, from: 320_000, to: 480_000),
                       AudioChunker.quietestCut(in: audio, from: 320_000, to: 480_000))
    }

    func testKeepsTimeAcrossManyAppends() {
        var chunker = AudioChunker(target: 10)
        var chunks: [AudioChunk] = []
        for _ in 0..<25 { chunks += chunker.append(tone(1)) }
        XCTAssertGreaterThanOrEqual(chunks.count, 2)
        for pair in zip(chunks, chunks.dropFirst()) {
            XCTAssertEqual(pair.1.start, pair.0.start + pair.0.duration, accuracy: 0.001)
        }
        XCTAssertLessThan(chunker.pending, 10)
    }
}

final class MeetingTranscriptTests: XCTestCase {
    func testSegmentsAreOrderedAndMergedIntoTurns() {
        var transcript = MeetingTranscript()
        transcript.add([TimedText(start: 0, end: 2, text: " Hi everyone."), TimedText(start: 3, end: 5, text: " [BLANK_AUDIO]")],
                       chunkStart: 0, speaker: .others)
        transcript.add([TimedText(start: 1, end: 3, text: " Morning!")], chunkStart: 5, speaker: .me)
        transcript.add([TimedText(start: 0, end: 4, text: " Let's start with the roadmap.")], chunkStart: 30, speaker: .others)
        transcript.add([TimedText(start: 5, end: 6, text: " First item is Q4.")], chunkStart: 30, speaker: .others)
        XCTAssertEqual(transcript.segments.map(\.start), [0, 6, 30, 35])
        XCTAssertEqual(transcript.plainText(), """
        [00:00] Others: Hi everyone.
        [00:06] Me: Morning!
        [00:30] Others: Let's start with the roadmap. First item is Q4.
        """)
        XCTAssertEqual(transcript.markdown(), """
        **[00:00] Others:** Hi everyone.

        **[00:06] Me:** Morning!

        **[00:30] Others:** Let's start with the roadmap. First item is Q4.
        """)
    }

    func testMicEchoOfTheCallIsDropped() {
        let transcript = MeetingTranscript(segments: [
            MeetingSegment(start: 10, speaker: .others, text: "We should ship the beta on Friday."),
            MeetingSegment(start: 11, speaker: .me, text: "we should ship the beta Friday"),
            MeetingSegment(start: 14, speaker: .me, text: "Sounds good, I'll write the release notes."),
            MeetingSegment(start: 15, speaker: .me, text: "Yeah."),
        ])
        XCTAssertEqual(transcript.withoutEcho().map(\.text),
                       ["We should ship the beta on Friday.", "Sounds good, I'll write the release notes.", "Yeah."])
    }

    /// The echo check as it was: every "Me" segment against every "Others" segment.
    private func withoutEchoAllPairs(_ transcript: MeetingTranscript, window: TimeInterval = 20) -> [MeetingSegment] {
        let others = transcript.segments.filter { $0.speaker == .others }
        return transcript.segments.filter { segment in
            guard segment.speaker == .me else { return true }
            let nearby = others.filter { abs($0.start - segment.start) <= window }.map(\.text).joined(separator: " ")
            return !MeetingTranscript.isEcho(segment.text, of: nearby)
        }
    }

    func testEchoCheckOnALongMeetingMatchesTheFullComparison() {
        // Two hours, with a few phrases said over and over so plenty of "Me" segments are echoes.
        let phrases = ["we should ship the beta on friday", "can you share your screen", "let's move on to the roadmap",
                       "I think the numbers look good", "sounds good to me", "yeah", "who owns the release notes"]
        var state: UInt64 = 42
        func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
        var segments: [MeetingSegment] = []
        var time: TimeInterval = 0
        for _ in 0..<3000 {
            time += Double(next(50)) / 10 // 0 to 5 s apart, sometimes at the same moment
            segments.append(MeetingSegment(start: time, speaker: next(2) == 0 ? .me : .others, text: phrases[next(phrases.count)]))
        }
        let transcript = MeetingTranscript(segments: segments)
        let kept = transcript.withoutEcho()
        XCTAssertEqual(kept, withoutEchoAllPairs(transcript))
        XCTAssertLessThan(kept.count, segments.count, "some echoes were found")
        XCTAssertEqual(transcript.withoutEcho(window: 3), withoutEchoAllPairs(transcript, window: 3))
        XCTAssertEqual(transcript.withoutEcho(window: 0), withoutEchoAllPairs(transcript, window: 0))
    }

    func testClock() {
        XCTAssertEqual(MeetingTranscript.clock(65), "01:05")
        XCTAssertEqual(MeetingTranscript.clock(3725), "1:02:05")
    }

    func testNotesFile() {
        let transcript = MeetingTranscript(segments: [MeetingSegment(start: 0, speaker: .me, text: "Hello.")])
        let notes = MeetingNotes.markdown(title: "Meeting, Sep 23", details: "**Duration:** 1 min", summary: nil, transcript: transcript)
        XCTAssertEqual(notes, """
        # Meeting, Sep 23

        **Duration:** 1 min

        ## Summary

        \(MeetingNotes.summaryPlaceholder)

        ## Transcript

        **[00:00] Me:** Hello.

        """)
        let date = Date(timeIntervalSince1970: 1_790_350_200) // 2026-09-25 15:30 UTC
        XCTAssertEqual(MeetingNotes.fileName(for: date, timeZone: TimeZone(identifier: "UTC")!), "2026-09-25 1530 Meeting.md")
    }

    func testAvailableURLNeverOverwrites() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let date = Date()
        let first = MeetingNotes.availableURL(in: dir, for: date)
        try Data().write(to: first)
        let second = MeetingNotes.availableURL(in: dir, for: date)
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(second.lastPathComponent.hasSuffix(" Meeting 2.md"))
    }
}

final class MeetingSummarizerTests: XCTestCase {
    let transcript = MeetingTranscript(segments: [
        MeetingSegment(start: 0, speaker: .others, text: "Can you send the deck by Friday?"),
        MeetingSegment(start: 5, speaker: .me, text: "Yes, I'll send it Thursday."),
    ])

    func testShortMeetingIsOneCall() async throws {
        let log = ChatLog()
        let summarizer = MeetingSummarizer(chat: FakeChat { system, user in
            log.record(system, user)
            return "### Summary\n- Deck due Thursday."
        })
        let notes = try await summarizer.summarize(transcript)
        XCTAssertEqual(notes, "### Summary\n- Deck due Thursday.")
        XCTAssertEqual(log.calls.count, 1)
        XCTAssertTrue(log.calls[0].system.contains("### Action items"))
        XCTAssertEqual(log.calls[0].user, "<transcript>\n[00:00] Others: Can you send the deck by Friday?\n[00:05] Me: Yes, I'll send it Thursday.\n</transcript>")
    }

    func testLongMeetingIsSummarizedInParts() async throws {
        let log = ChatLog()
        let summarizer = MeetingSummarizer(chat: FakeChat { system, user in
            log.record(system, user)
            return "notes"
        }, wordsPerPart: 8)
        _ = try await summarizer.summarize(transcript)
        XCTAssertEqual(log.calls.count, 3, "two parts, then one combine")
        XCTAssertTrue(log.calls[0].user.hasPrefix("Part 1 of 2:"))
        XCTAssertTrue(log.calls[2].user.contains("Notes on part 2:\nnotes"))
        XCTAssertEqual(log.calls[2].system, MeetingSummarizer.notesSystem)
    }

    /// Six turns of more than 8 words each: six parts at `wordsPerPart: 8`.
    var longTranscript: MeetingTranscript {
        MeetingTranscript(segments: (0..<6).map { index in
            MeetingSegment(start: TimeInterval(index * 200), speaker: index.isMultiple(of: 2) ? .others : .me,
                           text: "Point number \(index + 1) about the launch plan and the beta.")
        })
    }

    func testHostedModelWritesPartsSideBySideInOrder() async throws {
        let flight = InFlight()
        let log = ChatLog()
        var chat = FakeChat { system, user in
            log.record(system, user)
            guard system == MeetingSummarizer.partSystem else { return "final" }
            await flight.enter()
            try await Task.sleep(nanoseconds: 30_000_000)
            await flight.leave()
            let part = user.split(separator: " ")[1]
            return "notes for \(part)"
        }
        chat.parallelRequests = 3
        let summary = try await MeetingSummarizer(chat: chat, wordsPerPart: 8).summarize(longTranscript)
        XCTAssertEqual(summary, "final")
        let most = await flight.most
        XCTAssertEqual(most, 3, "three parts at a time, never more")
        let combine = try XCTUnwrap(log.calls.last).user
        let order = (1...6).map { "Notes on part \($0):\nnotes for \($0)" }.joined(separator: "\n\n")
        XCTAssertTrue(combine.hasSuffix(order), "the combine call lists the parts in order")
    }

    func testLocalModelWritesPartsOneAtATime() async throws {
        let flight = InFlight()
        let chat = FakeChat { system, _ in
            guard system == MeetingSummarizer.partSystem else { return "final" }
            await flight.enter()
            try await Task.sleep(nanoseconds: 5_000_000)
            await flight.leave()
            return "notes"
        }
        _ = try await MeetingSummarizer(chat: chat, wordsPerPart: 8).summarize(longTranscript)
        let most = await flight.most
        XCTAssertEqual(most, 1)
    }

    func testAPartFailingFailsTheSummary() async {
        var chat = FakeChat { system, user in
            if system == MeetingSummarizer.partSystem, user.hasPrefix("Part 2 ") { throw URLError(.timedOut) }
            return "notes"
        }
        chat.parallelRequests = 3
        do {
            _ = try await MeetingSummarizer(chat: chat, wordsPerPart: 8).summarize(longTranscript)
            XCTFail("expected the part's error")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .timedOut)
        }
    }

    func testEmptyTranscriptNeedsNoModel() async throws {
        let summarizer = MeetingSummarizer(chat: FakeChat { _, _ in XCTFail("no call"); return "" })
        let notes = try await summarizer.summarize(MeetingTranscript())
        XCTAssertEqual(notes, "")
    }
}

final class MeetingNoiseTests: XCTestCase {
    func testFillerFromQuietPiecesIsDropped() {
        XCTAssertTrue(MeetingNoise.isInvented("Thank you.", loudest: 0.004))
        XCTAssertTrue(MeetingNoise.isInvented("Thank you. Thank you.", loudest: 0.004))
        XCTAssertTrue(MeetingNoise.isInvented(" Bye! ", loudest: 0.004))
        XCTAssertTrue(MeetingNoise.isInvented("", loudest: 0.004))
    }

    func testRealSpeechIsKept() {
        // Said out loud, "thank you" is real.
        XCTAssertFalse(MeetingNoise.isInvented("Thank you.", loudest: 0.08))
        // Anything beyond filler is kept even from a quiet piece.
        XCTAssertFalse(MeetingNoise.isInvented("Thank you, see you Thursday.", loudest: 0.004))
        XCTAssertFalse(MeetingNoise.isInvented("Let's ship it.", loudest: 0.004))
    }

    func testWarningsWhenASideStaysSilent() {
        let mic = MeetingNoise.warning(for: .me, loudest: 0.0005, device: "MacBook Pro Microphone", minutes: 23)
        XCTAssertEqual(mic?.hasPrefix("“MacBook Pro Microphone” picked up no speech"), true)
        XCTAssertNotNil(MeetingNoise.warning(for: .others, loudest: nil, device: nil, minutes: 23))
        XCTAssertNil(MeetingNoise.warning(for: .others, loudest: 0.12, device: nil, minutes: 23), "heard them")
        XCTAssertNil(MeetingNoise.warning(for: .me, loudest: 0, device: nil, minutes: 1), "too short to judge")
    }
}
