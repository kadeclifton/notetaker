#if os(macOS)
import Foundation
import MurmurCore

/// Downloads a Whisper model into the models folder of Murmur's settings folder, with progress,
/// for the setup window and Settings. One download at a time.
@MainActor
final class ModelDownloader: ObservableObject {
    enum State: Equatable {
        case idle
        case downloading(WhisperModelOption, progress: Double)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    /// Called on the main actor when a model has been saved.
    var onFinished: ((WhisperModelOption) -> Void)?

    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    /// The download in progress. Reports from any other (one cancelled since) are ignored.
    private var current: UUID?

    var isDownloading: Bool {
        if case .downloading = state { return true }
        return false
    }

    func download(_ option: WhisperModelOption) {
        guard !isDownloading else { return }
        state = .downloading(option, progress: 0)
        let token = UUID()
        current = token
        let delegate = DownloadDelegate(option: option, token: token, owner: self)
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        self.session = session
        task = session.downloadTask(with: option.url)
        task?.resume()
    }

    func cancel() {
        task?.cancel()
        finish(.idle)
    }

    fileprivate func progressed(_ option: WhisperModelOption, fraction: Double, token: UUID) {
        guard token == current, case .downloading = state else { return }
        state = .downloading(option, progress: fraction)
    }

    fileprivate func completed(_ option: WhisperModelOption, error: String?, token: UUID) {
        guard token == current else { return }
        if let error {
            finish(.failed(error))
        } else {
            finish(.idle)
            onFinished?(option)
        }
    }

    private func finish(_ newState: State) {
        state = newState
        current = nil
        session?.finishTasksAndInvalidate()
        session = nil
        task = nil
    }
}

/// URLSession's delegate runs on a background queue; it checks the file and moves it into place
/// there (the temporary file is deleted as soon as the callback returns) and reports back on main.
private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let option: WhisperModelOption
    let token: UUID
    weak var owner: ModelDownloader?
    private var moveError: String?
    /// The last progress sent to the main thread. URLSession reports every chunk it receives,
    /// hundreds of times a second on a fast line; the progress bar only needs whole percents.
    private var reported = -1.0

    init(option: WhisperModelOption, token: UUID, owner: ModelDownloader) {
        self.option = option
        self.token = token
        self.owner = owner
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let fraction = DownloadCheck.fraction(written: totalBytesWritten, expected: totalBytesExpectedToWrite,
                                              fallback: Int64(option.megabytes) * 1_000_000)
        guard DownloadCheck.isWorthReporting(fraction, after: reported) else { return }
        reported = fraction
        let option = self.option
        let token = self.token
        let owner = self.owner
        DispatchQueue.main.async {
            MainActor.assumeIsolated { owner?.progressed(option, fraction: fraction, token: token) }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let destination = option.localURL()
        do {
            // A real model is hundreds of megabytes; anything tiny is an error page.
            try DownloadCheck.verify(location, response: downloadTask.response, minimumBytes: 20_000_000,
                                     sha256: option.sha256)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            moveError = "\(error)"
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if (error as? URLError)?.code == .cancelled { return }
        let message = error.map { "Download failed: \($0.localizedDescription)" }
            ?? moveError.map { "Download failed: \($0)" }
        let option = self.option
        let token = self.token
        let owner = self.owner
        DispatchQueue.main.async {
            MainActor.assumeIsolated { owner?.completed(option, error: message, token: token) }
        }
    }
}
#endif
