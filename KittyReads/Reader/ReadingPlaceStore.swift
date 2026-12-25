import Foundation

/// Where the reader is in a book, down to the spot on the page.
nonisolated struct ReadingPlace: Codable, Sendable, Equatable {
    /// The book file the place is in. `BookChapters` finds the chapter from it.
    let href: String
    /// Readium's `Locator` as JSON. Opening the book at it lands on the same page.
    let locator: String
}

/// Saves each book's `ReadingPlace` on the phone, so the book opens where the
/// reader left it, also after the app is closed.
///
/// One small JSON file per book in Application Support/Reading, next to
/// `ChapterProgressStore`'s files. Nothing here is secret.
actor ReadingPlaceStore {
    private let folder: URL

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "Reading", directoryHint: .isDirectory)) {
        self.folder = folder
    }

    /// nil when this book was never opened.
    /// - Parameter bookID: a stable ID, such as "gutenberg-2852".
    func place(for bookID: String) throws -> ReadingPlace? {
        let url = try fileURL(bookID)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        return try JSONDecoder().decode(ReadingPlace.self, from: Data(contentsOf: url))
    }

    func save(_ place: ReadingPlace, for bookID: String) throws {
        let url = try fileURL(bookID)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(place).write(to: url, options: .atomic)
    }

    /// For when a book is removed from the phone.
    func remove(for bookID: String) throws {
        let url = try fileURL(bookID)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
        try FileManager.default.removeItem(at: url)
    }

    /// Same file naming as `ChapterProgressStore`: letters, digits, "-" and "_" stay,
    /// anything else is percent-encoded, so no ID can leave the folder.
    private func fileURL(_ bookID: String) throws -> URL {
        guard !bookID.isEmpty,
              let safe = bookID.addingPercentEncoding(withAllowedCharacters: Self.safeCharacters)
        else { throw CocoaError(.fileNoSuchFile) }
        return folder.appending(path: "place-\(safe).json")
    }

    private static let safeCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
}
