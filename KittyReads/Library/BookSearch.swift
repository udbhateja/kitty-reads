import Foundation

/// A book found on Project Gutenberg.
nonisolated struct GutenbergBook: Identifiable, Hashable, Sendable {
    /// Gutenberg's book number, like 1342 for Pride and Prejudice.
    let id: Int
    let title: String
    /// Missing for some books, like anonymous ones.
    let author: String?

    /// Cover picture. Some books have none: then show the paper cover.
    var coverURL: URL? {
        URL(string: "https://www.gutenberg.org/cache/epub/\(id)/pg\(id).cover.medium.jpg")
    }

    /// EPUB with images. Download it only when the user taps, straight to the phone.
    var epubURL: URL? {
        URL(string: "https://www.gutenberg.org/ebooks/\(id).epub3.images")
    }
}

/// Finds free books by title or author.
protocol BookSearch: Sendable {
    /// Empty array means no book was found.
    /// Throws `AppError.noInternet` when offline.
    func search(_ query: String) async throws -> [GutenbergBook]
}
