import Foundation

/// A book on the reader's shelf, with what its row on Home shows.
nonisolated struct ShelfBook: Identifiable, Hashable, Sendable {
    /// The same ID the reader uses, such as "gutenberg-2852".
    let id: String
    let title: String
    let author: String?
    /// The EPUB on the phone.
    let file: URL
    /// The cover picture saved from the EPUB. nil for a book with none.
    var cover: URL?
    /// The chapter the reader is on.
    var chapter = 1
    /// 0 when the book couldn't be read. The row then shows no chapter.
    var chapterCount = 0
    /// How far into the whole book, from 0 to 1.
    var progress = 0.0

    /// "Chapter 2 of 15".
    var chapterText: String? {
        chapterCount > 0 ? "Chapter \(chapter) of \(chapterCount)" : nil
    }

    /// Picks the colors of the paper cover.
    var coverID: Int {
        let last = id.split(separator: "-").last ?? ""
        // A Gutenberg number, or the first hex digits of an own book's fingerprint.
        return Int(last) ?? Int(last.prefix(8), radix: 16) ?? 0
    }

    /// An EPUB or PDF the reader added from Files. Clubs can't read it.
    var isOwnBook: Bool { OwnBook.isOwn(id) }

    /// The free book's number at Gutenberg. nil for a book from somewhere else.
    var gutenbergID: Int? {
        id.hasPrefix("gutenberg-") ? Int(id.dropFirst("gutenberg-".count)) : nil
    }

    var readerBook: ReaderBook {
        ReaderBook(id: id, title: title, file: file, author: author)
    }
}

/// The books on the phone.
protocol BookShelf {
    /// The book read or added last comes first.
    func books() async throws -> [ShelfBook]

    /// Takes the book off the phone. The reader's place, finished chapters and chats
    /// stay, so getting the book again carries on from there.
    func remove(_ book: ShelfBook) async throws

    /// The IDs of the books on the phone, for the Free shelf limit.
    func bookIDs() async throws -> [String]

    /// Asks the AI for the chapters of books whose contents the app's rules weren't sure of
    /// (ticket 3.7). Returns true when a book got new chapters, so Home reads the shelf again.
    func findChapters() async -> Bool
}

extension BookShelf {
    func findChapters() async -> Bool { false }

    func bookIDs() async throws -> [String] {
        try await books().map(\.id)
    }
}

/// "Remove this book?" (DESIGN.md, Library, "Remove message words").
nonisolated enum RemoveWords {
    static let title = "Remove this book?"
    static let remove = "Remove it"
    static let keep = "Keep it"

    /// - Parameters:
    ///   - clubBook: I am in a club that reads this book.
    ///   - ownBook: an EPUB or PDF I added from Files.
    static func text(clubBook: Bool, ownBook: Bool = false) -> String {
        if ownBook {
            return "It comes off this phone. Your place is saved, so you can add it again and carry on."
        }
        let text = "It comes off this phone. Your place is saved, so you can get it again and carry on."
        return clubBook ? text + " Your club will show “Get the book” again." : text
    }
}
