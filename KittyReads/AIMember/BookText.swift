import Foundation

/// One chapter's plain text. Paragraphs are split by blank lines.
nonisolated struct ChapterText: Sendable, Equatable {
    /// 1, 2, 3…, the same numbers as `BookChapters`.
    let chapter: Int
    let text: String
}

/// What the AI member needs from a book: its details and the text of its chapters.
nonisolated struct BookText: Sendable, Equatable {
    let title: String
    let author: String?
    /// The book's language by name, such as "English". translate-question puts the question into it.
    let language: String
    /// Only story chapters, in book order. No cover, title page, "Contents" or license.
    let chapters: [ChapterText]
}

/// Reads a book's text on the phone. Readium in the app, a fake in tests.
nonisolated protocol BookTextLoader: Sendable {
    func text(of file: URL) async throws -> BookText
}

nonisolated extension BookText {
    /// One paragraph of the book, and the file of the book it is in.
    nonisolated struct Paragraph: Sendable, Equatable {
        /// The file's href. A "#fragment" at the end is fine.
        let file: String
        let text: String
    }

    /// Puts the paragraphs into their chapters.
    ///
    /// Left out:
    /// - every file before Chapter 1: the cover, the title page, and "Contents",
    ///   which names later chapters (SPEC.md: later chapter names stay hidden);
    /// - Gutenberg's own text before "*** START OF THE PROJECT GUTENBERG EBOOK"
    ///   and from "*** END OF THE PROJECT GUTENBERG EBOOK" on, with the license heading.
    ///
    /// No Readium types here, so it can be tested with plain strings.
    /// - Parameter readingOrder: the book's files in reading order, written like `Paragraph.file`.
    static func chapters(
        from paragraphs: [Paragraph],
        readingOrder: [String],
        chapters: BookChapters
    ) -> [ChapterText] {
        let files = readingOrder.map(Self.file)
        let firstFile = chapters.chapters.first?.startFile ?? 0
        let start = paragraphs.lastIndex(where: { isStartMarker($0.text) }).map { $0 + 1 } ?? 0

        var texts: [(chapter: Int, paragraphs: [String])] = []
        for paragraph in paragraphs[start...] {
            if isEndMarker(paragraph.text) { break }
            guard let file = files.firstIndex(of: Self.file(paragraph.file)), file >= firstFile,
                  let chapter = chapters.chapter(at: paragraph.file)
            else { continue }

            let text = paragraph.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty || isLicenseHeading(text) { continue }

            if texts.last?.chapter == chapter {
                texts[texts.count - 1].paragraphs.append(text)
            } else {
                texts.append((chapter, [text]))
            }
        }
        return texts.map { ChapterText(chapter: $0.chapter, text: $0.paragraphs.joined(separator: "\n\n")) }
    }

    // MARK: Rules

    private static func file(_ href: String) -> String {
        String(href.prefix { $0 != "#" })
    }

    /// "*** START OF THE PROJECT GUTENBERG EBOOK …" or older "… OF THIS PROJECT GUTENBERG EBOOK".
    private static func isStartMarker(_ text: String) -> Bool {
        isMarker(text, "START")
    }

    private static func isEndMarker(_ text: String) -> Bool {
        isMarker(text, "END")
    }

    private static func isMarker(_ text: String, _ word: String) -> Bool {
        let upper = text.uppercased()
        return upper.contains("\(word) OF THE PROJECT GUTENBERG EBOOK")
            || upper.contains("\(word) OF THIS PROJECT GUTENBERG EBOOK")
    }

    /// "THE FULL PROJECT GUTENBERG™ LICENSE", which comes just before the end marker.
    private static func isLicenseHeading(_ text: String) -> Bool {
        let upper = text.uppercased()
        return text.count < 80 && upper.contains("GUTENBERG") && upper.contains("LICENSE")
    }
}
