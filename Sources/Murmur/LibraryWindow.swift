#if os(macOS)
import AppKit
import SwiftUI
import MurmurCore
import MurmurWidgetViews

/// Everything Compose has written, with what was said, searchable and editable; and every
/// meeting's notes, searchable and read-only.
@MainActor
final class LibraryWindowController {
    let model = LibraryModel()
    private var window: NSWindow?

    func show(store: LibraryStore, meetings: MeetingStore, section: LibrarySection? = nil) {
        model.store = store
        model.meetingStore = meetings
        if let section { model.section = section }
        model.reload()
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 560),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "Library"
            window.contentView = NSHostingView(rootView: LibraryView(model: model))
            window.contentMinSize = NSSize(width: 720, height: 440)
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("MurmurLibrary")
            if window.frame.origin == .zero { window.center() }
            self.window = window
        }
        // Murmur has no Dock icon; bring the window forward explicitly.
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.releaseEmptySearchFocus()
    }

    /// Picks up a piece Compose just saved, if the window is open.
    func refresh() {
        guard window?.isVisible == true else { return }
        model.reload()
    }
}

enum LibrarySection: String, CaseIterable {
    case compose = "Compose"
    case meetings = "Meetings"

    /// What the picker says: "Writing", as in Settings and the search field.
    var title: String {
        switch self {
        case .compose: return "Writing"
        case .meetings: return "Meetings"
        }
    }
}

@MainActor
final class LibraryModel: ObservableObject {
    @Published private(set) var entries: [LibraryEntry] = []
    @Published var selection: UUID?
    @Published var query = ""
    @Published var section: LibrarySection = .compose
    @Published private(set) var meetings: [MeetingFile] = []
    @Published var meetingSelection: URL?
    /// Reading the folders; the lists show a spinner rather than "nothing yet" meanwhile.
    @Published private(set) var isLoading = false
    /// Only the latest reload's result is used, if two overlap.
    private var loadGeneration = 0
    var store: LibraryStore?
    var meetingStore: MeetingStore?

    var filteredMeetings: [MeetingFile] {
        let words = query.split(separator: " ").map(String.init)
        return meetings.filter { meeting in words.allSatisfy { meeting.matches($0) } }
    }

    var selectedMeeting: MeetingFile? { meetings.first { $0.url == meetingSelection } }
    /// An edit not yet written to disk.
    private var dirty: LibraryEntry?
    private var pendingSave: Task<Void, Never>?

    var filtered: [LibraryEntry] {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return entries }
        return entries.filter { entry in
            let haystack = (entry.text + " " + entry.transcript + " " + (entry.app ?? "")).lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    var selected: LibraryEntry? { entries.first { $0.id == selection } }

    /// Reads both folders off the main thread, at once, so a big library never holds up the window.
    func reload() {
        flush()
        loadGeneration += 1
        let generation = loadGeneration
        let store = self.store
        let meetingStore = self.meetingStore
        isLoading = true
        Task { [weak self] in
            let pieces = Task.detached(priority: .userInitiated) { store?.list() ?? [] }
            let notes = Task.detached(priority: .userInitiated) { meetingStore?.list() ?? [] }
            var loaded = await pieces.value
            let loadedMeetings = await notes.value
            guard let self, generation == self.loadGeneration else { return }
            // An edit typed while it loaded, not yet written, wins over what was on disk.
            if let dirty = self.dirty, let index = loaded.firstIndex(where: { $0.id == dirty.id }) { loaded[index] = dirty }
            self.entries = loaded
            if self.selected == nil { self.selection = loaded.first?.id }
            self.meetings = loadedMeetings
            if self.selectedMeeting == nil { self.meetingSelection = loadedMeetings.first?.url }
            self.isLoading = false
        }
    }

    /// Edits are saved shortly after typing stops (or at once when another piece is edited).
    func edit(_ id: UUID, text: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }), entries[index].text != text else { return }
        if dirty?.id != id { flush() }
        entries[index].text = text
        dirty = entries[index]
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    func flush() {
        pendingSave?.cancel()
        pendingSave = nil
        guard let entry = dirty else { return }
        dirty = nil
        if let saved = try? store?.save(entry), let i = entries.firstIndex(where: { $0.id == saved.id }) {
            entries[i].fileURL = saved.fileURL
        }
    }

    func delete(_ entry: LibraryEntry) {
        if dirty?.id == entry.id { dirty = nil }
        try? store?.delete(entry)
        let index = entries.firstIndex { $0.id == entry.id } ?? 0
        entries.removeAll { $0.id == entry.id }
        selection = entries.isEmpty ? nil : entries[min(index, entries.count - 1)].id
    }

    func copy(_ entry: LibraryEntry) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.text.isEmpty ? entry.transcript : entry.text, forType: .string)
    }

    func reveal(_ entry: LibraryEntry) {
        if let url = entry.fileURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    func copySummary(_ meeting: MeetingFile) {
        guard let summary = meeting.shareableSummary else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(summary, forType: .string)
    }

    func copy(_ meeting: MeetingFile) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(meeting.markdown, forType: .string)
    }

    func openFolder() {
        guard let folder = section == .meetings ? meetingStore?.folder : store?.folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
}

struct LibraryView: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 250, ideal: 300, max: 420)
        } detail: {
            detail
        }
        .frame(minWidth: 720, minHeight: 440)
        .tint(Theme.accent)
        .followsTextSize()
    }

    // MARK: Sidebar

    private var sidebar: some View {
        Group {
            if model.section == .compose { composeList } else { meetingList }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 8) {
                Picker("Show", selection: $model.section) {
                    ForEach(LibrarySection.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                SearchField(text: $model.query, prompt: model.section == .meetings ? "Search meetings" : "Search writing")
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 6)
        }
    }

    private var composeList: some View {
        List(selection: $model.selection) {
            ForEach(DayGroup.group(model.filtered) { $0.created }) { day in
                Section(day.group.title()) {
                    ForEach(day.items) { entry in
                        ComposeRow(entry: entry)
                            .tag(entry.id)
                            .contextMenu {
                                Button("Copy") { model.copy(entry) }
                                Button("Show in Finder") { model.reveal(entry) }
                                Divider()
                                Button("Delete", role: .destructive) { model.delete(entry) }
                            }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .onDeleteCommand { if let entry = model.selected { model.delete(entry) } }
        .overlay {
            if model.isLoading && model.entries.isEmpty {
                LoadingState()
            } else if model.filtered.isEmpty, !model.query.isEmpty {
                ContentUnavailableView.search(text: model.query)
            } else if model.entries.isEmpty {
                Text("No pieces yet").captionStyle()
            }
        }
    }

    private var meetingList: some View {
        List(selection: $model.meetingSelection) {
            ForEach(DayGroup.group(model.filteredMeetings) { $0.date }) { day in
                Section(day.group.title()) {
                    ForEach(day.items) { meeting in
                        MeetingRow(meeting: meeting)
                            .tag(meeting.url)
                            .contextMenu {
                                Button("Copy Summary") { model.copySummary(meeting) }
                                Button("Copy All") { model.copy(meeting) }
                                Button("Open") { NSWorkspace.shared.open(meeting.url) }
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([meeting.url]) }
                            }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if model.isLoading && model.meetings.isEmpty {
                LoadingState()
            } else if model.filteredMeetings.isEmpty, !model.query.isEmpty {
                ContentUnavailableView.search(text: model.query)
            } else if model.meetings.isEmpty {
                Text("No meetings yet").captionStyle()
            }
        }
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        if model.isLoading && (model.section == .meetings ? model.meetings.isEmpty : model.entries.isEmpty) {
            LoadingState()
        } else if model.section == .meetings {
            if let meeting = model.selectedMeeting {
                MeetingDetail(meeting: meeting, model: model).id(meeting.url)
            } else {
                ContentUnavailableView {
                    Label(model.meetings.isEmpty ? "No meeting notes yet" : "Pick a meeting", systemImage: "person.2.wave.2")
                } description: {
                    Text("Start Meeting Notes from the menu bar or with its shortcut. Each meeting's transcript and summary is kept here.")
                } actions: {
                    Button("Open Meetings Folder") { model.openFolder() }
                }
            }
        } else if let entry = model.selected {
            LibraryDetail(entry: entry, model: model).id(entry.id)
        } else {
            ContentUnavailableView {
                Label(model.entries.isEmpty ? "Nothing composed yet" : "Pick a piece", systemImage: "sparkles")
            } description: {
                Text("Hold \(Text("fn ⌃ ⌥").fontWeight(.semibold)) and talk it through. Everything Compose writes is kept here, with what you said.")
            } actions: {
                Button("Open Library Folder") { model.openFolder() }
            }
        }
    }

    /// The summary's first line, or that it is still being recorded.
    static func preview(_ meeting: MeetingFile) -> String {
        let line = meeting.summary.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#-*• ")) }
            .first { !$0.isEmpty && $0.lowercased() != "summary" }
        return line.map { String($0).replacingOccurrences(of: "**", with: "") } ?? "No summary"
    }

    static func subtitle(_ entry: LibraryEntry) -> String {
        let date = entry.created.formatted(date: .abbreviated, time: .shortened)
        return ([date, entry.style.title] + (entry.app.map { [$0] } ?? [])).joined(separator: " · ")
    }

    /// "Nov 30, 10:47 PM": the year only when it is not this year, so it fits on one line.
    static func longDate(_ date: Date) -> String {
        let sameYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
        let style = Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute()
        return date.formatted(sameYear ? style : style.year())
    }

    /// The time for today's items, the date for older ones.
    static func shortDate(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.month(.abbreviated).day())
    }
}

/// While the folders are read: a spinner and what it is doing, not an empty state that flashes.
private struct LoadingState: View {
    var body: some View {
        VStack(spacing: Theme.Space.s) {
            ProgressView().controlSize(.small)
            Text("Loading…").captionStyle()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Loading the Library")
    }
}

private struct ComposeRow: View {
    let entry: LibraryEntry

    var body: some View {
        let preview = Self.preview(entry)
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                // A one-line piece has no preview: its title may take the second line instead.
                Text(entry.title).fontWeight(.semibold).lineLimit(preview.isEmpty ? 2 : 1)
                Spacer(minLength: 4)
                Text(LibraryView.shortDate(entry.created)).captionStyle()
            }
            if !preview.isEmpty {
                Text(preview).themeFont(.callout).foregroundStyle(Theme.secondaryText).lineLimit(2)
            }
            HStack(spacing: 6) {
                StyleChip(style: entry.style)
                if let app = entry.app { Text(app).themeFont(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1) }
            }
        }
        .padding(.vertical, 4)
    }

    /// The writing (or what was said) after the line the title came from, as one plain line
    /// without Markdown marks; list items are kept apart with " · ".
    static func preview(_ entry: LibraryEntry) -> String {
        let source = entry.text.isEmpty ? entry.transcript : entry.text
        let lines = source.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.dropFirst(entry.text.isEmpty ? 0 : 1)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#-*>• ")) }
            .filter { !$0.isEmpty }
            .joined(separator: entry.style == .bullets ? " · " : " ")
            .replacingOccurrences(of: "**", with: "")
    }
}

private struct MeetingRow: View {
    let meeting: MeetingFile

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(meeting.title).fontWeight(.semibold).lineLimit(1)
                Spacer(minLength: 4)
                Text(LibraryView.shortDate(meeting.date)).captionStyle()
            }
            Text(LibraryView.preview(meeting)).themeFont(.callout).foregroundStyle(Theme.secondaryText).lineLimit(2)
        }
        .padding(.vertical, 4)
    }
}

/// Icon buttons along the top of a detail page; they fit any window width.
private struct ActionButton: View {
    let title: String
    let systemImage: String
    var role: ButtonRole?
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) { Image(systemName: systemImage).frame(width: 18, height: 18) }
            .buttonStyle(.borderless)
            .help(title)
            .accessibilityLabel(title)
    }
}

private struct LibraryDetail: View {
    let entry: LibraryEntry
    @ObservedObject var model: LibraryModel
    @State private var draft: String
    @State private var showTranscript = false
    @State private var confirmDelete = false

    init(entry: LibraryEntry, model: LibraryModel) {
        self.entry = entry
        self.model = model
        _draft = State(initialValue: entry.text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if entry.text.isEmpty && draft.isEmpty {
                Text("This one was never written (no model, or the panel was closed first). What you said is below; type here to keep your own version.")
                    .themeFont(.callout).foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 24).padding(.bottom, 8)
            }
            TextEditor(text: $draft)
                .themeFont(.reading)
                .lineSpacing(3)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 19)
                .onChange(of: draft) { _, text in model.edit(entry.id, text: text) }
            Divider()
            DisclosureGroup("What I said", isExpanded: $showTranscript) {
                ScrollView {
                    Text(entry.transcript).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 160)
            }
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
        }
        .confirmationDialog("Delete this piece?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { model.delete(entry) }
        } message: {
            Text("Its file is removed from the library folder.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(entry.title).themeFont(.title).lineLimit(2)
                Spacer(minLength: 8)
                actions
            }
            // Its own full-width row, each item on one line; only the model name may shorten.
            HStack(spacing: 10) {
                StyleChip(style: entry.style).fixedSize()
                if let app = entry.app { Label(app, systemImage: "macwindow").lineLimit(1).fixedSize() }
                Label(LibraryView.longDate(entry.created), systemImage: "calendar").lineLimit(1).fixedSize()
                if let name = entry.model { Label(name, systemImage: "cpu").lineLimit(1) }
            }
            .themeFont(.caption)
            .foregroundStyle(Theme.secondaryText)
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 12)
    }

    private var actions: some View {
        HStack(spacing: 14) {
            CopyButton(title: "Copy", text: draft.isEmpty ? entry.transcript : draft, iconOnly: true)
            ShareLink(item: draft.isEmpty ? entry.transcript : draft) { Image(systemName: "square.and.arrow.up") }
                .buttonStyle(.borderless).help("Share")
            ActionButton(title: "Show in Finder", systemImage: "folder") { model.reveal(entry) }
            ActionButton(title: "Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
        }
        .foregroundStyle(Theme.secondaryText)
    }
}

private struct MeetingDetail: View {
    let meeting: MeetingFile
    @ObservedObject var model: LibraryModel

    var body: some View {
        let document = MarkdownBlocks.sections(MarkdownBlocks.parse(meeting.markdown))
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(details: Self.details(document.sections.first))
                ForEach(Array(document.preamble.enumerated()), id: \.offset) { _, block in MarkdownView.row(block) }
                ForEach(Array(document.sections.dropFirst().enumerated()), id: \.offset) { _, section in
                    if section.title.lowercased() == "transcript" {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Transcript").themeFont(.section)
                            MarkdownView(blocks: section.blocks)
                        }
                    } else {
                        Card {
                            VStack(alignment: .leading, spacing: 8) {
                                Label(section.title, systemImage: section.title.lowercased() == "summary" ? "text.alignleft" : "doc.text")
                                    .themeFont(.section)
                                MarkdownView(blocks: section.blocks)
                            }
                        }
                    }
                }
            }
            .padding(Theme.Space.xxl)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    /// The first section is the title, with the details line ("Sep 23 · 25 min") under it.
    static func details(_ titleSection: MarkdownSection?) -> String? {
        for case let .paragraph(text) in titleSection?.blocks ?? [] { return text }
        return nil
    }

    /// The title with the actions beside it, then the details line across the full width.
    private func header(details: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(meeting.title).themeFont(.pageTitle).lineLimit(2)
                Spacer(minLength: 8)
                actions
            }
            Text(details.map { MarkdownView.inline($0) } ?? AttributedString(meeting.date.formatted(date: .long, time: .shortened)))
                .themeFont(.callout)
                .foregroundStyle(Theme.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var actions: some View {
        HStack(spacing: 14) {
            CopyButton(title: "Copy Summary", text: meeting.shareableSummary, iconOnly: true, systemImage: "text.badge.checkmark")
            CopyButton(title: "Copy All", text: meeting.markdown, iconOnly: true)
            ShareLink(item: meeting.url) { Image(systemName: "square.and.arrow.up") }
                .buttonStyle(.borderless).help("Share")
            ActionButton(title: "Open in Editor", systemImage: "arrow.up.forward.app") { NSWorkspace.shared.open(meeting.url) }
            ActionButton(title: "Show in Finder", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([meeting.url])
            }
        }
        .foregroundStyle(Theme.secondaryText)
    }
}

/// A button that puts `text` on the clipboard and says "Copied" for a moment. Disabled without text.
/// `iconOnly` draws it as an icon with the title as its tooltip.
struct CopyButton: View {
    let title: String
    let text: String?
    var iconOnly = false
    var systemImage = "doc.on.doc"
    @State private var copied = false

    var body: some View {
        if iconOnly {
            button.buttonStyle(.borderless)
        } else {
            button
        }
    }

    private var button: some View {
        Button {
            guard let text else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                copied = false
            }
        } label: {
            if iconOnly {
                Image(systemName: copied ? "checkmark" : systemImage)
                    .frame(width: 18, height: 18)
                    .contentTransition(.symbolEffect(.replace))
            } else {
                Text(copied ? "Copied" : title)
            }
        }
        .help(copied ? "Copied" : title)
        .accessibilityLabel(copied ? "Copied" : title)
        .disabled(text == nil)
    }
}
#endif
