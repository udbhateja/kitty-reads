import Foundation
import Synchronization

/// For previews and tests. Never touches the internet or saves a file.
nonisolated final class FakeBookDownloader: BookDownloader {
    /// Thrown after the progress steps, if set.
    let error: AppError?
    /// Sent to `progress` one by one.
    let steps: [Double]
    /// Waits this long after the steps, before it finishes or fails.
    let delay: Duration

    private let saved: Mutex<Set<GutenbergBook.ID>>

    init(
        onPhone: Set<GutenbergBook.ID> = [],
        error: AppError? = nil,
        steps: [Double] = [0.4, 1],
        delay: Duration = .zero
    ) {
        self.saved = Mutex(onPhone)
        self.error = error
        self.steps = steps
        self.delay = delay
    }

    func fileURL(for book: GutenbergBook) -> URL {
        URL.temporaryDirectory.appending(path: "fake-\(book.id).epub", directoryHint: .notDirectory)
    }

    func isOnPhone(_ book: GutenbergBook) -> Bool {
        saved.withLock { $0.contains(book.id) }
    }

    nonisolated(nonsending)
    func download(_ book: GutenbergBook, progress: (Double) -> Void) async throws -> URL {
        for step in steps { progress(step) }
        if delay > .zero { try await Task.sleep(for: delay) }
        if let error { throw error }
        saved.withLock { _ = $0.insert(book.id) }
        return fileURL(for: book)
    }
}
