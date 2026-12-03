#if os(macOS)
import ServiceManagement

/// Launch at login through SMAppService. Needs the app to be a real .app bundle.
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    /// Both at once, with one question to macOS (each one is a round trip to a system service).
    static func state() -> (enabled: Bool, needsApproval: Bool) {
        let status = SMAppService.mainApp.status
        return (status == .enabled, status == .requiresApproval)
    }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
#endif
