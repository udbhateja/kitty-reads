import Foundation

/// One chapter's plain text. Paragraphs are split by blank lines.
nonisolated struct ChapterText: Sendable, Equatable {
    /// 1, 2, 3…, the same numbers as `BookChapters`.
    let chapter: Int
    /// Its file holds several of the book's chapters (`BookChapters.Chapter.parts`),
    /// so the AI member reads only as far into it as the reader has.
    var holdsSeveral = false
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
        /// Where it is in the file's HTML, such as "#chap01 > h2". nil when unknown.
        var selector: String? = nil
    }

    /// Puts the paragraphs into their chapters.
    ///
    /// Left out:
    /// - every file before Chapter 1: the cover, the title page, and "Contents",
    ///   which names later chapters (SPEC.md: later chapter names stay hidden);
    /// - Gutenberg's own text before "*** START OF THE PROJECT GUTENBERG EBOOK"
    ///   and from "*** END OF THE PROJECT GUTENBERG EBOOK" on, with the license heading;
    /// - what comes before Chapter 1 in its own file, like a preface that tells the story;
    /// - each chapter's title at its start. Joined to the first sentence, a quote read
    ///   "Mr. Sherlock Holmes Mr. Sherlock Holmes, who was…".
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
        var start = paragraphs.lastIndex(where: { isStartMarker($0.text) }).map { $0 + 1 } ?? 0
        if let story = firstChapterStart(in: paragraphs[start...], chapters: chapters) {
            start = story
        }

        var found: [(chapter: Int, paragraphs: [Paragraph])] = []
        for var paragraph in paragraphs[start...] {
            if isEndMarker(paragraph.text) { break }
            guard let file = files.firstIndex(of: Self.file(paragraph.file)), file >= firstFile,
                  let chapter = chapters.chapter(at: paragraph.file)
            else { continue }

            let text = paragraph.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty || isLicenseHeading(text) { continue }
            paragraph = Paragraph(file: paragraph.file, text: text, selector: paragraph.selector)

            if found.last?.chapter == chapter {
                found[found.count - 1].paragraphs.append(paragraph)
            } else {
                found.append((chapter, [paragraph]))
            }
        }
        return found.compactMap { text(of: $0.paragraphs, in: chapters.chapters[$0.chapter - 1]) }
    }

    // MARK: Chapters

    /// One chapter's text, without the title at its start: a heading, or the title's words
    /// in order. In a file with several chapters, their headings go too. nil when nothing is left.
    private static func text(of paragraphs: [Paragraph], in chapter: BookChapters.Chapter) -> ChapterText? {
        var titleLeft = words(chapter.title)
        let inside = Set((chapter.parts ?? []).map { words($0.title) }.filter { !$0.isEmpty })
        let story = paragraphs
            .drop { paragraph in
                let found = words(paragraph.text)
                let isTitle = !found.isEmpty && titleLeft.starts(with: found)
                if isTitle { titleLeft.removeFirst(found.count) }
                return isTitle || isHeading(paragraph.selector)
            }
            .filter { !inside.contains(words($0.text)) }
        guard !story.isEmpty else { return nil }
        return ChapterText(
            chapter: chapter.number,
            holdsSeveral: chapter.parts != nil,
            text: story.map(\.text).joined(separator: "\n\n")
        )
    }

    // MARK: Rules

    /// Where Chapter 1's text starts, when front matter shares its file.
    /// Found by the place the book's contents point to, else by its title.
    /// nil when there is nothing to skip, or neither is found.
    private static func firstChapterStart(in paragraphs: ArraySlice<Paragraph>, chapters: BookChapters) -> Int? {
        guard let href = chapters.firstChapterHref, let chapter = chapters.chapters.first else { return nil }
        let inFile = paragraphs.indices.filter { file(paragraphs[$0].file) == file(href) }
        if let anchor = href.firstIndex(of: "#").map({ String(href[$0...]) }),
           let found = inFile.first(where: {
               let selector = paragraphs[$0].selector
               return selector == anchor || selector?.hasPrefix(anchor + " ") == true
           }) {
            return found
        }
        let title = words(chapter.title)
        return inFile.first { words(paragraphs[$0].text) == title }
    }

    /// The element is an h1 to h6.
    private static func isHeading(_ selector: String?) -> Bool {
        guard let element = selector?.components(separatedBy: " > ").last else { return false }
        let tag = element.prefix { $0.isLetter || $0.isNumber }
        return ["h1", "h2", "h3", "h4", "h5", "h6"].contains(String(tag))
    }

    /// Lowercase words and numbers, to compare titles whatever their marks and line breaks.
    private static func words(_ text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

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
