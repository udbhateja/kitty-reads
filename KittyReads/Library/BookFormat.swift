import Foundation
import UniformTypeIdentifiers

/// The kinds of book file the shelf holds. A book's file in the books folder ends in
/// its format's extension, such as "gutenberg-2852.epub" or "own-3f9c0a1b2c3d4e5f.epub".
nonisolated enum BookFormat: String, CaseIterable, Sendable {
    case epub
    /// A PDF has pages, not text that flows. Its chapters come from its outline, or blocks
    /// of 15 pages, and the AI member reads its pages with words (ticket 2.3.3).
    case pdf

    /// The kinds "Add my own EPUB or PDF" takes from Files.
    static let importable: [BookFormat] = [.epub, .pdf]

    var fileExtension: String { rawValue }

    var contentType: UTType {
        switch self {
        case .epub: .epub
        case .pdf: .pdf
        }
    }

    /// nil for a file the shelf doesn't hold.
    init?(file: URL) {
        self.init(rawValue: file.pathExtension.lowercased())
    }
}

/// A book the reader added from Files: an EPUB or PDF of their own.
nonisolated enum OwnBook {
    /// Every own book's ID starts with this. The rest comes from what is in the file,
    /// not its name, so removing it and adding it again keeps the reader's place.
    static let idPrefix = "own-"

    static func isOwn(_ id: String) -> Bool { id.hasPrefix(idPrefix) }

    /// Where the picked file's name is kept, next to the book: "own-….name".
    /// It is the title when the file has none, as many PDFs don't.
    static func nameFile(for id: String, in booksFolder: URL) -> URL {
        booksFolder.appending(path: "\(id).name", directoryHint: .notDirectory)
    }
}
