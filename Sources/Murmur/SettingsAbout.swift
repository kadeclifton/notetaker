#if os(macOS)
import AppKit
import SwiftUI
import MurmurCore
import MurmurWidgetViews

// Settings → About: the version and updates, help and diagnostics, the settings file, and
// removing Murmur.

struct AboutTab: View {
    @ObservedObject var model: SettingsModel
    @State private var confirmRemove = false
    private var controller: DictationController { model.controller }

    var body: some View {
        Form {
            Section { PageHeader(tab: .about) }
            Section {
                LabeledContent("Version", value: controller.updater.currentVersion)
                Picker("Updates", selection: model.fileSetting("updates", "betaUpdates", \.updates.betaUpdates)) {
                    Text("Release").tag(false)
                    Text("Beta").tag(true)
                }
                .pickerStyle(.segmented)
                Text(controller.config.updates.betaUpdates
                     ? "Beta: new versions arrive first, before everyone else. They may have rough edges."
                     : "Release: tested versions only. Switch to Beta to try new ones early.")
                    .captionStyle()
                HStack {
                    Button("Check for Updates") { Task { await controller.updater.check(userInitiated: true); model.refresh() } }
                        .disabled(controller.updater.state == .checking)
                    if controller.updater.state == .checking {
                        ProgressView().controlSize(.small)
                        Text("Checking…").captionStyle()
                    }
                    if let release = controller.updater.available {
                        Button(controller.updater.isReady ? "Restart to Update (\(release.tag))" : "Update to \(release.tag)") { controller.updater.install(release) }
                            .buttonStyle(.borderedProminent)
                    }
                }
                if case .upToDate = controller.updater.state { InlineMessage(kind: .success, text: "You have the latest version.") }
                if case let .failed(message) = controller.updater.state { InlineMessage(kind: .error, text: message) }
                if let release = controller.updater.available, !release.highlights.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        Text("What's new in \(release.tag)").themeFont(.captionStrong)
                        ForEach(release.highlights, id: \.self) { Text("• " + $0).themeFont(.caption) }
                        Button("Full Release Notes…") { controller.updater.openReleasePage() }
                            .buttonStyle(.link).themeFont(.caption).tint(Theme.accentText)
                    }
                }
            }
            Section {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Button("Copy Diagnostics") { controller.copyDiagnostics() }
                    Text("Settings and status for a bug report. Nothing you dictated, no API keys.").captionStyle()
                }
                HStack {
                    Button("How to Use Murmur…") { controller.showHowTo() }
                    Button("Setup…") { controller.showSetup() }
                }
                HStack {
                    Button("Open Settings File") {
                        _ = try? Config.loadOrCreate(at: AppPaths.configFile)
                        NSWorkspace.shared.open(AppPaths.configFile)
                    }
                    Button("Open API Keys") { controller.openAPIKeys() }
                    Button("Reload Settings") { controller.reloadConfig() }
                }
                ForEach(controller.problems, id: \.self) { problem in
                    InlineMessage(kind: .warning, text: problem)
                }
                if let failure = controller.lastFailure {
                    Text("Last issue: " + failure).captionStyle().textSelection(.enabled)
                }
                // Links into the repository this copy was built from; none for a build without one.
                if let privacy = AppIdentity.page("blob/main/PRIVACY.md"), let issues = AppIdentity.page("issues/new/choose") {
                    HStack(spacing: Theme.Space.l) {
                        Link("Privacy", destination: privacy)
                        Link("Report a Problem", destination: issues)
                    }
                    .themeFont(.callout)
                    .tint(Theme.accentText)
                }
            }
            Section {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    // Filled red, like the system's own buttons that delete something for good.
                    Button("Remove Murmur…", role: .destructive) { confirmRemove = true }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.destructive)
                    Text("Deletes Murmur, its settings, API keys, speech models and permissions.").captionStyle()
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Remove Murmur from this Mac?", isPresented: $confirmRemove) {
            Button("Remove Murmur", role: .destructive) { controller.removeMurmur() }
        } message: {
            Text("Murmur moves to the Trash with its settings, API keys, speech models and permissions. Your Library and meeting notes in Documents stay.")
        }
    }
}
#endif
