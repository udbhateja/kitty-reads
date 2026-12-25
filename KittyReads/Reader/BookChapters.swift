import Foundation

/// The chapters of a book, and which chapter a place in the book is in.
///
/// What counts as a chapter (agreed with Uday, 25 Dec 2026): the top-level
/// entries of the book's own table of contents, leaving out Gutenberg's title
/// page, "Contents" and the license at the end. Entries that start in the same
/// file of the book count as one chapter, so a chapter always starts at the top
/// of a file. Gutenberg EPUBs split their files at chapters, so this matches
/// the book.
///
/// Chapters are numbered from 1, in book order. This is the number the whole
/// app uses: `ChapterProgress`, the AI member, the quiz and the club.
///
/// No Readium types here, so it can be tested with plain strings.
nonisolated struct BookChapters: Sendable, Equatable {
    nonisolated struct Chapter: Sendable, Equatable {
        /// 1, 2, 3…
        let number: Int
        /// As the book writes it. Empty when the book gives none.
        let title: String
        /// Where the chapter starts: its file's index in the book's reading order.
        let startFile: Int
    }

    /// One top-level entry of the book's table of contents.
    nonisolated struct Entry: Sendable, Equatable {
        let title: String
        /// The file it points to. A "#fragment" at the end is fine.
        let href: String
    }

    let chapters: [Chapter]
    /// The book's files in reading order, without fragments.
    private let files: [String]

    var count: Int { chapters.count }

    /// - Parameters:
    ///   - readingOrder: the book's files, in reading order.
    ///   - tableOfContents: the top-level entries, in book order.
    ///   - bookTitle: used to spot the title page when the book has no "Contents" entry.
    init(readingOrder: [String], tableOfContents: [Entry], bookTitle: String?) {
        let files = readingOrder.map(Self.file)
        self.files = files

        // Each entry with the index of its file. Entries for files not in the book are dropped.
        var entries: [(entry: Entry, file: Int)] = tableOfContents.compactMap { entry in
            files.firstIndex(of: Self.file(entry.href)).map { (entry, $0) }
        }

        // Gutenberg's license at the end.
        entries.removeAll { Self.isLicense($0.entry) }

        // The title page and "Contents" at the start, and every file before them.
        if let contents = entries.prefix(6).last(where: { Self.isContents($0.entry.title) }) {
            entries.removeAll { $0.file <= contents.file }
        } else if let first = entries.first, Self.isBookTitle(first.entry.title, bookTitle) {
            entries.removeAll { $0.file <= first.file }
        }

        // One chapter per file. An entry that points back to an earlier file is skipped.
        var chapters: [Chapter] = []
        for (entry, file) in entries where file > (chapters.last?.startFile ?? -1) {
            chapters.append(Chapter(
                number: chapters.count + 1,
                title: entry.title.trimmingCharacters(in: .whitespacesAndNewlines),
                startFile: file
            ))
        }

        // No usable table of contents: each file is a chapter.
        if chapters.isEmpty {
            chapters = files.indices.map { Chapter(number: $0 + 1, title: "", startFile: $0) }
        }
        self.chapters = chapters
    }

    /// The chapter a place in the book is in.
    ///
    /// The cover, title page and "Contents" count as Chapter 1.
    /// The license after the last chapter counts as the last chapter.
    /// - Parameter href: the file the place is in. A "#fragment" at the end is fine.
    /// - Returns: nil when the file is not part of the book.
    func chapter(at href: String) -> Int? {
        guard let index = files.firstIndex(of: Self.file(href)) else { return nil }
        return chapters.last(where: { $0.startFile <= index })?.number ?? 1
    }

    // MARK: Rules

    /// The file part of an href, without "#fragment".
    private static func file(_ href: String) -> String {
        String(href.prefix { $0 != "#" })
    }

    /// Gutenberg's own license at the end of every book.
    private static func isLicense(_ entry: Entry) -> Bool {
        if entry.href.hasSuffix("#pg-footer-heading") { return true }
        let title = entry.title.uppercased()
        return title.contains("GUTENBERG") && title.contains("LICENSE")
    }

    private static func isContents(_ title: String) -> Bool {
        ["contents", "table of contents"].contains(plain(title))
    }

    private static func isBookTitle(_ title: String, _ bookTitle: String?) -> Bool {
        guard let bookTitle else { return false }
        let book = plain(bookTitle)
        return !book.isEmpty && plain(title) == book
    }

    /// Lowercase letters, digits and single spaces only: "A STUDY IN SCARLET." becomes "a study in scarlet".
    private static func plain(_ text: String) -> String {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .joined(separator: " ")
    }
}
