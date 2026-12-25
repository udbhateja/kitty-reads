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
nonisolated struct BookChapters: Codable, Sendable, Equatable {
    nonisolated struct Chapter: Codable, Sendable, Equatable {
        /// 1, 2, 3…
        let number: Int
        /// As the book writes it. Empty when the book gives none.
        let title: String
        /// Where the chapter starts: its file's index in the book's reading order.
        let startFile: Int
        /// The contents entries inside this chapter's first file, when there are several,
        /// like Chapters I to X of Pride and Prejudice. They are not chapters of their own,
        /// so the AI member goes no further than the reader has read (`ChapterProgress.spot`).
        /// nil for the rest.
        var parts: [Entry]? = nil

        /// The title without "Chapter 2." in front, because the number shows on its own.
        /// "Chapter 2. The Curse of the Baskervilles" gives "The Curse of the Baskervilles".
        /// Empty when the title is only a number, like "CHAPTER 2".
        var name: String { BookChapters.name(fromTitle: title) }
    }

    /// One top-level entry of the book's table of contents.
    nonisolated struct Entry: Codable, Sendable, Equatable {
        let title: String
        /// The file it points to. A "#fragment" at the end is fine.
        let href: String
    }

    let chapters: [Chapter]
    /// The book's own "Contents" page. It shows the names of later chapters, so
    /// the reader leaves it out (agreed with Uday, 25 Dec 2026). The chapter list does its job.
    let hiddenFiles: Set<String>
    /// Where Chapter 1 starts, such as "h-0.xhtml#chap01", when the title page or
    /// "Contents" is in the same file, before it. The AI member starts reading there.
    /// nil when Chapter 1 has its file to itself.
    let firstChapterHref: String?
    /// The book's files in reading order, without fragments and without `hiddenFiles`.
    /// `Chapter.startFile` counts in this list.
    private let files: [String]
    /// Where the last chapter ends: the file of Gutenberg's license, or the end of the book.
    private let endFile: Int

    var count: Int { chapters.count }

    /// The files where a chapter starts. The big chapter header shows at their top.
    var startFiles: Set<String> { Set(chapters.map { files[$0.startFile] }) }

    /// The last file of each chapter that has a next one. "Next chapter" shows at their end.
    var endFiles: Set<String> { Set(chapters.dropFirst().map { files[$0.startFile - 1] }) }

    /// - Parameters:
    ///   - readingOrder: the book's files, in reading order, with the "Contents" page.
    ///     The reader then leaves out `hiddenFiles` from it.
    ///   - tableOfContents: the top-level entries, in book order.
    ///   - bookTitle: used to spot the title page when the book has no "Contents" entry.
    init(readingOrder: [String], tableOfContents: [Entry], bookTitle: String?) {
        let files = readingOrder.map(Self.file)

        // Each entry with the index of its file. Entries for files not in the book are dropped.
        var entries: [(entry: Entry, file: Int)] = tableOfContents.compactMap { entry in
            files.firstIndex(of: Self.file(entry.href)).map { (entry, $0) }
        }

        // Gutenberg's license at the end.
        let licenseFile = entries.first { Self.isLicense($0.entry) }?.file
        entries.removeAll { Self.isLicense($0.entry) }

        // The title page and "Contents" at the start, and every file before them.
        let contents = entries.prefix(6).lastIndex { Self.isContents($0.entry.title) }
        let titlePage = entries.first.map { Self.isBookTitle($0.entry.title, bookTitle) } == true ? 0 : nil
        var contentsFile: Int?
        var firstChapterHref: String?
        if let front = contents ?? titlePage {
            let file = entries[front].file
            // Some books start the story in that same file: Pride and Prejudice has
            // Chapters I to X there. A numbered chapter in it stays, with what follows.
            let story = entries.indices.first {
                $0 > front && entries[$0].file == file && Self.isNumbered(entries[$0].entry.title)
            }
            if let story {
                firstChapterHref = entries[story].entry.href
                entries.removeSubrange(..<story)
            } else {
                entries.removeAll { $0.file <= file }
                // "Contents" is left out of the reader only when no chapter is in its file.
                if contents != nil { contentsFile = file }
            }
        }

        // One chapter per file. An entry that points back to an earlier file is skipped.
        var chapters: [Chapter] = []
        for (entry, file) in entries where file > (chapters.last?.startFile ?? -1) {
            let inFile = entries.filter { $0.file == file }.map(\.entry)
            chapters.append(Chapter(
                number: chapters.count + 1,
                title: entry.title.trimmingCharacters(in: .whitespacesAndNewlines),
                startFile: file,
                parts: inFile.count > 1 ? inFile : nil
            ))
        }

        // No usable table of contents: each file is a chapter.
        if chapters.isEmpty {
            chapters = files.indices.map { Chapter(number: $0 + 1, title: "", startFile: $0) }
            contentsFile = nil
        }

        self.firstChapterHref = firstChapterHref

        // The license only ends the last chapter if it comes after it.
        let lastStart = chapters.last?.startFile ?? 0
        var end = files.count
        if let licenseFile, licenseFile > lastStart {
            end = licenseFile
        }

        // Leave out "Contents". It comes before every chapter, so a chapter
        // never starts in it. Indexes after it move down by one.
        guard let contentsFile else {
            self.files = files
            self.chapters = chapters
            self.hiddenFiles = []
            self.endFile = end
            return
        }
        func shown(_ index: Int) -> Int { index > contentsFile ? index - 1 : index }
        var shownFiles = files
        shownFiles.remove(at: contentsFile)
        self.files = shownFiles
        self.hiddenFiles = [files[contentsFile]]
        self.chapters = chapters.map {
            Chapter(number: $0.number, title: $0.title, startFile: shown($0.startFile), parts: $0.parts)
        }
        self.endFile = shown(end)
    }

    /// How far into its chapter a place is, from 0 (its start) to 1 (its end).
    ///
    /// The cover and title page before Chapter 1 give 0.
    /// The license after the last chapter gives 1.
    /// - Parameters:
    ///   - href: the file the place is in. A "#fragment" at the end is fine.
    ///   - progression: how far into that file, from 0 to 1, as Readium gives it.
    /// - Returns: 0 when the file is not part of the book.
    func fraction(at href: String, progression: Double) -> Double {
        guard let index = files.firstIndex(of: Self.file(href)),
              let number = chapter(at: href)
        else { return 0 }
        let start = chapters[number - 1].startFile
        let end = number < count ? chapters[number].startFile : endFile
        guard index >= start else { return 0 }
        guard index < end else { return 1 }
        let inFile = min(max(progression, 0), 1)
        return (Double(index - start) + inFile) / Double(end - start)
    }

    /// How far into the whole book, from 0 to 1, for the one progress bar.
    /// Each chapter fills an equal part, so the bar matches "Chapter 2 of 15".
    /// - Parameters:
    ///   - chapter: the chapter on screen, from 1.
    ///   - fraction: how far into it, from 0 to 1.
    func bookProgress(chapter: Int, fraction: Double) -> Double {
        guard count > 0 else { return 0 }
        let done = Double(min(max(chapter, 1), count) - 1) + min(max(fraction, 0), 1)
        return done / Double(count)
    }

    /// The chapter whose end is on screen, or nil. The quiz counts that chapter as finished.
    ///
    /// - Parameters:
    ///   - href: the last file on screen. A "#fragment" at the end is fine.
    ///   - bottom: how far into that file the bottom of the screen is, from 0 to 1, as Readium gives it.
    /// - Returns: the chapter, when `href` is its last file and the bottom of that file shows.
    ///   The license after the last chapter gives the last chapter.
    func chapterEnded(at href: String, bottom: Double) -> Int? {
        guard let index = files.firstIndex(of: Self.file(href)),
              let number = chapter(at: href)
        else { return nil }
        let end = number < count ? chapters[number].startFile : endFile
        if index >= end { return number }
        return index == end - 1 && bottom >= Self.endOfFile ? number : nil
    }

    /// The bottom of the screen this close to a file's end counts as its end.
    static let endOfFile = 0.98

    /// The chapter a place in the book is in.
    ///
    /// The cover and title page count as Chapter 1.
    /// The license after the last chapter counts as the last chapter.
    /// - Parameter href: the file the place is in. A "#fragment" at the end is fine.
    /// - Returns: nil when the file is not part of the book, or is hidden like "Contents".
    func chapter(at href: String) -> Int? {
        guard let index = files.firstIndex(of: Self.file(href)) else { return nil }
        return chapters.last(where: { $0.startFile <= index })?.number ?? 1
    }

    /// The chapter a place in the story is in, for the AI member.
    ///
    /// Unlike `chapter(at:)`, a file before Chapter 1 gives nil: the cover, the title page,
    /// and a preface in its own file, which may tell the ending. Counted in the same list
    /// of files as the chapters, so a hidden "Contents" can't shift it.
    /// - Parameter href: the file the place is in. A "#fragment" at the end is fine.
    /// - Returns: nil before Chapter 1, when the file is not part of the book, or is hidden like "Contents".
    func storyChapter(at href: String) -> Int? {
        guard let index = files.firstIndex(of: Self.file(href)),
              let first = chapters.first, index >= first.startFile
        else { return nil }
        return chapter(at: href)
    }

    // MARK: Shared files

    /// The file's place among the book's files, when its chapter's file holds several of
    /// the book's chapters. nil for any other file.
    func sharedFile(at href: String) -> Int? {
        guard let index = files.firstIndex(of: Self.file(href)),
              let number = chapter(at: href), chapters[number - 1].parts != nil
        else { return nil }
        return index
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

    /// "Chapter I.", "II. The Curse" or just "IV": the title of a numbered chapter.
    private static func isNumbered(_ title: String) -> Bool {
        let oneLine = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return name(fromTitle: oneLine) != oneLine || oneLine.wholeMatch(of: #/\d+\.?|(?i:[ivxl]+)\.?/#) != nil
    }

    private static func isBookTitle(_ title: String, _ bookTitle: String?) -> Bool {
        guard let bookTitle else { return false }
        let book = plain(bookTitle)
        return !book.isEmpty && plain(title) == book
    }

    /// "Chapter 2. The Curse", "CHAPTER II: The Curse" and "II. The Curse" all give "The Curse".
    /// "CHAPTER 2" gives "". A title with no number in front stays as it is.
    static func name(fromTitle title: String) -> String {
        let oneLine = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // "Chapter" and a number, with or without a mark after it.
        let withWord = #/^(?i:chapter\s+(?:\d+|[ivxlcdm]+))\b\s*[.:—–-]?\s*/#
        // A number alone needs a mark after it, so "I Remember" keeps its "I".
        // Only real Roman numbers count, so "Mill: The Floss" keeps its "Mill".
        let numberOnly = #/^(?:\d+|(?i:m{0,4}(?:cm|cd|d?c{0,3})(?:xc|xl|l?x{0,3})(?:ix|iv|v?i{0,3})))[.:]\s+/#
        if let match = oneLine.prefixMatch(of: withWord) ?? oneLine.prefixMatch(of: numberOnly) {
            return String(oneLine[match.range.upperBound...])
        }
        return oneLine
    }

    /// Lowercase letters, digits and single spaces only: "A STUDY IN SCARLET." becomes "a study in scarlet".
    private static func plain(_ text: String) -> String {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .joined(separator: " ")
    }
}
