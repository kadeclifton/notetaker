#if os(macOS)
import Foundation
import MurmurCore

/// The local speech model: whether whisper.cpp and a model are in place, switching models, and
/// running the encoder on the Neural Engine.
extension DictationController {
    // MARK: Setup

    /// True when dictation goes through whisper.cpp on this Mac (no Groq/OpenAI key in use).
    var usesLocalWhisper: Bool {
        switch config.transcription.engine {
        case .local: return true
        case .groq, .openai, .apple: return false
        case .auto: return HostedAPI.groq.key(in: env) == nil && HostedAPI.openAI.key(in: env) == nil
        }
    }

    /// The whisper-server, else whisper-cli, Murmur would run; nil when there is neither.
    var whisperBinaryPath: String? {
        let configured = config.transcription.whisperCpp.binary
        return WhisperCppTranscriber.locateServer(configuredCli: configured)
            ?? WhisperCppTranscriber.locateBinary(configured: configured)
    }

    var whisperInstalled: Bool { whisperBinaryPath != nil }

    var whisperModelPath: String { AppPaths.resolve(config.transcription.whisperCpp.model) }
    var whisperModelInstalled: Bool { FileManager.default.fileExists(atPath: whisperModelPath) }
    var currentWhisperModel: WhisperModelOption? { WhisperModelOption.matching(path: config.transcription.whisperCpp.model) }

    /// Anything missing that stops dictation from working.
    var needsSetup: Bool {
        (usesLocalWhisper && (!whisperInstalled || !whisperModelInstalled))
            || Permissions.microphone != .authorized
            || !Permissions.accessibility
            || !hotkeyIsListening
    }

    /// Switches dictation to a catalog model, downloading it first if needed.
    func selectWhisperModel(_ option: WhisperModelOption) {
        if FileManager.default.fileExists(atPath: option.localURL().path) {
            useWhisperModel(option)
        } else {
            downloader.download(option)
            onChange?()
        }
    }

    /// Points the settings file at a downloaded model and reloads.
    func useWhisperModel(_ option: WhisperModelOption) {
        let fallback = "Downloaded \(option.fileName). Set transcription.whisperCpp.model to \"\(option.configPath)\" in the settings file."
        guard writeSettings(fallback, { try ConfigFileEdit.setWhisperModel(option.configPath, in: AppPaths.configFile) }) else {
            return
        }
        reloadConfig()
        flash("Speech model: \(option.title)")
        // The Neural Engine was on for the old model: fetch the new model's encoder too.
        if neuralEngineWanted && neuralEngineAvailable && !neuralEngineOn { setNeuralEngine(true) }
    }

    // MARK: Neural Engine

    /// The whisper-server in use is the one shipped inside Murmur (built with Core ML), and the
    /// model is one whose Core ML encoder can be downloaded.
    var neuralEngineAvailable: Bool {
        guard usesLocalWhisper, config.transcription.whisperCpp.keepModelLoaded, currentWhisperModel != nil,
              let bundled = WhisperCppTranscriber.bundledDirectory,
              let server = WhisperCppTranscriber.locateServer(configuredCli: config.transcription.whisperCpp.binary) else { return false }
        return server.hasPrefix(bundled + "/")
    }

    /// The current model's Core ML encoder is in place, so its encoder runs on the Neural Engine.
    var neuralEngineOn: Bool { CoreMLEncoder.isInstalled(forModel: whisperModelPath) }

    /// Remembered so switching models keeps it on.
    private var neuralEngineWanted: Bool {
        get { UserDefaults.standard.bool(forKey: "neuralEngine") }
        set { UserDefaults.standard.set(newValue, forKey: "neuralEngine") }
    }

    func setNeuralEngine(_ on: Bool) {
        neuralEngineWanted = on
        let model = whisperModelPath
        if !on {
            coreML.cancel()
            do {
                try CoreMLInstaller.remove(forModel: model)
            } catch {
                fail("Could not remove the Core ML encoder: \(error)")
            }
            restartSpeechModel()
            flash("Neural Engine off: speech runs on the GPU")
            return
        }
        guard let option = currentWhisperModel else { return }
        coreML.install(option, forModel: model) { [weak self] ok in
            guard let self else { return }
            if ok {
                self.restartSpeechModel()
                self.flash("Neural Engine on. The first load takes a minute or two.")
            } else if case let .failed(message) = self.coreML.state {
                self.fail(message)
            }
            self.onChange?()
        }
        onChange?()
    }

    /// whisper-server only looks for the encoder when it loads the model.
    private func restartSpeechModel() {
        WhisperServer.stopShared()
        reloadConfig()
    }
}
#endif
