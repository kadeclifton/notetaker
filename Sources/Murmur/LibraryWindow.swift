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

    /// The smallest the window can be made, for the window and its content alike.
    static let minSize = CGSize(width: 720, height: 440)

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
            window.contentMinSize = Self.minSize
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("MurmurLibrary")
            if window.frame.origin == .zero { window.center() }
            self.window = window
        }
        NSApp.bringToFront()
        window?.makeKeyAndOrderFront(nil)
        // The search field would otherwise take focus by itself and look active.
        window?.makeFirstResponder(nil)
    }

    /// Picks up a piece Compose just saved, if the window is open (or minimized, so it is current
    /// when it comes back).
    func refresh() {
        guard let window, window.isVisible || window.isMiniaturized else { return }
        model.reload()
    }
}

/// The Library's two lists: what Compose wrote ("Writing", as in Settings → Writing) and the
/// meeting notes.
enum LibrarySection: CaseIterable {
    case writing
    case meetings

    var title: String {
        switch self {
        case .writing: return "Writing"
        case .meetings: return "Meetings"
        }
    }
}

@MainActor
final class LibraryModel: ObservableObject {
    @Published private(set) var entries: [LibraryEntry] = []
    @Published var entrySelection: UUID?
    @Published var query = ""
    @Published var section: LibrarySection = .writing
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

    var filteredEntries: [LibraryEntry] {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return entries }
        return entries.filter { entry in
            let haystack = (entry.text + " " + entry.transcript + " " + (entry.app ?? "")).lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    var selectedEntry: LibraryEntry? { entries.first { $0.id == entrySelection } }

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
            if self.selectedEntry == nil { self.entrySelection = loaded.first?.id }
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

    /// Removes the piece's file, then the piece from the list. If the file can't be removed, the
    /// piece stays, so the list never shows less than the folder holds.
    func delete(_ entry: LibraryEntry) {
        do {
            try store?.delete(entry)
        } catch {
            NSLog("Murmur: could not delete %@ from the library: %@", entry.fileURL?.path ?? "a piece", "\(error)")
            NSSound.beep()
            return
        }
        if dirty?.id == entry.id { dirty = nil }
        let index = entries.firstIndex { $0.id == entry.id } ?? 0
        entries.removeAll { $0.id == entry.id }
        entrySelection = entries.isEmpty ? nil : entries[min(index, entries.count - 1)].id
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
        .frame(minWidth: LibraryWindowController.minSize.width, minHeight: LibraryWindowController.minSize.height)
        .tint(Theme.accent)
        .followsTextSize()
    }

    // MARK: Sidebar

    private var sidebar: some View {
        Group {
            if model.section == .writing { writingList } else { meetingList }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: Theme.Space.s) {
                Picker("Show", selection: $model.section) {
                    ForEach(LibrarySection.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                SearchField(text: $model.query, prompt: model.section == .meetings ? "Search meetings" : "Search writing")
            }
            .padding(.horizontal, Theme.Space.sPlus)
            .padding(.top, Theme.Space.s)
            .padding(.bottom, Theme.Space.xsPlus)
        }
    }

    private var writingList: some View {
        List(selection: $model.entrySelection) {
            ForEach(DayGroup.group(model.filteredEntries) { $0.created }) { day in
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
        .onDeleteCommand { if let entry = model.selectedEntry { model.delete(entry) } }
        .overlay {
            if model.isLoading && model.entries.isEmpty {
                LoadingState()
            } else if model.entries.isEmpty {
                Text(Self.noWriting).captionStyle()
            } else if model.filteredEntries.isEmpty, !model.query.isEmpty {
                ContentUnavailableView.search(text: model.query)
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
            } else if model.meetings.isEmpty {
                Text(Self.noMeetings).captionStyle()
            } else if model.filteredMeetings.isEmpty, !model.query.isEmpty {
                ContentUnavailableView.search(text: model.query)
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
                    Label(model.meetings.isEmpty ? Self.noMeetings : "Pick a meeting", systemImage: "person.2.wave.2")
                } description: {
                    Text("Start Meeting Notes from the menu bar or with its shortcut. Each meeting's transcript and summary is kept here.")
                } actions: {
                    Button("Open Meetings Folder") { model.openFolder() }
                }
            }
        } else if let entry = model.selectedEntry {
            LibraryDetail(entry: entry, model: model).id(entry.id)
        } else {
            ContentUnavailableView {
                Label(model.entries.isEmpty ? Self.noWriting : "Pick a piece", systemImage: "sparkles")
            } description: {
                Text("Hold your hotkey with ⌃⌥ and talk it through. Everything Compose writes is kept here.")
            } actions: {
                Button("Open Library Folder") { model.openFolder() }
            }
        }
    }

    /// What an empty list says, in the list and beside it alike.
    private static let noWriting = "No writing yet"
    private static let noMeetings = "No meeting notes yet"

    /// The summary's first line, or that it is still being recorded.
    static func preview(_ meeting: MeetingFile) -> String {
        let line = meeting.summary.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#-*• ")) }
            .first { !$0.isEmpty && $0.lowercased() != "summary" }
        return line.map { String($0).replacingOccurrences(of: "**", with: "") } ?? "No summary"
    }

    /// The title to show: an email's subject when it has one, else the piece's own title.
    static func title(_ entry: LibraryEntry) -> String {
        subject(entry.text) ?? entry.title
    }

    /// "Launch moves to the 14th" from a first line "Subject: Launch moves to the 14th".
    static func subject(_ text: String) -> String? {
        guard let first = text.split(whereSeparator: \.isNewline).first?.trimmingCharacters(in: .whitespaces),
              first.lowercased().hasPrefix("subject:") else { return nil }
        let subject = first.dropFirst("subject:".count).trimmingCharacters(in: .whitespaces)
        return subject.isEmpty ? nil : subject
    }

    /// An email's text split at the end of its "Subject: …" line and the line breaks after it:
    /// the subject shows as the title, so the editor holds only the body. Without a subject line,
    /// the prefix is empty and the body is all of the text.
    static func splitSubject(_ text: String) -> (prefix: String, body: String) {
        guard subject(text) != nil else { return ("", text) }
        var index = text.startIndex
        // Line breaks before the subject line, the subject line, then the line breaks after it.
        while index < text.endIndex, text[index].isNewline { index = text.index(after: index) }
        while index < text.endIndex, !text[index].isNewline { index = text.index(after: index) }
        while index < text.endIndex, text[index].isNewline { index = text.index(after: index) }
        return (String(text[..<index]), String(text[index...]))
    }

    /// "Nov 30, 10:47 PM", with the year only when it isn't this year.
    static func metaDate(_ date: Date) -> String {
        Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
            ? date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
            : date.formatted(date: .abbreviated, time: .shortened)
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
                Text(LibraryView.title(entry)).fontWeight(.semibold).lineLimit(preview.isEmpty ? 2 : 1)
                Spacer(minLength: Theme.Space.xs)
                Text(LibraryView.shortDate(entry.created)).captionStyle()
            }
            if !preview.isEmpty {
                Text(preview).themeFont(.callout).foregroundStyle(Theme.secondaryText).lineLimit(2)
            }
            HStack(spacing: Theme.Space.xsPlus) {
                StyleChip(style: entry.style)
                if let app = entry.app { Text(app).themeFont(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1) }
            }
        }
        .padding(.vertical, Theme.Space.xs)
    }

    /// The rest of the writing (or what was said) after the title, as one plain line without
    /// Markdown marks: list items joined with " · ", other lines with a space. Empty when the
    /// title already says it all.
    static func preview(_ entry: LibraryEntry) -> String {
        let source = entry.text.isEmpty ? entry.transcript : entry.text
        var lines = source.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let isList = lines.contains { $0.hasPrefix("- ") || $0.hasPrefix("* ") || $0.hasPrefix("• ") }
        if LibraryView.subject(entry.text) != nil {
            lines.removeFirst()
        } else if !lines.isEmpty, !entry.title.hasSuffix("…") {
            // The title is all of the first line; don't say it twice.
            lines.removeFirst()
        }
        return lines
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#-*>• ")).replacingOccurrences(of: "**", with: "") }
            .filter { !$0.isEmpty }
            .joined(separator: isList ? " · " : " ")
    }
}

private struct MeetingRow: View {
    let meeting: MeetingFile

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(meeting.title).fontWeight(.semibold).lineLimit(1)
                Spacer(minLength: Theme.Space.xs)
                Text(LibraryView.shortDate(meeting.date)).captionStyle()
            }
            Text(LibraryView.preview(meeting)).themeFont(.callout).foregroundStyle(Theme.secondaryText).lineLimit(2)
        }
        .padding(.vertical, Theme.Space.xs)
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
            .foregroundStyle(Theme.secondaryText)
            .help(title)
            .accessibilityLabel(title)
    }
}

private struct LibraryDetail: View {
    let entry: LibraryEntry
    @ObservedObject var model: LibraryModel
    /// An email's "Subject: …" line and the line breaks after it. The subject is the page's title,
    /// so the editor leaves it out; every edit writes it back in front of the body.
    @State private var subjectPrefix: String
    /// The body, as edited.
    @State private var draft: String
    @State private var showTranscript = false
    @State private var confirmDelete = false

    init(entry: LibraryEntry, model: LibraryModel) {
        self.entry = entry
        self.model = model
        let parts = LibraryView.splitSubject(entry.text)
        _subjectPrefix = State(initialValue: parts.prefix)
        _draft = State(initialValue: parts.body)
    }

    /// What Copy and Share hand on: the whole piece as it now stands, subject included, or what
    /// was said if nothing was written.
    private var shareableText: String {
        let text = subjectPrefix + draft
        return text.isEmpty ? entry.transcript : text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if entry.text.isEmpty && draft.isEmpty {
                Text("This one was never written (no model, or the panel was closed first). What you said is below; type here to keep your own version.")
                    .themeFont(.callout).foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, Theme.Space.xxl).padding(.bottom, Theme.Space.s)
            }
            TextEditor(text: $draft)
                .themeFont(.reading)
                .lineSpacing(3)
                .scrollContentBackground(.hidden)
                // The text view adds 5 points of its own, so the text lines up with the title.
                .padding(.horizontal, Theme.Space.xxl - 5)
                .onChange(of: draft) { _, text in model.edit(entry.id, text: subjectPrefix + text) }
            Divider()
            DisclosureGroup("What I said", isExpanded: $showTranscript) {
                ScrollView {
                    Text(entry.transcript).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 160)
            }
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, Theme.Space.xxl)
            .padding(.vertical, Theme.Space.sPlus)
        }
        .confirmationDialog("Delete this piece?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { model.delete(entry) }
        } message: {
            Text("Its file is removed from the library folder.")
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: Theme.Space.xsPlus) {
                Text(LibraryView.title(entry)).themeFont(.title).lineLimit(2)
                HStack(spacing: Theme.Space.sPlus) {
                    StyleChip(style: entry.style)
                    if let app = entry.app { Label(app, systemImage: "macwindow").lineLimit(1).fixedSize() }
                    Label(LibraryView.metaDate(entry.created), systemImage: "calendar").lineLimit(1).fixedSize()
                    if let name = entry.model { Label(name, systemImage: "cpu").lineLimit(1).truncationMode(.middle) }
                }
                .themeFont(.caption)
                .foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: Theme.Space.s)
            HStack(spacing: 14) {
                CopyButton(title: "Copy", text: shareableText, iconOnly: true)
                ShareLink(item: shareableText) { Image(systemName: "square.and.arrow.up") }
                    .buttonStyle(.borderless).help("Share").foregroundStyle(Theme.secondaryText)
                    .accessibilityLabel("Share")
                ActionButton(title: "Show in Finder", systemImage: "folder") { model.reveal(entry) }
                ActionButton(title: "Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
            }
            .padding(.top, Theme.Space.xs)
        }
        .padding(.horizontal, Theme.Space.xxl)
        .padding(.top, Theme.Space.xl)
        .padding(.bottom, Theme.Space.m)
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
                        VStack(alignment: .leading, spacing: Theme.Space.m) {
                            Text("Transcript").themeFont(.section)
                            MarkdownView(blocks: section.blocks)
                        }
                    } else {
                        Card {
                            VStack(alignment: .leading, spacing: Theme.Space.s) {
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

    /// The title with the actions beside it, then the details across the whole width.
    private func header(details: String?) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xsPlus) {
            HStack(alignment: .top, spacing: Theme.Space.m) {
                Text(meeting.title).themeFont(.pageTitle).lineLimit(2)
                Spacer(minLength: Theme.Space.s)
                actions.padding(.top, Theme.Space.xsPlus)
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
                .accessibilityLabel("Share")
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
            button.buttonStyle(.borderless).foregroundStyle(Theme.secondaryText)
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
