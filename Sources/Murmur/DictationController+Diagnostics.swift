#if os(macOS)
import AppKit
import MurmurCore

/// Copy Diagnostics: settings and state for a bug report.
extension DictationController {
    func copyDiagnostics() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(diagnostics(), forType: .string)
        flash("Diagnostics copied")
    }

    /// Settings and state for a bug report. Nothing dictated, no API keys.
    private func diagnostics() -> String {
        var d = Diagnostics()
        let info = ProcessInfo.processInfo
        d.add("Murmur", updater.currentVersion)
        d.add("macOS", info.operatingSystemVersionString)
        d.add("Mac", [Self.sysctl("hw.model"), Self.sysctl("machdep.cpu.brand_string")].compactMap { $0 }.joined(separator: ", "))
        d.add("Memory", "\(info.physicalMemory / 1_073_741_824) GB")
        d.add("Hotkey", "\(config.hotkey) (\(hotkeyIsListening ? "listening" : "NOT listening"))")
        d.add("Modes", modesDescription)
        d.add("Transcription", transcriberName)
        if usesLocalWhisper {
            d.add("Neural Engine", neuralEngineOn ? "on" : (neuralEngineAvailable ? "off" : "not available"))
            d.add("whisper.cpp", whisperBinaryPath ?? "not found")
            d.add("Speech model", whisperModelPath + (whisperModelInstalled ? "" : " (missing)"))
        }
        d.add("Cleanup", cleanerName)
        d.add("Compose", composerName)
        d.add("Summaries", summaryName)
        d.add("Local LLM", localLLM.map { "\($0.server), \($0.models.count) models" } ?? "none found")
        d.add("API keys", [HostedAPI.groq, .openAI, .anthropic].filter { $0.key(in: env) != nil }.map(\.name).joined(separator: ", "))
        d.add("Microphone", (AudioDevices.current()?.name ?? "none") + (microphoneUID == nil ? " (system default)" : " (picked)"))
        d.add("Permissions", [
            "microphone \(Permissions.microphone == .authorized ? "yes" : "no")",
            "accessibility \(Permissions.accessibility ? "yes" : "no")",
            "input monitoring \(Permissions.inputMonitoring ? "yes" : "no")",
        ].joined(separator: ", "))
        d.add("Insertion", config.insertion.method.rawValue)
        d.add("Pill", config.feedback.pill ? pillPosition.title : "off")
        d.add("Snippets", "\(config.snippets.count)")
        d.add("Last dictation", lastTiming)
        d.add("Problems", problems.joined(separator: " | "))
        d.add("Last issue", lastFailure)
        let errors = errorLog.lines()
        d.add("Recent errors", errors.isEmpty ? "none" : "\(errors.count), newest first")
        for (index, line) in errors.enumerated() { d.add("  \(index + 1)", line) }
        return d.text
    }

    private static func sysctl(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }
}
#endif
