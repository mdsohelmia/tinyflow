import Foundation

public protocol Downloading: Sendable {
    /// Returns a temporary file the caller must delete. `progress` gets the number of bytes received so far.
    func download(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL
}

public struct URLSessionDownloader: Downloading {
    public init() {}

    public func download(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let delegate = DownloadDelegate(progress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.continuation = continuation
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }
}

/// The continuation is set before the task starts. After that, only the session's serial queue touches the state.
private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    var continuation: CheckedContinuation<URL, any Error>?
    private let progress: @Sendable (Int64) -> Void
    private var result: Result<URL, any Error> = .failure(ModelStoreError.downloadFailed)

    init(progress: @escaping @Sendable (Int64) -> Void) { self.progress = progress }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        progress(totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else { return }
        // The system deletes `location` as soon as this method returns.
        let kept = FileManager.default.temporaryDirectory.appending(path: "TinyFlow-\(UUID()).download")
        result = Result {
            try FileManager.default.moveItem(at: location, to: kept)
            return kept
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error {
            result = .failure((error as? URLError)?.code == .cancelled ? CancellationError() : error)
        }
        continuation?.resume(with: result)
        continuation = nil
    }
}
