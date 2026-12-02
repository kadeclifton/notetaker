#if os(macOS)
import AppKit
import SwiftUI
import MurmurCore
import MurmurWidgetViews

// Settings → Snippets: phrases you say and the text Murmur types instead, edited as a table and
// saved together.

struct SnippetsTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section { PageHeader(tab: .snippets) }
            Section {
                Text("Say the phrase on its own, and the text is inserted instead. Say \u{201C}scratch that\u{201D} on its own to undo the last dictation.")
                    .captionStyle()
                if model.snippets.isEmpty {
                    InlineEmptyState(symbol: "text.badge.plus",
                                     text: "No snippets yet. Try \u{201C}my email\u{201D} → your address, or \u{201C}sign off\u{201D} → your signature.")
                } else {
                    HStack(spacing: Theme.Space.m) {
                        Text("When you say").frame(width: 150, alignment: .leading)
                        Text("Murmur types")
                        Spacer()
                    }
                    .themeFont(.captionStrong)
                    .foregroundStyle(Theme.secondaryText)
                    .accessibilityHidden(true)
                }
                ForEach($model.snippets) { $draft in
                    // The phrase and the text side by side, drawn alike: neither control draws a
                    // background of its own, and both sit on the same field background.
                    HStack(alignment: .center, spacing: Theme.Space.m) {
                        TextField("my email", text: $draft.say)
                            .textFieldStyle(.plain)
                            .themeFont(.body)
                            .labelsHidden()
                            .padding(.horizontal, Theme.Space.xsPlus)
                            .padding(.top, Theme.Space.xsPlus)
                            .frame(width: 150, height: 48, alignment: .topLeading)
                            .fieldBackground()
                            .accessibilityLabel("Phrase to say")
                        TextEditor(text: $draft.insert)
                            .themeFont(.body)
                            .scrollContentBackground(.hidden)
                            .scrollIndicators(.never)
                            .padding(.horizontal, Theme.Space.xs)
                            .padding(.vertical, Theme.Space.xxs)
                            .frame(height: 48)
                            .fieldBackground()
                            .accessibilityLabel("Text to insert")
                        Button { model.removeSnippet(draft.id) } label: {
                            Image(systemName: "minus.circle.fill").imageScale(.large)
                                .foregroundStyle(Theme.secondaryText)
                        }
                        .buttonStyle(.borderless)
                        .help("Remove this snippet")
                        .accessibilityLabel(draft.say.isEmpty ? "Remove snippet" : "Remove snippet \(draft.say)")
                    }
                }
                Button { model.snippets.append(SnippetDraft(Snippet(say: "", insert: ""))) } label: {
                    Label("Add Snippet", systemImage: "plus")
                }
            }
            Section {
                HStack {
                    if let problem = model.snippetProblem {
                        InlineMessage(kind: .error, text: problem)
                    } else if model.snippetsChanged {
                        Text("Not saved yet").captionStyle()
                    } else {
                        Text("Saved").captionStyle()
                    }
                    Spacer()
                    Button("Save") { model.saveSnippets() }
                        .keyboardShortcut("s")
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.snippetsChanged || model.snippetProblem != nil)
                }
            }
        }
        .formStyle(.grouped)
    }
}
#endif
