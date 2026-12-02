#if os(macOS)
import AppKit
import MurmurCore

/// Housekeeping on the app itself: relaunching, clearing macOS's privacy decisions about it, and
/// deleting what it keeps on this Mac.
enum AppMaintenance {
    /// The privacy services macOS asks about for Murmur, by their `tccutil` names.
    static let accessibility = "Accessibility"
    static let inputMonitoring = "ListenEvent"
    static let screenRecording = "ScreenCapture"
    static let systemAudio = "AudioCapture"
    static let microphone = "Microphone"

    /// Opens this copy of Murmur again once this process has ended, then quits. Quitting can take a
    /// while (a meeting being recorded is saved first), so the new launch waits for the old process
    /// rather than for a fixed time. The app's path goes in as `$0`, so it needs no quoting.
    @MainActor
    static func relaunch() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        let pid = ProcessInfo.processInfo.processIdentifier
        process.arguments = ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"",
                             Bundle.main.bundleURL.path]
        do {
            try process.run()
        } catch {
            NSLog("Murmur: could not schedule the relaunch: %@", "\(error)")
        }
        NSApp.terminate(nil)
    }

    /// Clears macOS's decisions about these privacy services for `bundleID`, so it asks again.
    /// Runs `tccutil` off the main thread, one service after another.
    static func resetPrivacy(_ services: [String], bundleID: String) async {
        for service in services {
            do {
                let result = try await ProcessRunner.run("/usr/bin/tccutil", arguments: ["reset", service, bundleID])
                if result.status != 0 {
                    NSLog("Murmur: tccutil reset %@ failed: %@", service, result.stderr)
                }
            } catch {
                NSLog("Murmur: could not run tccutil: %@", "\(error)")
            }
        }
    }

    /// Deletes Murmur's settings folder: settings, API keys, speech models and whisper-server's
    /// state. `MURMUR_HOME` can point that folder anywhere, even at your home folder, so outside the
    /// default location only the files Murmur itself puts there are deleted. Runs off the main thread.
    static func removeSettingsFolder() async {
        let fm = FileManager.default
        let folder = AppPaths.directory.standardizedFileURL
        let standard = URL(fileURLWithPath: AppPaths.expandTilde("~/.config/murmur"), isDirectory: true).standardizedFileURL
        if folder.path == standard.path {
            try? fm.removeItem(at: folder)
            return
        }
        for name in ["config.json", ".env", "whisper-server.pid", "whisper-server.log"] {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
        let models = folder.appendingPathComponent("models")
        for option in WhisperModelOption.catalog {
            let model = option.localURL(in: folder)
            try? fm.removeItem(at: model)
            try? fm.removeItem(atPath: CoreMLEncoder.path(forModel: model.path))
        }
        for empty in [models, folder] where (try? fm.contentsOfDirectory(atPath: empty.path))?.isEmpty == true {
            try? fm.removeItem(at: empty)
        }
    }
}
#endif
