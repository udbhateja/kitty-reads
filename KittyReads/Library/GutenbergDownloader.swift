import Foundation
import Synchronization

/// Downloads EPUBs from Project Gutenberg into Application Support/Books.
/// That folder is skipped in iCloud backup, because the books can be downloaded again.
/// iOS never clears it by itself, so a book stays readable offline.
nonisolated struct GutenbergDownloader: BookDownloader {
    /// Allows one connection to Gutenberg at a time, so two taps never download in parallel.
    var session: URLSession = GutenbergDownloader.oneAtATime
    var folder: URL = GutenbergDownloader.booksFolder

    static let booksFolder = URL.applicationSupportDirectory
        .appending(path: "Books", directoryHint: .isDirectory)

    static let oneAtATime: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.httpMaximumConnectionsPerHost = 1
        // The book is saved to the phone. Don't keep a second copy in the cache.
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    func fileURL(for book: GutenbergBook) -> URL {
        folder.appending(path: "gutenberg-\(book.id).epub", directoryHint: .notDirectory)
    }

    func isOnPhone(_ book: GutenbergBook) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(for: book).path(percentEncoded: false))
    }

    nonisolated(nonsending)
    func download(_ book: GutenbergBook, progress: (Double) -> Void) async throws -> URL {
        let destination = fileURL(for: book)
        if isOnPhone(book) {
            progress(1)
            return destination
        }
        guard let url = book.epubURL else { throw AppError.downloadFailed }

        // The download runs off the main actor. Its progress comes back
        // through this stream, and `progress` is called here, on the caller's actor.
        let (updates, continuation) = AsyncStream.makeStream(
            of: Double.self,
            bufferingPolicy: .bufferingNewest(1)
        )
        async let saved = Self.fetch(url, to: destination, session: session, progress: continuation)

        progress(0)
        for await fraction in updates {
            progress(fraction)
        }
        return try await saved
    }

    @concurrent
    private static func fetch(
        _ url: URL,
        to destination: URL,
        session: URLSession,
        progress: AsyncStream<Double>.Continuation
    ) async throws -> URL {
        defer { progress.finish() }

        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("application/epub+zip", forHTTPHeaderField: "Accept")
        request.setValue("KittyReads/1.0 (iOS)", forHTTPHeaderField: "User-Agent")

        let tempURL: URL
        let response: URLResponse
        do {
            (tempURL, response) = try await session.download(
                for: request,
                delegate: ProgressReporter(progress)
            )
        } catch {
            throw downloadError(error)
        }
        // The temp file is ours to delete. After a successful save it is gone already.
        defer { removeIfThere(tempURL) }

        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              isEPUB(tempURL)
        else { throw AppError.downloadFailed }

        try Task.checkCancellation()

        do {
            try save(tempURL, to: destination)
        } catch {
            removeIfThere(destination)
            throw AppError.downloadFailed
        }
        progress.yield(1)
        return destination
    }

    /// Moves the finished file into place in one step, so a half-written book never shows up.
    private static func save(_ tempURL: URL, to destination: URL) throws {
        let files = FileManager.default
        var folder = destination.deletingLastPathComponent()
        try files.createDirectory(at: folder, withIntermediateDirectories: true)

        var noBackup = URLResourceValues()
        noBackup.isExcludedFromBackup = true
        try folder.setResourceValues(noBackup)

        // Another tap may have saved the same book a moment ago. Keep that copy.
        if files.fileExists(atPath: destination.path(percentEncoded: false)) { return }
        try files.moveItem(at: tempURL, to: destination)
    }

    /// An EPUB is a zip file, so it starts with "PK".
    /// This catches an error page that came back as a 200.
    private static func isEPUB(_ file: URL) -> Bool {
        do {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() } // Closing a read-only file can't lose data.
            return try handle.read(upToCount: 2) == Data("PK".utf8)
        } catch {
            return false
        }
    }

    private static func removeIfThere(_ file: URL) {
        // Only clean-up: the user has nothing to do if this fails.
        try? FileManager.default.removeItem(at: file)
    }

    private static func downloadError(_ error: Error) -> Error {
        if error is CancellationError || (error as? URLError)?.code == .cancelled {
            return CancellationError()
        }
        return AppError.from(error) == .noInternet ? AppError.noInternet : AppError.downloadFailed
    }
}

/// Watches one download task and sends its progress from 0 to 1.
private nonisolated final class ProgressReporter: NSObject, URLSessionTaskDelegate, Sendable {
    private let progress: AsyncStream<Double>.Continuation
    private let observation = Mutex<NSKeyValueObservation?>(nil)

    init(_ progress: AsyncStream<Double>.Continuation) {
        self.progress = progress
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let progress = progress
        let watch = task.progress.observe(\.fractionCompleted) { taskProgress, _ in
            progress.yield(min(max(taskProgress.fractionCompleted, 0), 1))
        }
        observation.withLock { $0 = watch }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        observation.withLock { $0?.invalidate(); $0 = nil }
    }
}
