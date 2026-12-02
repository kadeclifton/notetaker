import Foundation

/// Where Murmur keeps its settings, API keys and models.
public enum AppPaths {
    /// `~/.config/murmur`, or `$MURMUR_HOME` if set.
    public static var directory: URL {
        if let custom = ProcessInfo.processInfo.environment["MURMUR_HOME"], !custom.isEmpty {
            return URL(fileURLWithPath: expandTilde(custom), isDirectory: true)
        }
        return URL(fileURLWithPath: expandTilde("~/.config/murmur"), isDirectory: true)
    }

    public static var configFile: URL { directory.appendingPathComponent("config.json") }
    public static var envFile: URL { directory.appendingPathComponent(".env") }

    /// Expands `~`, and treats relative paths as relative to `directory`.
    public static func resolve(_ path: String) -> String {
        let expanded = expandTilde(path)
        return expanded.hasPrefix("/") ? expanded : directory.appendingPathComponent(expanded).path
    }

    public static func expandTilde(_ path: String) -> String {
        guard path == "~" || path.hasPrefix("~/") else { return path }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return home + path.dropFirst()
    }

    /// `text` with the home folder written as "~" ("/Users/alex/x" → "~/x"), so a report or log
    /// does not carry the user's name. Only whole path components match: with the home folder
    /// "/Users/al", "/Users/alex" stays as it is.
    static func redactingHome(_ text: String, home: String = NSHomeDirectory()) -> String {
        let home = home.hasSuffix("/") ? String(home.dropLast()) : home
        guard !home.isEmpty else { return text }
        var result = ""
        var rest = Substring(text)
        while let range = rest.range(of: home) {
            // A letter, digit, "-" or "_" right after it means a longer name, such as "/Users/alex".
            let isWholeComponent = rest[range.upperBound...].first.map { !($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } ?? true
            result += rest[..<range.lowerBound]
            result += isWholeComponent ? "~" : home
            rest = rest[range.upperBound...]
        }
        return result + rest
    }
}
