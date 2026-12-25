import Foundation

/// Downloads a book straight to the phone, only when the user taps.
/// One book at a time. Never in bulk, and never through our server.
nonisolated protocol BookDownloader: Sendable {
    /// Where the book is saved on the phone, or will be once it is downloaded.
    func fileURL(for book: GutenbergBook) -> URL

    /// True when the book is already on the phone.
    /// A result row then shows "On your phone" instead of "Download".
    func isOnPhone(_ book: GutenbergBook) -> Bool

    /// Downloads the book and returns where it was saved.
    ///
    /// `progress` gets values from 0 to 1, on the caller's actor, so a view model
    /// can set its own state in it. Cancel the task to stop the download.
    ///
    /// Throws `AppError.noInternet` when offline, `AppError.downloadFailed`
    /// for any other problem, and `CancellationError` when cancelled.
    /// It never leaves a half-written file behind.
    nonisolated(nonsending)
    func download(_ book: GutenbergBook, progress: (Double) -> Void) async throws -> URL
}
