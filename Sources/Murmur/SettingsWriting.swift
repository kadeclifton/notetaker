#if os(macOS)
import AppKit
import SwiftUI
import MurmurCore
import MurmurWidgetViews

// Settings → Writing: the models for Clean Up (hotkey + ⌃) and Compose (hotkey + ⌃⌥), and
// where meeting summaries come from.

/// Cleanup (hotkey + ⌃) and Compose (hotkey + ⌃⌥): which models, and how long they stay loaded.
struct WritingTab: View {
    @ObservedObject var model: SettingsModel
    private var controller: DictationController { model.controller }

    var body: some View {
        Form {
            Section { PageHeader(tab: .writing) }
            Section("Clean up") {
                LabeledContent("Model", value: controller.cleanerName)
                if controller.hasModes { PlainCleanupToggle(controller: controller) }
                if let ollama = controller.cleanupOllamaModel {
                    Picker("Keep \(ollama) loaded", selection: Binding(get: { controller.keepAlive }, set: { controller.keepAlive = $0 })) {
                        ForEach(KeepAlive.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
            }
            Section("Compose") {
                LabeledContent("Model", value: controller.composerName)
                let choices = controller.composeModelChoices
                if !choices.isEmpty {
                    Picker("Compose model", selection: Binding(get: { controller.composeModelSetting }, set: { controller.setComposeModel($0) })) {
                        Text("Automatic" + (controller.automaticComposeModel.map { " (\($0))" } ?? "")).tag("")
                        ForEach(choices, id: \.self) { name in
                            Text(name + (controller.composeModelSize(name).map { " · \($0)" } ?? "")).tag(name)
                        }
                    }
                    Text("Automatic picks the best one that fits this Mac. Pick a smaller one if writing feels slow.")
                        .captionStyle()
                }
                if let suggestion = controller.composeSuggestion {
                    HStack {
                        Text("Better for this Mac: \(suggestion)").themeFont(.callout)
                        Spacer()
                        Button("Copy \"ollama pull\"") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("ollama pull \(suggestion)", forType: .string)
                        }
                    }
                }
                HStack {
                    Button("Library…") { controller.showLibrary(section: .writing) }
                    Button("Open Library Folder") { controller.openLibraryFolder() }
                }
            }
            Section {
                LabeledContent("Meeting summaries", value: controller.summaryName)
                Button("Look for Ollama or LM Studio Again") { controller.detectLocalLLM() }
            }
        }
        .formStyle(.grouped)
    }
}
#endif
