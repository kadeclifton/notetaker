#if os(macOS)
import AppKit
import SwiftUI
import MurmurCore
import MurmurWidgetViews

// Settings → Meetings: offers when a call starts or ends, what is recorded and summarized, and
// the start-or-stop shortcut.

struct MeetingsTab: View {
    @ObservedObject var model: SettingsModel
    private var controller: DictationController { model.controller }

    var body: some View {
        Form {
            Section { PageHeader(tab: .meetings) }
            Section {
                Toggle("Offer to take notes when a call starts",
                       isOn: model.fileSetting("meeting", "offerWhenCallStarts", \.meeting.offerWhenCallStarts))
                Text("When Zoom, Teams, FaceTime, Slack or a browser starts using the microphone, Murmur asks. It never records without you saying yes.")
                    .captionStyle()
                Toggle("Offer to stop when the call ends",
                       isOn: model.fileSetting("meeting", "offerToStopWhenCallEnds", \.meeting.offerToStopWhenCallEnds))
                Toggle("Record the call's audio, not just my mic",
                       isOn: model.fileSetting("meeting", "captureSystemAudio", \.meeting.captureSystemAudio))
                Toggle("Write a summary when it ends", isOn: model.fileSetting("meeting", "summarize", \.meeting.summarize))
                LabeledContent("Summaries by", value: controller.summaryName)
            }
            Section {
                ShortcutField(title: "Start or stop", name: controller.meetingShortcutName, target: .meeting, model: model,
                              note: "Starts Meeting Notes from anywhere, and stops and summarizes them.")
            }
            Section {
                HStack {
                    Button("Meetings in Library…") { controller.showLibrary(section: .meetings) }
                    Button("Open Folder") { controller.openMeetingsFolder() }
                    if controller.meeting != nil { Button("Live Transcript…") { controller.showLiveMeeting() } }
                }
            }
        }
        .formStyle(.grouped)
    }
}
#endif
