import Foundation

/// Where the text is going, as far as Murmur can tell: it helps cleanup pick the register and
/// Compose pick a style.
public struct TargetContext: Sendable, Equatable {
    /// Name of the app the text is going into, e.g. "Slack".
    public var appName: String?
    /// Title of its focused window, e.g. "Inbox - Gmail" in a browser. Only Compose uses it.
    public var windowTitle: String?

    public init(appName: String? = nil, windowTitle: String? = nil) {
        self.appName = appName
        self.windowTitle = windowTitle
    }
}
