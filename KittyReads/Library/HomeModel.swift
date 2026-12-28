import Foundation
import Observation
import OSLog

/// What Home shows: my books and my clubs.
@MainActor
@Observable
final class HomeModel {
    /// nil until the shelf has been looked at.
    private(set) var books: [ShelfBook]?
    /// "That didn't work." with "Try again", in place of the books.
    private(set) var booksFailed = false
    /// "That didn't work." above the books: a book couldn't be removed.
    private(set) var removeFailed = false
    /// "My clubs".
    let clubs: MyClubs

    /// Also used by the club screens for their "No internet" strips.
    let network: any NetworkStatus
    private let shelf: any BookShelf

    private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Home")

    init(shelf: any BookShelf, clubs: MyClubs, network: any NetworkStatus) {
        self.shelf = shelf
        self.clubs = clubs
        self.network = network
    }

    /// Home loads the clubs again when this changes.
    var isOnline: Bool { network.isOnline }

    /// "No internet. Your clubs may not be up to date."
    var showsOfflineStrip: Bool {
        !network.isOnline || clubs.isOffline
    }

    /// "That didn't work." above the clubs, for any other problem.
    var showsClubsError: Bool {
        !showsOfflineStrip && clubs.errorMessage != nil
    }

    func loadBooks() async {
        do {
            books = try await shelf.books()
            booksFailed = false
            // A new book whose chapters the rules weren't sure of: the AI's answer shows when it comes.
            if await shelf.findChapters() { books = try await shelf.books() }
        } catch is CancellationError {
            // Home went away. It loads again when it comes back.
        } catch {
            Self.log.error("The shelf can't be read: \(error)")
            booksFailed = true
        }
    }

    /// "Remove it". The reader's place stays on the phone.
    func remove(_ book: ShelfBook) async {
        removeFailed = false
        do {
            try await shelf.remove(book)
        } catch {
            Self.log.error("Book \(book.id, privacy: .public) not removed: \(error)")
            removeFailed = true
        }
        await loadBooks()
    }

    /// Home went away. A failed remove isn't said again when it comes back.
    func leave() {
        removeFailed = false
    }

    func loadClubs() async {
        await clubs.load()
    }

    /// Keeps the online state up to date until the task is cancelled.
    func watchNetwork() async {
        if let monitor = network as? NetworkMonitor {
            await monitor.watch()
        }
    }
}
