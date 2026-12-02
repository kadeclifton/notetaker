import Foundation

/// A saved meeting's notes, for the Library.
public struct MeetingFile: Identifiable, Equatable, Sendable {
    public var url: URL
    public var date: Date
    public var title: String
    /// The Summary section, or empty while the meeting is still going.
    public var summary: String
    /// The whole file.
    public var markdown: String

    public var id: URL { url }

    /// Reads a meeting file written by `MeetingNotes.markdown`. Nil for anything else.
    public static func parse(_ text: String, url: URL, fallbackDate: Date) -> MeetingFile? {
        guard text.hasPrefix("# "), text.contains("## Transcript") else { return nil }
        let title = String(text.dropFirst(2).prefix { !$0.isNewline }).trimmingCharacters(in: .whitespaces)
        var summary = ""
        if let start = text.range(of: "## Summary\n") {
            let rest = text[start.upperBound...]
            let end = rest.range(of: "\n## ")?.lowerBound ?? rest.endIndex
            summary = rest[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            if summary == MeetingNotes.summaryPlaceholder { summary = "" }
        }
        return MeetingFile(url: url, date: date(fromFileName: url.lastPathComponent) ?? fallbackDate,
                           title: title.isEmpty ? "Meeting" : title, summary: summary, markdown: text)
    }

    /// "2026-09-23 1530 Meeting.md" (or "… Meeting 2.md") → that time, in the local time zone.
    static func date(fromFileName name: String, timeZone: TimeZone = .current) -> Date? {
        let stamp = String(name.prefix(15))
        guard stamp.count == 15 else { return nil }
        return MeetingNotes.fileNameDateFormatter(timeZone: timeZone).date(from: stamp)
    }

    /// The title and summary as plain text to paste into a message or an email ("### Decisions"
    /// becomes "Decisions:"). Nil while there is no summary, or when it only says why there is none.
    public var shareableSummary: String? {
        guard !summary.isEmpty, !MeetingNotes.isNote(summary) else { return nil }
        let body = summary.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let text = String(line)
            guard text.hasPrefix("#") else { return text }
            let heading = text.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
            return heading.isEmpty ? "" : heading + ":"
        }
        return title + "\n\n" + body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    /// Words of the whole file, for search.
    public func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || markdown.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}

/// The meeting notes folder, read-only.
public struct MeetingStore: Sendable {
    public var folder: URL

    public init(folder: URL) { self.folder = folder }

    public init(config: MeetingConfig) {
        self.init(folder: URL(fileURLWithPath: AppPaths.expandTilde(config.folder), isDirectory: true))
    }

    /// The newest meeting, reading only as many files as it takes: names start with the date and
    /// time, so they sort newest first without opening each one.
    public func latest() -> MeetingFile? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let newestFirst = files.filter { $0.pathExtension == "md" }
            .map { (url: $0, date: MeetingFile.date(fromFileName: $0.lastPathComponent)) }
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        for file in newestFirst {
            // A file without a date in its name is not one Murmur wrote; list() reads those.
            guard let date = file.date else { break }
            if let text = try? String(contentsOf: file.url, encoding: .utf8),
               let meeting = MeetingFile.parse(text, url: file.url, fallbackDate: date) {
                return meeting
            }
        }
        return nil
    }

    /// Every meeting, newest first.
    public func list() -> [MeetingFile] {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension == "md" }
            .compactMap { url in
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                return MeetingFile.parse(text, url: url, fallbackDate: modified ?? Date(timeIntervalSince1970: 0))
            }
            .sorted { $0.date > $1.date }
    }
}
