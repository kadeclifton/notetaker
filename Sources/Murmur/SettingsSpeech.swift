#if os(macOS)
import AppKit
import SwiftUI
import MurmurCore
import MurmurWidgetViews

// Settings → Speech: the microphone, the speech engine and language, the speech model and its
// memory, and the words Murmur should know (vocabulary and corrections).

struct SpeechTab: View {
    @ObservedObject var model: SettingsModel
    @State private var newWord = ""
    @State private var newHeard = ""
    @State private var newWrite = ""
    private var controller: DictationController { model.controller }

    var body: some View {
        Form {
            Section { PageHeader(tab: .speech) }
            Section {
                Picker("Microphone", selection: Binding(get: { controller.microphoneUID ?? "" }, set: { controller.setMicrophone($0.isEmpty ? nil : $0) })) {
                    Text("System Default" + (controller.defaultMicrophoneName.map { " (\($0))" } ?? "")).tag("")
                    ForEach(controller.microphones, id: \.uid) { Text($0.name).tag($0.uid) }
                }
                Picker("Speech recognition", selection: Binding(get: { controller.speechEngine }, set: { controller.setSpeechEngine($0) })) {
                    Text("Automatic").tag(TranscriptionEngine.auto)
                    Text("Whisper on this Mac").tag(TranscriptionEngine.local)
                    if SystemSpeech.isAvailable || controller.speechEngine == .apple {
                        Text("Apple, built into macOS").tag(TranscriptionEngine.apple)
                    }
                    if controller.speechEngine == .groq { Text("Groq").tag(TranscriptionEngine.groq) }
                    if controller.speechEngine == .openai { Text("OpenAI").tag(TranscriptionEngine.openai) }
                }
                Text(Self.engineNote(controller.speechEngine, appleAvailable: SystemSpeech.isAvailable))
                    .captionStyle()
                Picker("Language", selection: Binding(get: { controller.speechLanguage }, set: { controller.setSpeechLanguage($0) })) {
                    if !SpeechLanguage.choices.contains(where: { $0.code == controller.speechLanguage }) {
                        Text(controller.speechLanguage).tag(controller.speechLanguage)
                    }
                    ForEach(SpeechLanguage.choices) { Text($0.name).tag($0.code) }
                }
                if SpeechLanguage.needsMultilingualModel(controller.speechLanguage), controller.usesLocalWhisper {
                    Text("Fastest and Balanced understand English only, so other languages use Most accurate.")
                        .captionStyle()
                }
                if controller.usesLocalWhisper {
                    SpeechModelPicker(controller: controller, downloader: controller.downloader)
                    NeuralEngineRow(controller: controller, installer: controller.coreML)
                    if controller.keepsSpeechModelLoaded {
                        Picker("Free memory when idle", selection: Binding(get: { controller.unloadAfterMinutes },
                                                                            set: { controller.setUnloadAfterMinutes($0) })) {
                            if !Self.unloadChoices.contains(controller.unloadAfterMinutes) {
                                Text("After \(Self.minutes(controller.unloadAfterMinutes)) minutes").tag(controller.unloadAfterMinutes)
                            }
                            Text("After 5 minutes").tag(5.0)
                            Text("After 15 minutes").tag(15.0)
                            Text("After 30 minutes").tag(30.0)
                            Text("Never").tag(0.0)
                        }
                        Text(controller.unloadAfterMinutes > 0
                             ? "The speech model uses memory while loaded. It loads again when you press \(controller.hotkeyDescription), so the first dictation after a break is about a second slower."
                             : "The speech model stays loaded while Murmur runs: every dictation starts instantly, and it keeps using memory.")
                            .captionStyle()
                    }
                }
                LabeledContent("Transcription", value: controller.transcriberName)
                if let timing = controller.lastTiming { LabeledContent("Last dictation", value: timing) }
            }
            Section("Vocabulary") {
                Text("Names and jargon Whisper keeps getting wrong, spelled the way they should appear.")
                    .captionStyle()
                HStack {
                    TextField("Add a word", text: $newWord).onSubmit(add)
                    Button("Add", action: add).disabled(newWord.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if controller.vocabulary.isEmpty {
                    InlineEmptyState(symbol: "character.book.closed", text: "No words yet. Add a name or term above, spelled the way it should appear.")
                }
                ForEach(controller.vocabulary, id: \.self) { word in
                    HStack {
                        Text(word)
                        Spacer()
                        Button { controller.removeVocabulary(word) } label: { Image(systemName: "minus.circle") }
                            .accessibilityLabel("Remove \(word)")
                            .buttonStyle(.borderless)
                    }
                }
            }
            Section("Corrections") {
                Text("Words it keeps getting wrong, fixed in every dictation and meeting: \u{201C}cloud code\u{201D} → \u{201C}Claude Code\u{201D}.")
                    .captionStyle()
                HStack {
                    TextField("It writes", text: $newHeard).accessibilityLabel("What it writes")
                    Image(systemName: "arrow.right").foregroundStyle(Theme.secondaryText).accessibilityHidden(true)
                    TextField("Should be", text: $newWrite).accessibilityLabel("What it should be").onSubmit(addCorrection)
                    Button("Add", action: addCorrection)
                        .disabled(newHeard.trimmingCharacters(in: .whitespaces).isEmpty || newWrite.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if controller.corrections.isEmpty {
                    InlineEmptyState(symbol: "character.cursor.ibeam", text: "No corrections yet. Add what it writes and what it should be.")
                }
                ForEach(controller.corrections, id: \.self) { correction in
                    HStack {
                        Text(correction.heard).foregroundStyle(Theme.secondaryText)
                        Image(systemName: "arrow.right").foregroundStyle(Theme.secondaryText).accessibilityHidden(true)
                        Text(correction.write)
                        Spacer()
                        Button { controller.removeCorrection(correction) } label: { Image(systemName: "minus.circle") }
                            .accessibilityLabel("Remove correction \(correction.heard)")
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private static let unloadChoices: [Double] = [5, 15, 30, 0]

    private static func minutes(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    private func add() {
        controller.addVocabulary(newWord)
        newWord = ""
    }

    private func addCorrection() {
        controller.addCorrection(heard: newHeard, write: newWrite)
        newHeard = ""
        newWrite = ""
    }

    static func engineNote(_ engine: TranscriptionEngine, appleAvailable: Bool) -> String {
        switch engine {
        case .auto: return "Groq or OpenAI if you added an API key, otherwise Whisper on this Mac."
        case .local: return "Whisper runs on this Mac with the speech model below. Best with names and vocabulary."
        case .apple:
            return appleAvailable
                ? "Built into macOS: no model to download, light on battery, no memory used while idle, and your words show as you talk. Vocabulary is Whisper's; corrections work with both."
                : "Needs macOS 26 or later. Pick Whisper on this Mac."
        case .groq, .openai: return "Sent to \(engine == .groq ? "Groq" : "OpenAI") with your API key."
        }
    }
}

/// The speech model to use, and its download's progress, which redraws as the download moves.
private struct SpeechModelPicker: View {
    let controller: DictationController
    @ObservedObject var downloader: ModelDownloader

    var body: some View {
        Picker("Speech model", selection: Binding(
            get: { controller.currentWhisperModel?.id ?? "" },
            set: { id in if let option = WhisperModelOption.catalog.first(where: { $0.id == id }) { controller.selectWhisperModel(option) } })) {
            if controller.currentWhisperModel == nil { Text("Custom").tag("") }
            ForEach(WhisperModelOption.catalog, id: \.id) { option in
                let installed = FileManager.default.fileExists(atPath: option.localURL().path)
                Text(option.title + (installed ? "" : " · \(option.megabytes) MB download")).tag(option.id)
            }
        }
        .disabled(downloader.isDownloading)
        if case let .downloading(option, progress) = downloader.state {
            ProgressView("Downloading \(option.title)…", value: progress)
        }
    }
}

/// Core ML on or off for the current speech model.
private struct NeuralEngineRow: View {
    let controller: DictationController
    @ObservedObject var installer: CoreMLInstaller

    var body: some View {
        if controller.neuralEngineAvailable, let option = controller.currentWhisperModel {
            Toggle(isOn: Binding(get: { controller.neuralEngineOn || installer.isBusy },
                                 set: { controller.setNeuralEngine($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use the Neural Engine")
                    Text(controller.neuralEngineOn
                         ? "The speech encoder runs on the Neural Engine, leaving the GPU free."
                         : "Runs the speech encoder on Apple's Neural Engine: less GPU and battery. A \(option.coreMLMegabytes) MB download; the first load takes a minute or two.")
                        .captionStyle()
                }
            }
            switch installer.state {
            case let .downloading(progress):
                ProgressView("Downloading the Core ML encoder…", value: progress)
            case .unpacking:
                ProgressView("Unpacking…")
            case let .failed(message):
                InlineMessage(kind: .error, text: message)
            case .idle:
                EmptyView()
            }
        }
    }
}
#endif
