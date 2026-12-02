#if os(macOS)
import Foundation

/// Who publishes this copy of Murmur. scripts/build-app.sh stamps it into Info.plist from the
/// repository it builds (CI's, or the clone's origin remote), so the source never names an author
/// and a fork works under its own name without edits.
enum AppIdentity {
    /// "owner/name" on GitHub, where updates come from and Settings' links point; nil for a build
    /// from a clone without a GitHub remote, and for `swift run`.
    static var repository: String? {
        let value = Bundle.main.object(forInfoDictionaryKey: "MurmurRepository") as? String ?? ""
        return value.split(separator: "/").count == 2 ? value : nil
    }

    /// A page of the repository on GitHub ("issues/new/choose"), if there is one.
    static func page(_ path: String) -> URL? {
        repository.flatMap { URL(string: "https://github.com/\($0)/\(path)") }
    }

    /// The bundle ID macOS knows Murmur by (permissions, settings); a placeholder when unbundled.
    static var bundleID: String {
        Bundle.main.bundleIdentifier ?? "local.murmur"
    }
}
#endif
