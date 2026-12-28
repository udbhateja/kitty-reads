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
        /// As the book's contents write it. Empty when the book gives none.
        let title: String
        /// Where the chapter starts: its file's index in the book's reading order.
        let startFile: Int
        /// The contents entries inside this chapter's first file, when there are several,
        /// like Chapters I to X of Pride and Prejudice. They are not chapters of their own,
        /// so the AI member goes no further than the reader has read (`ChapterProgress.spot`).
        /// nil for the rest.
        var parts: [Entry]? = nil
        /// Only in `listed`: where the chapter starts, "#fragment" and all.
        var href: String? = nil
        /// Only in `listed`: the chapter's name when the book gives it apart from its title,
        /// like "MARLEY'S GHOST." under "STAVE ONE.".
        var givenName: String? = nil

        /// The title without "Chapter 2." in front, because the number shows on its own.
        /// "Chapter 2. The Curse of the Baskervilles" gives "The Curse of the Baskervilles".
        /// Empty when the title is only a number, like "CHAPTER 2".
        var name: String { givenName ?? BookChapters.name(fromTitle: title) }

        /// The book's own heading, like "CHAPTER VI.", for a chapter with no name (ticket 3.7.1).
        /// Empty when the book gives none.
        var heading: String { BookChapters.heading(fromTitle: title) }
    }

    /// One entry of the book's table of contents.
    nonisolated struct Entry: Codable, Sendable, Equatable {
        let title: String
        /// The file it points to. A "#fragment" at the end is fine.
        let href: String
        /// The entries under it, like the chapters of "VOLUME ONE". nil when it has none.
        var children: [Entry]? = nil
    }

    /// The book's files, each counted as one chapter or with the files after it, as above.
    /// The whole app counts these: saved progress, the AI member, the quiz and the club.
    let chapters: [Chapter]
    /// The chapters as the book itself counts them (ticket 3.7), for the chapter list,
    /// the header and Home: from the book's `ChapterPlan`. nil when it has none yet, or
    /// the plan doesn't fit this book: `listed` is then `chapters`, as before.
    private let listedChapters: [Chapter]?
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

    /// The files `Chapter.startFile` counts in. Readium's reading order must be exactly these,
    /// or a jump by file index lands on the wrong page (PR #6 review).
    var readerFiles: [String] { files }

    /// The files where a chapter starts. The big chapter header shows at their top.
    var startFiles: Set<String> { Set(chapters.map { files[$0.startFile] }) }

    /// The last file of each chapter that has a next one. "Next chapter" shows at their end.
    var endFiles: Set<String> { Set(chapters.dropFirst().map { files[$0.startFile - 1] }) }

    /// - Parameters:
    ///   - readingOrder: the book's files, in reading order, with the "Contents" page.
    ///     The reader then leaves out `hiddenFiles` from it.
    ///   - tableOfContents: the top-level entries, in book order.
    ///   - bookTitle: used to spot the title page when the book has no "Contents" entry.
    ///   - plan: the chapters the list shows, from `ChapterPlanner` or the AI. nil for the files.
    init(readingOrder: [String], tableOfContents: [Entry], bookTitle: String?, plan: ChapterPlan? = nil) {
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
        let contentsHref = contents.map { entries[$0].entry.href }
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
            let inFile = entries.filter { $0.file == file }.map { Entry(title: $0.entry.title, href: $0.entry.href) }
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

        // The chapters the list shows. Each pick must start in one of the book's files.
        var listed: [Chapter]?
        if let plan, !plan.picks.isEmpty {
            let starts = plan.picks.map { files.firstIndex(of: Self.file($0.href)) }
            if starts.allSatisfy({ $0 != nil }) {
                let entries = Self.flattened(tableOfContents)
                listed = zip(plan.picks, starts).enumerated().map { offset, pair in
                    Chapter(number: offset + 1, title: Self.title(of: pair.0.href, in: entries), startFile: pair.1!,
                            href: pair.0.href, givenName: pair.0.name)
                }
            }
        }

        // A listed chapter can start in the "Contents" file after the printed contents: The Age of
        // Innocence nests Book I's chapters under its CONTENTS entry, and Chapter I starts in that
        // file. Then the file stays in the reader. A pick in it before the contents, like the title
        // page, is no chapter: it is left out, so the printed contents, with every chapter's name,
        // stays hidden (PR #6 review). The contents entries are in book order, so they tell which
        // comes first; a pick that isn't one of them counts as a chapter.
        if let hidden = contentsFile, let all = listed, all.contains(where: { $0.startFile == hidden }) {
            let order = Self.flattened(tableOfContents).map(\.href)
            let contentsAt = contentsHref.flatMap { order.firstIndex(of: $0) } ?? -1
            let storyInIt = all.contains { $0.startFile == hidden && (order.firstIndex(of: $0.href ?? "") ?? .max) > contentsAt }
            if storyInIt {
                contentsFile = nil
            } else {
                let kept = all.filter { $0.startFile != hidden }
                listed = kept.isEmpty ? nil : kept.enumerated().map { offset, chapter in
                    Chapter(number: offset + 1, title: chapter.title, startFile: chapter.startFile,
                            href: chapter.href, givenName: chapter.givenName)
                }
            }
        }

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
            self.listedChapters = listed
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
        self.listedChapters = listed?.map {
            Chapter(number: $0.number, title: $0.title, startFile: shown($0.startFile),
                    href: $0.href, givenName: $0.givenName)
        }
        self.endFile = shown(end)
    }

    // MARK: A PDF's chapters (ticket 2.3.3)

    /// A PDF's chapters, from its pages. Each page counts as one of the book's files,
    /// named by `PDFChapters.pageHref(_:)`, so every rule here works for a PDF too:
    /// which chapter a page is in, how far into it, and the pages before Chapter 1,
    /// which count as Chapter 1 in the reader but are never story for the AI member.
    /// - Parameters:
    ///   - pageCount: how many pages the PDF has.
    ///   - starts: each chapter's title and first page, counted from 1, in page order.
    ///     A start before page 1 or after the last page is left out.
    init(pageCount: Int, starts: [(title: String, page: Int)]) {
        let pages = max(pageCount, 0)
        var chapters: [Chapter] = []
        for start in starts where start.page >= 1 && start.page <= pages && start.page - 1 > (chapters.last?.startFile ?? -1) {
            chapters.append(Chapter(number: chapters.count + 1, title: start.title, startFile: start.page - 1))
        }
        if chapters.isEmpty, pages > 0 {
            chapters = [Chapter(number: 1, title: "", startFile: 0)]
        }
        self.chapters = chapters
        listedChapters = nil
        hiddenFiles = []
        firstChapterHref = nil
        files = (0..<pages).map { PDFChapters.pageHref($0 + 1) }
        endFile = pages
    }

    // MARK: The book's own chapters (ticket 3.7)

    /// The chapters as the book itself counts them, Chapter 1 first: the chapter list,
    /// the header and Home show these. Several can start in one file, like Chapters I to X
    /// of Pride and Prejudice, and one can start in the middle of `chapters`' chapter.
    /// Each has its `href`, and `startFile` is its file.
    ///
    /// Where the book's contents don't show its chapters clearly, these are `chapters`.
    var listed: [Chapter] {
        if let listedChapters { return listedChapters }
        return chapters.map {
            var chapter = $0
            chapter.parts = nil
            chapter.href = $0.number == 1 ? firstChapterHref ?? files[$0.startFile] : files[$0.startFile]
            return chapter
        }
    }

    /// Where the listed chapters that start in a file begin: each one's "#fragment" without
    /// the "#", or "" for the top of the file. Empty for a file where none starts.
    func listedStarts(in href: String) -> [String] {
        guard let index = files.firstIndex(of: Self.file(href)) else { return [] }
        return listed.filter { $0.startFile == index }.map { chapter in
            let link = chapter.href ?? ""
            return link.firstIndex(of: "#").map { String(link[link.index(after: $0)...]) } ?? ""
        }
    }

    /// The listed chapter at a place: the last one that starts before it.
    /// The cover and title page count as Chapter 1.
    /// - Parameters:
    ///   - href: the file the place is in. A "#fragment" at the end is fine.
    ///   - passed: how many of the listed chapters that start in this file (`listedStarts`)
    ///     start above the place. nil when not known: then the first one in the file.
    /// - Returns: nil when the file is not part of the book.
    func listedChapter(at href: String, passed: Int?) -> Int? {
        guard let index = files.firstIndex(of: Self.file(href)) else { return nil }
        let before = listed.count { $0.startFile < index }
        let here = listed.count { $0.startFile == index }
        let passed = min(max(passed ?? min(here, 1), 0), here)
        return max(before + passed, 1)
    }

    /// How many listed chapters start in files before this one. nil when the file is not
    /// part of the book.
    func listedBefore(_ href: String) -> Int? {
        guard let index = files.firstIndex(of: Self.file(href)) else { return nil }
        return listed.count { $0.startFile < index }
    }

    /// The `chapters` chapter that listed chapter `number` starts in.
    func chapter(ofListed number: Int) -> Int {
        let all = listed
        guard !all.isEmpty else { return 1 }
        let start = all[min(max(number, 1), all.count) - 1].startFile
        return chapters.last(where: { $0.startFile <= start })?.number ?? 1
    }

    /// The listed chapters up to the start of `chapters` chapter `number`: those that start
    /// before its file, and the first one in its file. Reaching that chapter reaches these.
    func listedReached(byChapter number: Int) -> Int {
        guard (1...max(count, 1)).contains(number), count > 0 else { return 0 }
        let start = chapters[number - 1].startFile
        let all = listed
        return all.count { $0.startFile < start } + (all.contains { $0.startFile == start } ? 1 : 0)
    }

    /// The last listed chapter inside `chapters` chapters 1 to `number`, or 0 for none.
    /// The quiz on those chapters covers these.
    func lastListed(throughChapter number: Int) -> Int {
        guard number >= 1 else { return 0 }
        guard number < count else { return listed.count }
        let next = chapters[number].startFile
        return listed.count { $0.startFile < next }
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

    /// The title of the contents entry a listed chapter starts at. "PART I" and "CHAPTER I"
    /// can point to the same place: the one that names no chapter is the chapter's own.
    private static func title(of href: String, in entries: [Entry]) -> String {
        let titles = entries.filter { $0.href == href }.map(\.title)
        return titles.first { name(fromTitle: heading(fromTitle: $0)).isEmpty } ?? titles.first ?? ""
    }

    /// The title on one line, without a picture caption in front: Pride and Prejudice's
    /// "A note for Miss Bennet. CHAPTER VII." gives "CHAPTER VII.". The rest stays as the
    /// book writes it, also "CHAPTERXXVII.".
    static func heading(fromTitle title: String) -> String {
        let oneLine = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let atEnd = #/\b(?i:chapter)\s*(?:\d+|(?i:[ivxlc]+))\.?$/#
        guard let match = oneLine.firstMatch(of: atEnd) else { return oneLine }
        return String(oneLine[match.range.lowerBound...])
    }

    /// Every contents entry with the ones under it, in book order.
    private static func flattened(_ entries: [Entry]) -> [Entry] {
        entries.flatMap { [$0] + flattened($0.children ?? []) }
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

    /// "Chapter I.", "II. The Curse", just "IV", or "STAVE ONE.": the title of a numbered chapter.
    private static func isNumbered(_ title: String) -> Bool {
        let oneLine = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return name(fromTitle: oneLine) != oneLine || oneLine.wholeMatch(of: #/\d+\.?|(?i:[ivxl]+)\.?/#) != nil
            || matches(oneLine, "^(chapter|stave)\\s+(\(cardinal))\\b")
    }

    private static let cardinal = "one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|"
        + "thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty"

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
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
        // "Chapter i. — The introduction" keeps no dash either.
        let withWord = #/^(?i:chapter\s+(?:\d+|[ivxlcdm]+))\b\s*[.:—–-]?\s*(?:[—–-]\s*)?/#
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
