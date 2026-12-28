import Foundation

/// Where the reader is in a book, down to the spot on the page.
nonisolated struct ReadingPlace: Codable, Sendable, Equatable {
    /// The book file the place is in. `BookChapters` finds the chapter from it.
    let href: String
    /// Readium's `Locator` as JSON. Opening the book at it lands on the same page.
    let locator: String

    /// How far into its file the place is, from 0 to 1, read from the locator.
    /// nil when the locator doesn't say. The progress bar then counts it as the file's start.
    var progression: Double? {
        saved?.locations?.progression
    }

    /// A PDF's page, from 1, read from the locator. nil for an EPUB, or when it doesn't say.
    var page: Int? {
        guard let locations = saved?.locations else { return nil }
        let fragment = locations.fragments?.lazy.compactMap { $0.hasPrefix("page=") ? Int($0.dropFirst(5)) : nil }.first
        return fragment ?? locations.position
    }

    private var saved: SavedLocator? {
        // A locator without these is normal, so there is no error to show.
        try? JSONDecoder().decode(SavedLocator.self, from: Data(locator.utf8))
    }

    /// The parts of Readium's locator JSON that the progress bar needs.
    private struct SavedLocator: Decodable {
        struct Locations: Decodable {
            let progression: Double?
            let position: Int?
            let fragments: [String]?
        }
        let locations: Locations?
    }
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

    /// When the place was last saved, so Home can put the book read last first.
    /// nil when this book was never opened.
    func savedDate(for bookID: String) throws -> Date? {
        let path = try fileURL(bookID).path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        return try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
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
