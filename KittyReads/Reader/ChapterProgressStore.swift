import Foundation

/// Saves each book's `ChapterProgress` on the phone.
///
/// One small JSON file per book in Application Support/Reading, like `ClubCache`.
/// Nothing here is secret.
actor ChapterProgressStore {
    private let folder: URL

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "Reading", directoryHint: .isDirectory)) {
        self.folder = folder
    }

    /// nil when this book was never opened.
    /// - Parameter bookID: a stable ID, such as "gutenberg-2852".
    func progress(for bookID: String) throws -> ChapterProgress? {
        let url = try fileURL(bookID)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        return try JSONDecoder().decode(ChapterProgress.self, from: Data(contentsOf: url))
    }

    func save(_ progress: ChapterProgress, for bookID: String) throws {
        let url = try fileURL(bookID)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(progress).write(to: url, options: .atomic)
    }

    /// For when a book is removed from the phone.
    func remove(for bookID: String) throws {
        let url = try fileURL(bookID)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
        try FileManager.default.removeItem(at: url)
    }

    // MARK: Files

    /// Letters, digits, "-" and "_" stay; anything else is percent-encoded,
    /// so two IDs never share a file and no ID can leave the folder.
    private func fileURL(_ bookID: String) throws -> URL {
        guard !bookID.isEmpty,
              let safe = bookID.addingPercentEncoding(withAllowedCharacters: Self.safeCharacters)
        else { throw CocoaError(.fileNoSuchFile) }
        return folder.appending(path: "chapters-\(safe).json")
    }

    private static let safeCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
}
