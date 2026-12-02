import Foundation

/// The last few things Murmur inserted, for the menu's Recent list. Kept in memory only.
public struct RecentDictations: Sendable, Equatable {
    public struct Item: Sendable, Equatable, Identifiable {
        public var id = UUID()
        public var text: String
        public var mode: DictationMode
        public var date: Date

        /// One line for a menu: the start of the text, whitespace collapsed.
        public var preview: String {
            let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return flat.count > 60 ? String(flat.prefix(57)).trimmingCharacters(in: .whitespaces) + "…" : flat
        }
    }

    public private(set) var items: [Item] = []
    public let limit: Int

    public init(limit: Int = 10) {
        self.limit = limit
    }

    /// Newest first. Saying the same thing twice in a row keeps one entry.
    public mutating func add(_ text: String, mode: DictationMode, at date: Date = Date()) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        items.removeAll { $0.text == trimmed }
        items.insert(Item(text: trimmed, mode: mode, date: date), at: 0)
        if items.count > limit { items.removeLast(items.count - limit) }
    }
}
