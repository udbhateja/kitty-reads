import Foundation
import OSLog

/// The Free shelf (SPEC.md, "Membership"): 3 books, plus the book of any club the reader is in.
/// Books on the shelf count, not downloads, so removing a book frees a place at once.
/// The limit is only on adding a book. A book the reader already has is never locked.
nonisolated enum ShelfRule {
    static let freeBooks = 3

    /// How many books count toward the 3. A club's book never counts.
    /// - Parameters: IDs as the reader uses them, such as "gutenberg-2852".
    static func countedBooks(onShelf: Set<String>, clubBooks: Set<String>) -> Int {
        onShelf.subtracting(clubBooks).count
    }

    /// True when a Free reader needs a membership to add this book.
    static func isFull(adding id: String, onShelf: Set<String>, clubBooks: Set<String>) -> Bool {
        guard !clubBooks.contains(id), !onShelf.contains(id) else { return false }
        return countedBooks(onShelf: onShelf, clubBooks: clubBooks) >= freeBooks
    }

    /// True when a Free reader needs a membership to add a book of their own. Which book
    /// is known only once it is picked, so it counts as a new one: it is never a club's book.
    static func isFullForOwnBook(onShelf: Set<String>, clubBooks: Set<String>) -> Bool {
        countedBooks(onShelf: onShelf, clubBooks: clubBooks) >= freeBooks
    }
}

/// Decides whether a new book can go on the shelf, or the paywall opens first.
@MainActor
final class ShelfLimit {
    let membership: Membership
    let network: any NetworkStatus
    private let shelf: any BookShelf
    /// The books of my clubs. Read each time, because clubs load after the app opens.
    private let clubBooks: () -> Set<String>

    private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Membership")

    init(
        membership: Membership,
        shelf: any BookShelf,
        network: any NetworkStatus,
        clubBooks: @escaping () -> Set<String>
    ) {
        self.membership = membership
        self.shelf = shelf
        self.network = network
        self.clubBooks = clubBooks
    }

    /// - Parameters:
    ///   - id: the book to add, such as "gutenberg-139".
    ///   - coming: books downloading now. They count as if they were on the shelf.
    func allowsAdding(_ id: String, coming: Set<String>) async -> Bool {
        if await membership.isMemberNow() { return true }
        let onShelf: [String]
        do {
            onShelf = try await shelf.bookIDs()
        } catch {
            // Our own problem reading the folder. Never block a reader for it.
            Self.log.error("The shelf can't be counted: \(error)")
            return true
        }
        return !ShelfRule.isFull(adding: id, onShelf: Set(onShelf).union(coming), clubBooks: clubBooks())
    }

    /// "Add my own EPUB or PDF" with 3 books that count opens the paywall instead of Files.
    /// - Parameter coming: books downloading now. They count as if they were on the shelf.
    func allowsAddingOwnBook(coming: Set<String>) async -> Bool {
        if await membership.isMemberNow() { return true }
        let onShelf: [String]
        do {
            onShelf = try await shelf.bookIDs()
        } catch {
            // Our own problem reading the folder. Never block a reader for it.
            Self.log.error("The shelf can't be counted: \(error)")
            return true
        }
        return !ShelfRule.isFullForOwnBook(onShelf: Set(onShelf).union(coming), clubBooks: clubBooks())
    }

    /// The paywall for "Add my own EPUB or PDF" with a full shelf.
    func paywallForOwnBook() -> PaywallModel {
        PaywallModel(reason: .ownBook, membership: membership, network: network)
    }

    /// The paywall for "Download" on a 4th book.
    func paywall(forBook title: String) -> PaywallModel {
        PaywallModel(reason: .book(title: title), membership: membership, network: network)
    }
}

extension GutenbergBook {
    /// The reader's ID for the book, such as "gutenberg-2852".
    var readerID: String { ClubScreenModel.readerID(of: id) }
}
