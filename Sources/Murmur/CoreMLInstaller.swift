#if os(macOS)
import Foundation
import MurmurCore

/// Downloads and unpacks a model's Core ML encoder next to it, which is all the bundled
/// whisper.cpp needs to run that part on the Neural Engine. Removing it goes back to the GPU.
@MainActor
final class CoreMLInstaller: ObservableObject {
    enum State: Equatable {
        case idle
        case downloading(progress: Double)
        case unpacking
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    private var session: URLSession?
    private var model = ""
    private var done: (@MainActor (Bool) -> Void)?
    /// The install in progress. `cancel()` clears it, and every later step checks it, so a
    /// cancelled install never puts an encoder in place.
    private var current: UUID?

    var isBusy: Bool {
        switch state {
        case .downloading, .unpacking: return true
        case .idle, .failed: return false
        }
    }

    func install(_ option: WhisperModelOption, forModel model: String, then done: @escaping @MainActor (Bool) -> Void) {
        guard !isBusy else { return }
        self.model = model
        self.done = done
        state = .downloading(progress: 0)
        let token = UUID()
        current = token
        let delegate = CoreMLDownloadDelegate(expectedBytes: Int64(option.coreMLMegabytes) * 1_000_000,
                                              sha256: option.encoderSHA256, token: token, owner: self)
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        self.session = session
        session.downloadTask(with: option.coreMLURL).resume()
    }

    func cancel() {
        session?.invalidateAndCancel()
        session = nil
        done = nil
        current = nil
        if isBusy { state = .idle }
    }

    /// Takes the encoder away at once (renamed, so whisper.cpp no longer finds it) and deletes it in
    /// the background, since it can be a gigabyte of small files.
    static func remove(forModel model: String) throws {
        let encoder = URL(fileURLWithPath: CoreMLEncoder.path(forModel: model))
        guard FileManager.default.fileExists(atPath: encoder.path) else { return }
        let removed = encoder.deletingLastPathComponent().appendingPathComponent(".coreml-removed-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: encoder, to: removed)
        discard(removed)
    }

    fileprivate func progressed(_ fraction: Double, token: UUID) {
        guard token == current, case .downloading = state else { return }
        state = .downloading(progress: fraction)
    }

    fileprivate func downloaded(_ zip: URL?, error: String?, token: UUID) {
        guard token == current else {
            if let zip { Self.discard(zip) }
            return
        }
        session?.finishTasksAndInvalidate()
        session = nil
        guard let zip, error == nil else {
            finish(ok: false, failure: "Neural Engine download failed: \(error ?? "no file").")
            return
        }
        state = .unpacking
        let model = self.model
        Task { [weak self] in
            do {
                let unpacked = try await Self.unpack(zip, forModel: model)
                defer { Self.discard(unpacked.scratch) }
                guard let self, self.current == token else { return }
                try Self.remove(forModel: model)
                try FileManager.default.moveItem(at: unpacked.encoder, to: URL(fileURLWithPath: CoreMLEncoder.path(forModel: model)))
                self.finish(ok: true, failure: nil)
            } catch {
                guard let self, self.current == token else { return }
                self.finish(ok: false, failure: "Could not unpack the Core ML encoder: \(error)")
            }
        }
    }

    private func finish(ok: Bool, failure: String?) {
        state = failure.map(State.failed) ?? .idle
        current = nil
        let done = self.done
        self.done = nil
        done?(ok)
    }

    /// Unzips into a scratch folder next to the model, off the main thread, so a half-unpacked
    /// encoder is never picked up. The caller moves the encoder into place and deletes the folder.
    nonisolated private static func unpack(_ zip: URL, forModel model: String) async throws -> (scratch: URL, encoder: URL) {
        defer { try? FileManager.default.removeItem(at: zip) }
        let destination = URL(fileURLWithPath: CoreMLEncoder.path(forModel: model))
        let scratch = destination.deletingLastPathComponent().appendingPathComponent(".coreml-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        do {
            let result = try await ProcessRunner.run("/usr/bin/ditto", arguments: ["-x", "-k", zip.path, scratch.path])
            guard result.status == 0 else { throw MessageError("ditto: \(result.stderr)") }
            guard let encoder = try FileManager.default.contentsOfDirectory(at: scratch, includingPropertiesForKeys: nil)
                .first(where: { $0.pathExtension == "mlmodelc" }) else { throw MessageError("the zip has no .mlmodelc") }
            return (scratch, encoder)
        } catch {
            try? FileManager.default.removeItem(at: scratch)
            throw error
        }
    }

    /// Deletes a file or folder in the background.
    nonisolated private static func discard(_ url: URL) {
        Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: url) }
    }

    /// Deletes what an install or removal cut short by a crash or a quit left behind: half-unpacked
    /// and removed encoders in the models folder (they can be a gigabyte), and downloaded zips in the
    /// temporary folder. Run at launch, when none can be in use.
    nonisolated static func sweepLeftovers() {
        let models = AppPaths.directory.appendingPathComponent("models", isDirectory: true)
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            for item in (try? fm.contentsOfDirectory(at: models, includingPropertiesForKeys: nil)) ?? []
            where item.lastPathComponent.hasPrefix(".coreml-") {
                try? fm.removeItem(at: item)
            }
            for item in (try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
            where item.lastPathComponent.hasPrefix("murmur-coreml-") && item.pathExtension == "zip" {
                try? fm.removeItem(at: item)
            }
        }
    }
}

/// Runs on URLSession's queue; checks and keeps the downloaded file (it is deleted when the
/// callback returns) and reports back on main.
private final class CoreMLDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let expectedBytes: Int64
    let sha256: String?
    let token: UUID
    weak var owner: CoreMLInstaller?
    private var kept: URL?
    private var failure: String?
    /// The last progress sent to the main thread: whole percents only (see `DownloadCheck`).
    private var reported = -1.0

    init(expectedBytes: Int64, sha256: String?, token: UUID, owner: CoreMLInstaller) {
        self.expectedBytes = expectedBytes
        self.sha256 = sha256
        self.token = token
        self.owner = owner
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let fraction = DownloadCheck.fraction(written: totalBytesWritten, expected: totalBytesExpectedToWrite,
                                              fallback: expectedBytes)
        guard DownloadCheck.isWorthReporting(fraction, after: reported) else { return }
        reported = fraction
        let token = self.token
        let owner = self.owner
        DispatchQueue.main.async {
            MainActor.assumeIsolated { owner?.progressed(fraction, token: token) }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            try DownloadCheck.verify(location, response: downloadTask.response, minimumBytes: 1_000_000, sha256: sha256)
            let kept = FileManager.default.temporaryDirectory.appendingPathComponent("murmur-coreml-\(UUID().uuidString).zip")
            try FileManager.default.moveItem(at: location, to: kept)
            self.kept = kept
        } catch {
            failure = "\(error)"
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if (error as? URLError)?.code == .cancelled { return }
        let message = error.map { $0.localizedDescription } ?? failure
        let kept = self.kept
        let token = self.token
        let owner = self.owner
        DispatchQueue.main.async {
            MainActor.assumeIsolated { owner?.downloaded(kept, error: message, token: token) }
        }
    }
}
#endif
