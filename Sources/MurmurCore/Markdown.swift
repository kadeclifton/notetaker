import Foundation

/// One line-level piece of a Markdown document, for showing meeting notes and Compose writing with
/// real headings, bullets and check boxes. Bold, italics and links inside the text are left as
/// Markdown for the view to render.
public enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    /// `indent` counts nesting levels: two spaces or a tab each.
    case bullet(text: String, indent: Int)
    /// "- [ ] Owner: task"
    case task(text: String, done: Bool, indent: Int)
    /// "1. text"; `marker` is "1." as written.
    case numbered(marker: String, text: String, indent: Int)
    case quote(String)
    case rule
    /// Consecutive lines of plain text, joined by line breaks.
    case paragraph(String)
    /// A meeting transcript line: "**[00:12] Me:** text".
    case turn(time: String, speaker: String, text: String)
}

public enum MarkdownBlocks {
    public static func parse(_ markdown: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var quote: [String] = []

        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: "\n"))) }
            paragraph = []
            quote = []
        }

        // isNewline also splits "\r\n", which Swift counts as one character.
        for rawLine in markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                flush()
                continue
            }
            if let block = heading(trimmed) ?? rule(trimmed) ?? turn(trimmed) ?? listItem(line) {
                flush()
                blocks.append(block)
                continue
            }
            if trimmed.hasPrefix(">") {
                if !paragraph.isEmpty { flush() }
                quote.append(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
                continue
            }
            if !quote.isEmpty { flush() }
            paragraph.append(trimmed)
        }
        flush()
        return blocks
    }

    static func heading(_ line: String) -> MarkdownBlock? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        return .heading(level: hashes, text: rest.trimmingCharacters(in: .whitespaces))
    }

    static func rule(_ line: String) -> MarkdownBlock? {
        let compact = line.filter { $0 != " " }
        guard compact.count >= 3, let first = compact.first, "-*_".contains(first), compact.allSatisfy({ $0 == first }) else {
            return nil
        }
        return .rule
    }

    /// "**[00:12] Me:** text", as `MeetingTranscript.markdown()` writes it.
    static func turn(_ line: String) -> MarkdownBlock? {
        guard line.hasPrefix("**["), let close = line.range(of: "]") else { return nil }
        let time = String(line[line.index(line.startIndex, offsetBy: 3)..<close.lowerBound])
        guard !time.isEmpty, time.allSatisfy({ $0.isNumber || $0 == ":" }) else { return nil }
        let afterTime = line[close.upperBound...]
        guard let end = afterTime.range(of: ":**") else { return nil }
        let speaker = afterTime[..<end.lowerBound].trimmingCharacters(in: .whitespaces)
        guard !speaker.isEmpty, !speaker.contains("*") else { return nil }
        let text = afterTime[end.upperBound...].trimmingCharacters(in: .whitespaces)
        return .turn(time: time, speaker: speaker, text: text)
    }

    static func listItem(_ line: String) -> MarkdownBlock? {
        var indentWidth = 0
        for character in line {
            if character == " " { indentWidth += 1 } else if character == "\t" { indentWidth += 2 } else { break }
        }
        let indent = indentWidth / 2
        let body = line.trimmingCharacters(in: .whitespaces)
        if let marker = body.first, "-*+".contains(marker), body.dropFirst().first == " " {
            let text = body.dropFirst(2).trimmingCharacters(in: .whitespaces)
            for (box, done) in [("[ ]", false), ("[x]", true), ("[X]", true)] where text.hasPrefix(box) {
                let rest = text.dropFirst(box.count)
                guard rest.isEmpty || rest.first == " " else { continue }
                return .task(text: rest.trimmingCharacters(in: .whitespaces), done: done, indent: indent)
            }
            return .bullet(text: text, indent: indent)
        }
        let digits = body.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count <= 3 {
            let after = body.dropFirst(digits.count)
            if let punctuation = after.first, ".)".contains(punctuation), after.dropFirst().first == " " {
                return .numbered(marker: String(digits) + String(punctuation),
                                 text: after.dropFirst(2).trimmingCharacters(in: .whitespaces), indent: indent)
            }
        }
        return nil
    }
}

extension MarkdownBlocks {
    /// Inline text without its emphasis and code marks ("**Launch** moves" → "Launch moves"),
    /// for places that show plain text: titles, menus, the widget.
    static func plainText(_ text: String) -> String {
        text.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespaces)
    }
}

/// A document cut at its "## " headings: what comes before the first, then each section.
public struct MarkdownSection: Equatable, Sendable {
    public var title: String
    public var blocks: [MarkdownBlock]
}

extension MarkdownBlocks {
    /// Splits at level 1 and 2 headings. A section that starts by repeating its own title (the meeting
    /// summary's "### Summary" under "## Summary") loses the repeat.
    public static func sections(_ blocks: [MarkdownBlock]) -> (preamble: [MarkdownBlock], sections: [MarkdownSection]) {
        var preamble: [MarkdownBlock] = []
        var sections: [MarkdownSection] = []
        for block in blocks {
            if case let .heading(level, text) = block, level <= 2 {
                sections.append(MarkdownSection(title: text, blocks: []))
                continue
            }
            guard !sections.isEmpty else {
                preamble.append(block)
                continue
            }
            if sections[sections.count - 1].blocks.isEmpty, case let .heading(_, text) = block,
               text.caseInsensitiveCompare(sections[sections.count - 1].title) == .orderedSame {
                continue
            }
            sections[sections.count - 1].blocks.append(block)
        }
        return (preamble, sections)
    }
}
