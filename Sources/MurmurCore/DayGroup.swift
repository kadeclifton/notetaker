import Foundation

/// "Today", "Yesterday", "Previous 7 Days"…: how Library lists group pieces and meetings by date.
public enum DayGroup: Hashable, Sendable, Comparable {
    case today
    case yesterday
    case previous7Days
    case previous30Days
    /// The first of the month, for anything older.
    case month(Date)

    public static func of(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> DayGroup {
        let day = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: day, to: today).day ?? 0
        switch days {
        case ..<1: return .today
        case 1: return .yesterday
        case 2...7: return .previous7Days
        case 8...30: return .previous30Days
        default:
            let start = calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? day
            return .month(start)
        }
    }

    public func title(calendar: Calendar = .current, now: Date = Date()) -> String {
        switch self {
        case .today: return "Today"
        case .yesterday: return "Yesterday"
        case .previous7Days: return "Previous 7 Days"
        case .previous30Days: return "Previous 30 Days"
        case let .month(start):
            let sameYear = calendar.component(.year, from: start) == calendar.component(.year, from: now)
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.setLocalizedDateFormatFromTemplate(sameYear ? "MMMM" : "MMMM yyyy")
            return formatter.string(from: start)
        }
    }

    /// Newest first.
    public static func < (lhs: DayGroup, rhs: DayGroup) -> Bool {
        switch (lhs, rhs) {
        case let (.month(a), .month(b)): return a > b
        case (.month, _): return false
        case (_, .month): return true
        default: return lhs.rank < rhs.rank
        }
    }

    private var rank: Int {
        switch self {
        case .today: return 0
        case .yesterday: return 1
        case .previous7Days: return 2
        case .previous30Days: return 3
        case .month: return 4
        }
    }

    /// `items` grouped by day, newest group first, keeping their order within each group.
    public static func group<Item>(_ items: [Item], now: Date = Date(), calendar: Calendar = .current,
                                   date: (Item) -> Date) -> [DaySection<Item>] {
        var order: [DayGroup] = []
        var buckets: [DayGroup: [Item]] = [:]
        for item in items {
            let group = of(date(item), now: now, calendar: calendar)
            if buckets[group] == nil { order.append(group) }
            buckets[group, default: []].append(item)
        }
        return order.sorted().map { DaySection(group: $0, items: buckets[$0] ?? []) }
    }
}

/// One group of a list split by `DayGroup`.
public struct DaySection<Item>: Identifiable {
    public var group: DayGroup
    public var items: [Item]
    public var id: DayGroup { group }
}
