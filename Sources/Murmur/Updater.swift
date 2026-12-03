#if os(macOS)
import AppKit
import Security
import MurmurCore

/// Finds newer releases on GitHub and installs them in place: download the zip in the background,
/// check that the new app is signed by the same developer and notarized, then, when you choose
/// Restart to Update, swap it in and relaunch. Settings, models and permissions carry over because
/// the signature's identity does not change.
@MainActor
final class Updater {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        /// Newer release found but not downloaded (the background download failed).
        case available(ReleaseInfo)
        case downloading(ReleaseInfo)
        /// Downloaded and verified; Restart to Update installs it at once.
        case ready(ReleaseInfo, app: URL)
        case installing(String)
        case failed(String)
    }

    private(set) var state: State = .idle
    /// Called when `state` changes, for the menu.
    var onChange: (() -> Void)?

    /// Where releases come from: the settings' choice, else the repository this copy was built
    /// from. Nil for a build with neither, which then never checks.
    private var repository = AppIdentity.repository
    private var includeBetas = false
    private var timer: Timer?
    private var checking = false
    /// What `configure` last set up. Settings are applied again after every change to any of them;
    /// only a change to these re-arms the checks.
    private var configured: UpdatesConfig?
    private var firstCheck: Task<Void, Never>?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// The newer release, whether or not it has been downloaded yet.
    var available: ReleaseInfo? {
        switch state {
        case let .available(release), let .downloading(release), let .ready(release, _): return release
        case .idle, .checking, .upToDate, .installing, .failed: return nil
        }
    }

    var isReady: Bool {
        if case .ready = state { return true }
        return false
    }

    /// Checks shortly after launch and then every six hours, if the settings allow it.
    func configure(_ config: UpdatesConfig) {
        guard config != configured else { return }
        configured = config
        repository = config.repository.isEmpty ? AppIdentity.repository : config.repository
        includeBetas = config.betaUpdates
        timer?.invalidate()
        timer = nil
        firstCheck?.cancel()
        firstCheck = nil
        guard config.checkAutomatically, repository != nil else { return }
        firstCheck = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.check(userInitiated: false)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.check(userInitiated: false) }
        }
    }

    /// From the menu, or on the timer. A background check never replaces a visible error or an install.
    func check(userInitiated: Bool) async {
        guard !checking else { return }
        switch state {
        case .installing, .downloading: return
        default: break
        }
        guard let repository else {
            if userInitiated {
                set(.failed("This copy of Murmur was built without a GitHub repository, so it has nowhere to look for updates."))
            }
            return
        }
        checking = true
        defer { checking = false }
        let previous = state
        if userInitiated { set(.checking) }
        do {
            let latest = try await UpdateChecker(repository: repository).latest(includeBetas: includeBetas)
            if UpdateChecker.isNewer(latest, than: currentVersion) {
                // This release was downloaded before and failed its checks: offer it, but don't fetch
                // it again in the background every few hours. Asking for it still tries again.
                if !userInitiated, latest.tag == Self.rejectedTag {
                    if available == nil { set(.available(latest)) }
                    return
                }
                if case let .ready(release, app) = previous {
                    // Already downloaded: keep it ready. An older download makes way for this one.
                    if release.tag == latest.tag {
                        set(previous)
                        return
                    }
                    Self.discardDownload(app)
                }
                prepare(latest, userInitiated: userInitiated)
            } else if userInitiated || available != nil {
                set(.upToDate)
            }
        } catch {
            if userInitiated { set(.failed("Could not check for updates: \(Self.describe(error))")) }
        }
    }

    /// Downloads and verifies in the background; the menu then offers Restart to Update.
    private func prepare(_ release: ReleaseInfo, userInitiated: Bool = false, thenRestart: Bool = false) {
        switch state {
        case .installing, .downloading: return
        default: break
        }
        set(.downloading(release))
        Task { [weak self] in
            guard let self else { return }
            do {
                let newApp = try await self.downloadAndVerify(release)
                self.set(.ready(release, app: newApp))
                if thenRestart { self.restartToUpdate() }
            } catch {
                // A download that failed its checks would fail them again; a network error may not.
                if error is Rejected { Self.rejectedTag = release.tag }
                if userInitiated || thenRestart {
                    self.set(.failed("Update failed: \(Self.describe(error)) You can download it from the release page instead."))
                } else {
                    // Try again at the next check; meanwhile the menu can still offer it.
                    self.set(.available(release))
                }
            }
        }
    }

    /// Installs the downloaded update and relaunches. Downloads it first if needed.
    func install(_ release: ReleaseInfo) {
        if isReady { restartToUpdate() } else { prepare(release, userInitiated: true, thenRestart: true) }
    }

    private func restartToUpdate() {
        guard case let .ready(release, newApp) = state else { return }
        set(.installing("Installing \(release.tag)…"))
        do {
            try replaceRunningApp(with: newApp)
            Self.discardDownload(newApp)
            set(.installing("Restarting…"))
            // Quitting saves a running meeting first (AppDelegate.applicationShouldTerminate).
            AppMaintenance.relaunch()
        } catch {
            set(.failed("Update failed: \(Self.describe(error)) You can download it from the release page instead."))
        }
    }

    func openReleasePage() {
        guard let url = available?.page ?? repository.flatMap({ URL(string: "https://github.com/\($0)/releases/latest") })
        else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Steps

    /// Downloads the release into a folder of its own in the temporary folder, unpacks it and
    /// checks it. Returns the app; the folder is deleted when anything fails.
    private func downloadAndVerify(_ release: ReleaseInfo) async throws -> URL {
        // Without a Developer ID of its own this copy can never verify a download, so don't fetch one.
        guard Self.teamIdentifier(of: Bundle.main.bundleURL) != nil else { throw Rejected(reason: Self.unsignedCopy) }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent(Self.workPrefix + UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        do {
            let newApp = try await download(release, into: work)
            do {
                try await verify(newApp, as: release)
            } catch {
                throw Rejected(reason: error)
            }
            return newApp
        } catch {
            try? FileManager.default.removeItem(at: work)
            throw error
        }
    }

    private func download(_ release: ReleaseInfo, into work: URL) async throws -> URL {
        let (downloaded, response) = try await URLSession.shared.download(from: release.download)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            try? FileManager.default.removeItem(at: downloaded)
            throw MessageError("the download answered HTTP \(http.statusCode).")
        }
        let zip = work.appendingPathComponent("Murmur.zip")
        try FileManager.default.moveItem(at: downloaded, to: zip)
        try await Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
        try? FileManager.default.removeItem(at: zip)
        let newApp = work.appendingPathComponent("Murmur.app")
        guard FileManager.default.fileExists(atPath: newApp.path) else { throw MessageError("the zip has no Murmur.app.") }
        return newApp
    }

    /// Why an ad-hoc or self-signed copy cannot take updates by itself.
    private static let unsignedCopy =
        MessageError("this copy of Murmur is not signed with a Developer ID, so it cannot verify the update.")

    /// A download that failed its checks, as opposed to one that could not be fetched.
    private struct Rejected: Error {
        let reason: Error
    }

    /// The whole point: only an app from the same developer, intact and notarized, and the release
    /// it was published as, replaces this one.
    private func verify(_ newApp: URL, as release: ReleaseInfo) async throws {
        guard let ours = Self.teamIdentifier(of: Bundle.main.bundleURL) else { throw Self.unsignedCopy }
        guard Self.teamIdentifier(of: newApp) == ours else {
            throw MessageError("the download is not signed by the same developer.")
        }
        let bundle = Bundle(url: newApp)
        guard bundle?.bundleIdentifier == Bundle.main.bundleIdentifier else {
            throw MessageError("the download is a different app.")
        }
        // The version inside must be the release's own (scripts/build-app.sh stamps the tag into it)
        // and newer than this copy, so an older build cannot be passed off as an update.
        let bundledVersion = bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        guard let version = bundledVersion.flatMap({ ReleaseVersion($0) }), version == release.version else {
            throw MessageError("the download is version \(bundledVersion ?? "unknown"), not \(release.version).")
        }
        guard let running = ReleaseVersion(currentVersion), running < version else {
            throw MessageError("the download is not newer than this copy (\(currentVersion)).")
        }
        // Signed through Apple's Developer ID chain, for this team, as the Security framework sees it.
        // Required only when this copy passes the same test, so a copy signed some other way (or a
        // mistake in the requirement) can never block updates; the checks above and below still apply.
        if let requirement = Self.developerIDRequirement(team: ours), await Self.satisfies(Bundle.main.bundleURL, requirement) {
            guard await Self.satisfies(newApp, requirement) else {
                throw MessageError("the download is not signed with this developer's Developer ID.")
            }
        }
        // Two separate checks of the same bundle, run side by side: intact, and accepted by Gatekeeper.
        async let intact: Void = Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", newApp.path])
        async let notarized: Void = Self.run("/usr/sbin/spctl", ["--assess", "--type", "execute", newApp.path])
        _ = try await (intact, notarized)
    }

    /// Swaps the bundle on disk. The running process keeps its already-open files until it quits.
    private func replaceRunningApp(with newApp: URL) throws {
        let current = Bundle.main.bundleURL
        guard FileManager.default.isWritableFile(atPath: current.deletingLastPathComponent().path) else {
            throw MessageError("Murmur's folder (\(current.deletingLastPathComponent().path)) is not writable.")
        }
        _ = try FileManager.default.replaceItemAt(current, withItemAt: newApp, backupItemName: nil, options: [])
    }

    private func set(_ newState: State) {
        state = newState
        onChange?()
    }

    // MARK: Helpers

    nonisolated private static let workPrefix = "MurmurUpdate-"

    /// The release whose download failed its checks, so background checks leave it alone.
    private static var rejectedTag: String? {
        get { UserDefaults.standard.string(forKey: "updateRejectedTag") }
        set { UserDefaults.standard.set(newValue, forKey: "updateRejectedTag") }
    }

    /// Deletes update downloads left in the temporary folder by a crash or a quit mid-download.
    /// Run at launch, when none can be in use.
    nonisolated static func sweepLeftovers() {
        let prefix = workPrefix
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            for item in (try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
            where item.lastPathComponent.hasPrefix(prefix) {
                try? fm.removeItem(at: item)
            }
        }
    }

    /// Deletes the temporary folder a downloaded update came in.
    private static func discardDownload(_ app: URL) {
        let folder = app.deletingLastPathComponent()
        guard folder.lastPathComponent.hasPrefix(workPrefix) else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    /// The Team ID a signature names; nil for ad-hoc builds. It is only what the signature claims:
    /// `satisfies`, codesign and spctl are what check it.
    nonisolated private static func teamIdentifier(of app: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any] else { return nil }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Apple's root certificate, Apple's Developer ID intermediate, a Developer ID Application
    /// certificate, and this team in it. Nil if the requirement cannot be made.
    nonisolated private static func developerIDRequirement(team: String) -> SecRequirement? {
        guard !team.isEmpty, team.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        let text = "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
            + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
            + " and certificate leaf[subject.OU] = \"\(team)\""
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess else { return nil }
        return requirement
    }

    /// Whether the app's signature is valid, nested code included, and meets `requirement`. This
    /// reads the whole bundle, so it runs off the main thread.
    nonisolated private static func satisfies(_ app: URL, _ requirement: SecRequirement) async -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCheckValidityWithErrors(code, flags, requirement, nil) == errSecSuccess
    }

    /// Runs one of macOS's own tools; throws with what it said when it refuses.
    private static func run(_ tool: String, _ arguments: [String]) async throws {
        let result = try await ProcessRunner.run(tool, arguments: arguments)
        guard result.status == 0 else {
            let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (tool as NSString).lastPathComponent
            throw MessageError("\(name) refused it\(message.isEmpty ? "" : ": \(message)").")
        }
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? Rejected { return describe(error.reason) }
        if let error = error as? MessageError { return error.description }
        if let error = error as? UpdateError { return error.description }
        if let error = error as? URLError { return error.localizedDescription + "." }
        return "\(error)."
    }
}
#endif
