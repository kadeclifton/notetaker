import Foundation

/// How fast the person types, in words a minute. "Time saved" compares dictating with typing at
/// this speed. It is set in Settings → General and kept on this Mac, like the stats themselves.
public enum TypingSpeed {
    public static let defaultsKey = "typingWordsPerMinute"
    /// About how fast most people type.
    public static let standard = 40
    public static let range = 10...200

    /// `value`, kept within `range`.
    public static func clamped(_ value: Int) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    /// The speed saved in `defaults`, or `standard` when none has been set.
    public static func current(in defaults: UserDefaults = .standard) -> Int {
        guard defaults.object(forKey: defaultsKey) != nil else { return standard }
        return clamped(defaults.integer(forKey: defaultsKey))
    }
}
