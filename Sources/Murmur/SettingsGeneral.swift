#if os(macOS)
import AppKit
import SwiftUI
import MurmurCore
import MurmurWidgetViews

// Settings → General: the hotkey, the paste-last shortcut, your dictation stats, the text size,
// and how Murmur starts and shows itself.

struct GeneralTab: View {
    @ObservedObject var model: SettingsModel
    @AppStorage(TextSize.defaultsKey) private var textSize = TextSize.standard.rawValue
    private var controller: DictationController { model.controller }

    var body: some View {
        Form {
            Section { PageHeader(tab: .general) }
            Section {
                LabeledContent("Hotkey") {
                    HStack {
                        KeyCap(model.listeningForHotkey ? "Press a key…" : controller.hotkeyDescription,
                               size: .large, highlighted: model.listeningForHotkey)
                        if model.listeningForHotkey {
                            Button { model.cancelShortcutCapture() } label: { Text("Cancel").themeFont(.body) }
                        } else {
                            Button { model.startShortcutCapture(.hotkey) } label: { Text("Change…").themeFont(.body) }
                            if controller.hotkeySetting != "fn" {
                                Button { controller.setHotkey("fn") } label: { Text("Use fn").themeFont(.body) }
                            }
                        }
                    }
                }
                if let message = model.hotkeyMessage {
                    Text(message).captionStyle()
                } else {
                    Text(controller.hasModes
                         ? "Hold to talk, double-tap for hands-free. Add ⌃ to clean up, ⌃⌥ to compose."
                         : "A shortcut hotkey dictates only; pick a single modifier like fn or right ⌥ to get clean-up and compose too.")
                        .captionStyle()
                }
                if controller.hasModes { PlainCleanupToggle(controller: controller) }
            }
            Section {
                ShortcutField(title: "Paste last again", name: controller.pasteLastShortcutName, target: .pasteLast, model: model,
                              note: "Types your last dictation again, wherever you are.")
            }
            StatsSection(controller: controller)
            Section {
                Picker("Text size", selection: $textSize) {
                    ForEach(TextSize.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                Text("Makes the text larger everywhere in Murmur: its windows, the menu bar panel, the pill and the call banner. Changes at once.")
                    .captionStyle()
            }
            Section {
                Toggle("Dictation on", isOn: Binding(get: { controller.enabled }, set: { controller.enabled = $0 }))
                // macOS may answer "needs approval" rather than turn it on: redraw so the switch and
                // the note below show what it really did.
                Toggle("Launch at login", isOn: Binding(get: { model.launchAtLogin }, set: { on in
                    _ = try? LoginItem.set(on)
                    model.refresh()
                }))
                if model.loginNeedsApproval {
                    InlineMessage(kind: .warning, text: "Approve Murmur in System Settings → General → Login Items.")
                }
                Toggle("Sounds", isOn: model.fileSetting("feedback", "sounds", \.feedback.sounds))
                Toggle("Show the pill while recording", isOn: model.fileSetting("feedback", "pill", \.feedback.pill))
                Picker("Pill position", selection: Binding(get: { controller.pillPosition }, set: { controller.pillPosition = $0 })) {
                    ForEach(PillPosition.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .disabled(!controller.config.feedback.pill)
            }
        }
        .formStyle(.grouped)
    }
}

/// Words dictated and typing time saved, counted on this Mac only.
private struct StatsSection: View {
    let controller: DictationController
    @State private var confirmReset = false
    /// The person's own typing speed, which time saved is measured against.
    @AppStorage(TypingSpeed.defaultsKey) private var typingSpeed = TypingSpeed.standard

    /// The typing speed, kept within a sensible range whatever is typed into the field.
    private var speed: Binding<Int> {
        Binding(get: { TypingSpeed.clamped(typingSpeed) }, set: { typingSpeed = TypingSpeed.clamped($0) })
    }

    var body: some View {
        let today = controller.stats.summary(lastDays: 1)
        let week = controller.stats.summary(lastDays: 7)
        let quarter = controller.stats.summary(lastDays: UsageStats.keepDays)
        let days = controller.stats.wordsPerDay(last: 7)
        Section("Your dictation") {
            // Wide: the three numbers and the week; narrower: the numbers; narrowest: one under another.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: Theme.Space.m) {
                    tiles(today: today, week: week, quarter: quarter)
                    Spacer(minLength: Theme.Space.xs)
                    if days.contains(where: { $0 > 0 }) { WeekBars(week: days, height: 40) }
                }
                HStack(alignment: .bottom, spacing: Theme.Space.m) {
                    tiles(today: today, week: week, quarter: quarter)
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    tiles(today: today, week: week, quarter: quarter)
                }
            }
            .padding(.vertical, Theme.Space.xs)
            LabeledContent("Your typing speed") {
                HStack(spacing: Theme.Space.xs) {
                    TextField("Typing speed", value: speed, format: .number)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(width: 52)
                        .accessibilityLabel("Typing speed, in words a minute")
                    Stepper("Typing speed", value: speed, in: TypingSpeed.range, step: 5)
                        .labelsHidden()
                        .accessibilityLabel("Typing speed")
                    Text("words a minute").foregroundStyle(Theme.secondaryText)
                }
            }
            HStack {
                Text("Time saved compares your words with typing at this speed, on this Mac only. Most people type about \(TypingSpeed.standard) words a minute; an online typing test tells you yours.")
                    .captionStyle()
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Reset Stats") { confirmReset = true }.controlSize(.small).fixedSize()
            }
        }
        .onChange(of: typingSpeed) { controller.typingSpeedChanged() }
        .confirmationDialog("Reset your dictation stats?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { controller.resetStats() }
        } message: {
            Text("Your typing speed stays as it is.")
        }
    }

    @ViewBuilder
    private func tiles(today: UsageStats.Summary, week: UsageStats.Summary, quarter: UsageStats.Summary) -> some View {
        StatTile(value: today.words.formatted(), label: "words today")
        StatTile(value: week.words.formatted(), label: "this week")
        StatTile(value: Self.saved(quarter.minutesSaved(typingAt: speed.wrappedValue)), label: "saved in 90 days")
    }

    /// "45 min", "3 h 20 min".
    static func saved(_ minutes: Double) -> String {
        let total = Int(minutes.rounded())
        return total >= 60 ? "\(total / 60) h \(total % 60) min" : "\(total) min"
    }
}

private struct StatTile: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .themeFont(.display)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label).captionStyle()
        }
        .frame(minWidth: 84, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
#endif
