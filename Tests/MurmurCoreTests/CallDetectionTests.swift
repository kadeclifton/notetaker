import XCTest
@testable import MurmurCore

final class CallDetectorTests: XCTestCase {
    func testStopsWantingToLookOnceItHasDecided() {
        var detector = CallDetector(settle: 5)
        let t0 = Date(timeIntervalSince1970: 1000)
        XCTAssertFalse(detector.wantsAnotherLook(now: t0), "nothing busy: nothing to watch")
        // A mic busy without a meeting app: watch while it settles, then stop.
        XCTAssertNil(detector.update(micBusy: true, runningApps: ["com.apple.VoiceMemos"], murmurRecording: false, now: t0))
        XCTAssertTrue(detector.wantsAnotherLook(now: t0.addingTimeInterval(2)))
        XCTAssertNil(detector.update(micBusy: true, runningApps: ["com.apple.VoiceMemos"], murmurRecording: false, now: t0.addingTimeInterval(6)))
        XCTAssertFalse(detector.wantsAnotherLook(now: t0.addingTimeInterval(6.5)))
        // A meeting app launching later still gets its offer, from the launch notification's look.
        XCTAssertEqual(detector.update(micBusy: true, runningApps: ["us.zoom.xos"], murmurRecording: false, now: t0.addingTimeInterval(60)), "Zoom")
        XCTAssertFalse(detector.wantsAnotherLook(now: t0.addingTimeInterval(61)), "offered: done until the mic goes quiet")
        // Murmur's own recording: never offered, so nothing to watch.
        var recording = CallDetector(settle: 5)
        XCTAssertNil(recording.update(micBusy: true, runningApps: ["us.zoom.xos"], murmurRecording: true, now: t0))
        XCTAssertFalse(recording.wantsAnotherLook(now: t0.addingTimeInterval(1)))
    }

    func testOffersOncePerCallAfterSettling() {
        var detector = CallDetector(settle: 5)
        let t0 = Date(timeIntervalSince1970: 1000)
        XCTAssertNil(detector.update(micBusy: true, runningApps: ["us.zoom.xos"], murmurRecording: false, now: t0))
        XCTAssertEqual(detector.update(micBusy: true, runningApps: ["us.zoom.xos"], murmurRecording: false, now: t0 + 6), "Zoom")
        XCTAssertNil(detector.update(micBusy: true, runningApps: ["us.zoom.xos"], murmurRecording: false, now: t0 + 20))
        XCTAssertNil(detector.update(micBusy: false, runningApps: ["us.zoom.xos"], murmurRecording: false, now: t0 + 30))
        XCTAssertNil(detector.update(micBusy: true, runningApps: ["us.zoom.xos"], murmurRecording: false, now: t0 + 40))
        XCTAssertEqual(detector.update(micBusy: true, runningApps: ["us.zoom.xos"], murmurRecording: false, now: t0 + 46), "Zoom")
    }

    func testNoOfferWithoutMeetingAppOrWhileMurmurRecords() {
        var detector = CallDetector(settle: 0)
        let now = Date()
        XCTAssertNil(detector.update(micBusy: true, runningApps: ["com.apple.VoiceMemos"], murmurRecording: false, now: now))
        var recording = CallDetector(settle: 0)
        XCTAssertNil(recording.update(micBusy: true, runningApps: ["us.zoom.xos"], murmurRecording: true, now: now))
        XCTAssertNil(recording.update(micBusy: true, runningApps: ["us.zoom.xos"], murmurRecording: false, now: now + 10))
    }
}

final class CallEndDetectorTests: XCTestCase {
    func testCallEndOffer() {
        let t0 = Date(timeIntervalSince1970: 0)
        var call = CallEndDetector(quietApps: 30, silence: 300)
        XCTAssertFalse(call.update(othersUsingMic: true, sinceSpeech: 5, now: t0))
        XCTAssertFalse(call.update(othersUsingMic: false, sinceSpeech: 10, now: t0 + 10))
        XCTAssertTrue(call.update(othersUsingMic: false, sinceSpeech: 45, now: t0 + 45), "the call app let go 35 s ago")
        XCTAssertFalse(call.update(othersUsingMic: false, sinceSpeech: 60, now: t0 + 60), "offered once")
        XCTAssertFalse(call.update(othersUsingMic: true, sinceSpeech: 1, now: t0 + 70), "back on the call")
        XCTAssertFalse(call.update(othersUsingMic: false, sinceSpeech: 5, now: t0 + 80))
        XCTAssertTrue(call.update(othersUsingMic: false, sinceSpeech: 30, now: t0 + 115))

        var room = CallEndDetector(quietApps: 30, silence: 300)
        XCTAssertFalse(room.update(othersUsingMic: false, sinceSpeech: 10, now: t0 + 100), "in-person: no call app ever used the mic")
        XCTAssertTrue(room.update(othersUsingMic: false, sinceSpeech: 301, now: t0 + 400), "but five silent minutes still count")

        var unknown = CallEndDetector(quietApps: 30, silence: 300)
        XCTAssertFalse(unknown.update(othersUsingMic: nil, sinceSpeech: 200, now: t0))
        XCTAssertTrue(unknown.update(othersUsingMic: nil, sinceSpeech: 300, now: t0 + 100))
    }
}
