import Foundation

/// Decides when to offer meeting notes: another app has held the microphone for a few seconds
/// while a meeting app is running. Offers once per call, never while Murmur itself is recording.
public struct CallDetector: Sendable {
    /// Apps whose microphone use means a call. Browsers count too (Meet, Teams on the web).
    public static let meetingApps: [String: String] = [
        "us.zoom.xos": "Zoom",
        "com.microsoft.teams2": "Microsoft Teams",
        "com.microsoft.teams": "Microsoft Teams",
        "com.apple.FaceTime": "FaceTime",
        "com.cisco.webexmeetingsapp": "Webex",
        "Cisco-Systems.Spark": "Webex",
        "com.tinyspeck.slackmacgap": "Slack",
        "com.hnc.Discord": "Discord",
        "com.google.Chrome": "your browser",
        "com.apple.Safari": "your browser",
        "company.thebrowser.Browser": "your browser",
        "org.mozilla.firefox": "your browser",
        "com.microsoft.edgemac": "your browser",
        "com.brave.Browser": "your browser",
    ]

    /// How long the microphone must stay busy before offering, so a quick voice memo does not count.
    public var settle: TimeInterval
    private var busySince: Date?
    private var offered = false

    public init(settle: TimeInterval = 5) { self.settle = settle }

    /// - Parameters:
    ///   - micBusy: some app other than Murmur is using a microphone.
    ///   - runningApps: bundle IDs of running apps, frontmost first.
    ///   - murmurRecording: Murmur is dictating or already taking meeting notes.
    /// - Returns: the app to name in the offer, once per call.
    public mutating func update(micBusy: Bool, runningApps: [String], murmurRecording: Bool, now: Date = Date()) -> String? {
        guard micBusy else {
            busySince = nil
            offered = false
            return nil
        }
        if murmurRecording {
            // A call Murmur is already part of, or dictation holding the mic: never offer for it.
            offered = true
            return nil
        }
        let since = busySince ?? now
        busySince = since
        guard !offered, now.timeIntervalSince(since) >= settle,
              let app = runningApps.lazy.compactMap({ Self.meetingApps[$0] }).first else { return nil }
        offered = true
        return app
    }

    /// Whether looking again soon could change the answer: the microphone is busy, nothing has been
    /// offered for it, and it has not been busy long enough to settle. Once it has, only a meeting
    /// app starting or the microphone going quiet changes anything, and both are announced, so
    /// there is no need to keep checking every couple of seconds for the rest of the call.
    public func wantsAnotherLook(now: Date = Date()) -> Bool {
        guard let busySince, !offered else { return false }
        return now.timeIntervalSince(busySince) < settle + 1
    }
}

/// Decides when to offer to stop meeting notes: the call's app has not been using the microphone
/// for a while, or (when macOS cannot say which app uses it) nobody has spoken for several minutes.
public struct CallEndDetector: Sendable {
    public var quietApps: TimeInterval
    public var silence: TimeInterval
    private var appsQuietSince: Date?
    private var offered = false
    /// Another app used the mic during this meeting, so it is a call (not a meeting in the room,
    /// where Murmur is the only one listening).
    private var sawCall = false

    public init(quietApps: TimeInterval = 30, silence: TimeInterval = 300) {
        self.quietApps = quietApps
        self.silence = silence
    }

    /// - Parameters:
    ///   - othersUsingMic: another app is recording from a microphone; nil when macOS can't tell.
    ///   - sinceSpeech: seconds since anyone was heard in the meeting.
    /// - Returns: true once, when it is time to offer.
    public mutating func update(othersUsingMic: Bool?, sinceSpeech: TimeInterval, now: Date = Date()) -> Bool {
        if othersUsingMic == true {
            // The call is going (again): offer afresh next time it goes quiet.
            sawCall = true
            appsQuietSince = nil
            offered = false
        }
        guard !offered else { return false }
        var ended = sinceSpeech >= silence
        if othersUsingMic == false, sawCall {
            let since = appsQuietSince ?? now
            appsQuietSince = since
            ended = ended || now.timeIntervalSince(since) >= quietApps
        }
        if ended { offered = true }
        return ended
    }
}
