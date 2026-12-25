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
        Int(id.split(separator: "-").last ?? "") ?? 0
    }

    var readerBook: ReaderBook {
        ReaderBook(id: id, title: title, file: file, author: author)
    }
}

/// The books on the phone.
protocol BookShelf {
    /// The book read or added last comes first.
    func books() async throws -> [ShelfBook]
}
