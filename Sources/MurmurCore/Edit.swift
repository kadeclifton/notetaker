import Foundation

/// The prompt for editing selected text by voice: the selection and what you said to do with it.
public enum EditPrompt {
    public static let system = """
    You edit text for the user. You get a piece of text they selected and an instruction they \
    spoke. Apply the instruction to the text and reply with the edited text only: no quotes, no \
    preamble, no explanation, no notes about what changed. Keep the text's language, formatting \
    and line breaks unless the instruction asks otherwise. If the instruction is a question about \
    the text rather than a change, still reply with text that can replace the selection.
    """

    public static func user(text: String, instruction: String) -> String {
        "<instruction>\n\(instruction)\n</instruction>\n<text>\n\(text)\n</text>"
    }

    /// The reply without reasoning, wrappers, code fences or surrounding quotes.
    public static func clean(_ reply: String, original: String) -> String {
        var text = ChatText.visible(reply)
        for (open, close) in [("<text>", "</text>"), ("```", "```")] {
            if text.hasPrefix(open), text.hasSuffix(close), text.count >= open.count + close.count {
                text = String(text.dropFirst(open.count).dropLast(close.count))
                if open == "```", let newline = text.firstIndex(of: "\n"), !text[..<newline].contains(" ") {
                    text = String(text[text.index(after: newline)...])  // a language tag after ```
                }
                text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        let quotes: [(Character, Character)] = [("\"", "\""), ("\u{201C}", "\u{201D}")]
        if let (open, close) = quotes.first(where: { text.first == $0.0 && text.last == $0.1 }), text.count > 1,
           !(original.first == open && original.last == close) {
            text = String(text.dropFirst().dropLast())
        }
        return text
    }
}

/// Copying with ⌘C to read a selection: some code editors copy the whole current line when
/// nothing is selected, which must not be mistaken for a selection.
public enum SelectionCopy {
    /// VS Code and its forks (VSCodium, Cursor, Windsurf), JetBrains IDEs, Android Studio,
    /// Sublime Text, Zed and Nova, by bundle ID.
    static func copiesLineWithoutSelection(_ bundleID: String?) -> Bool {
        guard let id = bundleID?.lowercased() else { return false }
        let exact: Set<String> = ["com.microsoft.vscode", "com.microsoft.vscodeinsiders", "com.vscodium",
                                  "com.todesktop.230313mzl4w4u92",  // Cursor
                                  "com.exafunction.windsurf",
                                  "com.sublimetext.4", "com.sublimetext.3", "dev.zed.zed", "com.panic.nova"]
        return exact.contains(id) || id.hasPrefix("com.jetbrains.") || id.hasPrefix("com.google.android.studio")
    }

    /// What ⌘C put on the clipboard counts as the selection, unless this app copies a whole line
    /// when nothing is selected and that is what it looks like: one line ending in a line break.
    public static func accept(_ copied: String, bundleID: String?) -> Bool {
        guard !copied.isEmpty else { return false }
        guard copiesLineWithoutSelection(bundleID) else { return true }
        let lines = copied.split(separator: "\n", omittingEmptySubsequences: false)
        let wholeLine = copied.hasSuffix("\n") && lines.count == 2
        return !wholeLine
    }
}

public enum EditError: Error, CustomStringConvertible, Equatable {
    case noSelection
    case noModel
    case empty

    public var description: String {
        switch self {
        case .noSelection: return "Select some text first, then hold the hotkey with ⇧ and say how to change it."
        case .noModel: return "Editing needs a language model: start Ollama (ollama pull qwen3:8b) or add an API key."
        case .empty: return "The model returned nothing; the selection is unchanged."
        }
    }
}

/// Applies a spoken instruction to selected text with the Compose model.
public struct Editor: Sendable {
    public var chat: ChatModel
    public var timeout: TimeInterval

    public init(chat: ChatModel, timeout: TimeInterval = 120) {
        self.chat = chat
        self.timeout = timeout
    }

    public func edit(_ text: String, instruction: String) async throws -> String {
        let maxTokens = max(512, text.count / 2 + 512)
        let reply = try await chat.complete(system: EditPrompt.system, user: EditPrompt.user(text: text, instruction: instruction),
                                            maxTokens: maxTokens, timeout: timeout)
        let edited = EditPrompt.clean(reply, original: text)
        if edited.isEmpty { throw EditError.empty }
        return edited
    }
}
