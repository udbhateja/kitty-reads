import Foundation
import Observation

/// Which books are on the phone, and which are downloading now.
/// A book downloads only when the user taps, straight from Gutenberg to the phone.
@MainActor
@Observable
final class BookDownloads {
    enum State: Equatable {
        case notOnPhone
        /// From 0 to 1.
        case downloading(Double)
        case onPhone
        /// The row shows "That didn't download." with "Try again".
        case failed
    }

    private(set) var states: [GutenbergBook.ID: State] = [:]

    private let downloader: any BookDownloader
    private var tasks: [GutenbergBook.ID: Task<Void, Never>] = [:]

    init(downloader: any BookDownloader) {
        self.downloader = downloader
    }

    /// Goes up when a download finishes, so Home can look at the shelf again.
    var onPhoneCount: Int {
        states.values.count { $0 == .onPhone }
    }

    /// The books downloading now. They count toward the Free shelf already.
    var downloadingIDs: [GutenbergBook.ID] {
        Array(tasks.keys)
    }

    func state(of book: GutenbergBook) -> State {
        states[book.id] ?? .notOnPhone
    }

    /// Looks for each book on the phone. Call it when new results come in.
    /// A new search also clears an old "That didn't download."
    func check(_ books: [GutenbergBook]) {
        for book in books where tasks[book.id] == nil {
            states[book.id] = downloader.isOnPhone(book) ? .onPhone : .notOnPhone
        }
    }

    /// A book was removed on Home, so its rows offer it again.
    func removed(_ id: GutenbergBook.ID) {
        guard tasks[id] == nil else { return }
        states[id] = .notOnPhone
    }

    /// "Download" and "Try again". A second tap while it downloads does nothing.
    func start(_ book: GutenbergBook) {
        guard tasks[book.id] == nil else { return }
        states[book.id] = .downloading(0)
        tasks[book.id] = Task { await download(book) }
    }

    func download(_ book: GutenbergBook) async {
        defer { tasks[book.id] = nil }
        states[book.id] = .downloading(0)
        do {
            _ = try await downloader.download(book) { fraction in
                self.states[book.id] = .downloading(fraction)
            }
            states[book.id] = .onPhone
        } catch is CancellationError {
            states[book.id] = .notOnPhone
        } catch {
            states[book.id] = .failed
        }
    }

    /// Where the book is saved, for opening it. Nil until it is on the phone.
    func fileURL(for book: GutenbergBook) -> URL? {
        state(of: book) == .onPhone ? downloader.fileURL(for: book) : nil
    }
}
