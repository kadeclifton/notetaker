import XCTest
@testable import MurmurCore

final class HeardTextTests: XCTestCase {
    let fan = AudioLevels(noise(seconds: 2, rms: 0.005))
    let speaking = AudioLevels(noise(seconds: 1, rms: 0.005) + tone(seconds: 1))
    let quietMic = AudioLevels(noise(seconds: 1, rms: 0.0004) + tone(seconds: 1, level: 0.004))

    func testMadeUpThanksFromNoiseIsDropped() {
        XCTAssertEqual(TranscriptFilter.clean(" Thank you.", levels: fan, prompts: []), "")
        XCTAssertEqual(TranscriptFilter.clean("Thanks. Bye.", levels: fan, prompts: []), "")
    }

    func testARealThankYouSurvives() {
        XCTAssertEqual(TranscriptFilter.clean(" Thank you.", levels: speaking, prompts: []), "Thank you.")
        XCTAssertEqual(TranscriptFilter.clean(" Thank you.", levels: quietMic, prompts: []), "Thank you.",
                       "quiet speech still stands out from the room")
        XCTAssertEqual(TranscriptFilter.clean(" Thank you.", levels: nil, prompts: []), "Thank you.")
        XCTAssertEqual(TranscriptFilter.clean("Thank you for the notes.", levels: fan, prompts: []),
                       "Thank you for the notes.", "more than filler is kept even from a noisy clip")
    }

    func testLoopsAreKeptOnce() {
        XCTAssertEqual(TranscriptFilter.collapsingRepeats(
            "I'm going to the store. I'm going to the store. I'm going to the store. I'm going to the store."),
            "I'm going to the store.")
        XCTAssertEqual(TranscriptFilter.collapsingRepeats("We need to ship. Ship it, ship it, ship it today."),
                       "We need to ship. Ship it, today.")
        XCTAssertEqual(TranscriptFilter.collapsingRepeats("and the the the the the cat"), "and the cat")
        XCTAssertEqual(TranscriptFilter.clean("All right. All right. All right. Let's start.", levels: nil, prompts: []),
                       "All right. Let's start.")
    }

    func testRealRepetitionSurvives() {
        for text in ["No, no, no, that's wrong.", "It was very, very good.", "Go, go, go!",
                     "Thank you. Thank you so much.", "One, two, three, four.", "Hi."] {
            XCTAssertEqual(TranscriptFilter.collapsingRepeats(text), text)
        }
    }

    func testAnEchoOfThePromptIsDropped() {
        let vocabulary = "Kubernetes, Anthropic, Murmur."
        XCTAssertEqual(TranscriptFilter.clean(" Kubernetes, Anthropic, Murmur.", levels: speaking, prompts: [vocabulary]), "")
        XCTAssertEqual(TranscriptFilter.clean("We run Kubernetes.", levels: speaking, prompts: [vocabulary]),
                       "We run Kubernetes.")
        // One or two words could have been said; dropped only when nothing was heard.
        XCTAssertEqual(TranscriptFilter.clean("Murmur.", levels: speaking, prompts: ["Murmur."]), "Murmur.")
        XCTAssertEqual(TranscriptFilter.clean("Murmur.", levels: fan, prompts: ["Murmur."]), "")
    }

    func testPromptCarriesCorrectedWords() {
        var context = PromptContext(vocabulary: "Murmur.", corrections: [Correction(heard: "cloud code", write: "Claude Code")],
                                    maxWords: 6)
        XCTAssertEqual(context.prompt, "Murmur.")
        context.add("We tried cloud code today.")
        XCTAssertEqual(context.prompt, "Murmur. We tried Claude Code today.")
        context.add("It went well, mostly.")
        XCTAssertEqual(context.recentText, "Code today. It went well, mostly.", "only the last six words")
        XCTAssertEqual(context.promptParts,
                       ["Murmur. Code today. It went well, mostly.", "Murmur.", "Code today. It went well, mostly."])
        XCTAssertNil(PromptContext(vocabulary: nil).prompt)
        XCTAssertNil(PromptContext(vocabulary: " ").prompt)
    }

    func testMeetingSegmentsFeedTheContext() {
        var others = PromptContext(vocabulary: nil)
        others.add([TimedText(start: 0, end: 2, text: " Let's look at the"), TimedText(start: 2, end: 3, text: " [BLANK_AUDIO]"),
                    TimedText(start: 3, end: 5, text: " roadmap first.")])
        XCTAssertEqual(others.prompt, "Let's look at the roadmap first.")
    }
}
