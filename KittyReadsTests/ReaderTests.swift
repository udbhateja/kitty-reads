import Foundation
import Testing
@testable import KittyReads

// MARK: - What counts as a chapter

/// The reading order and table of contents of The Hound of the Baskervilles
/// (Gutenberg 2852), as in the real EPUB (25 Dec 2026), with shorter file names.
private nonisolated enum Hound {
    static func file(_ number: Int) -> String { "OEBPS/2852-h-\(number).htm.xhtml" }

    static let readingOrder = ["OEBPS/wrap0000.xhtml"] + (0...18).map(file)

    static let chapterTitles = [
        "Chapter 1. Mr. Sherlock Holmes", "Chapter 2. The Curse of the Baskervilles",
        "Chapter 3. The Problem", "Chapter 4. Sir Henry Baskerville", "Chapter 5. Three Broken Threads",
        "Chapter 6. Baskerville Hall", "Chapter 7. The Stapletons of Merripit House",
        "Chapter 8. First Report of Dr. Watson", "Chapter 9. The Light upon the Moor [Second Report of Dr. Watson]",
        "Chapter 10. Extract from the Diary of Dr. Watson", "Chapter 11. The Man on the Tor",
        "Chapter 12. Death on the Moor", "Chapter 13. Fixing the Nets",
        "Chapter 14. The Hound of the Baskervilles", "Chapter 15. A Retrospection",
    ]

    static let contents: [BookChapters.Entry] =
        [
            .init(title: "THE HOUND OF THE BASKERVILLES", href: file(0) + "#pgepubid00000"),
            .init(title: "Another Adventure of Sherlock Holmes", href: file(0) + "#pgepubid00001"),
            .init(title: "Contents", href: file(2) + "#pgepubid00002"),
        ]
        + chapterTitles.enumerated().map { index, title in
            .init(title: title, href: file(index + 3) + "#pgepubid000\(index + 3)")
        }
        + [.init(title: "THE FULL PROJECT GUTENBERG™ LICENSE", href: file(18) + "#pg-footer-heading")]

    static let chapters = BookChapters(readingOrder: readingOrder, tableOfContents: contents, bookTitle: "The Hound of the Baskervilles")
}

struct BookChaptersTests {
    @Test func houndHasItsFifteenChapters() {
        #expect(Hound.chapters.count == 15)
        #expect(Hound.chapters.chapters.map(\.title) == Hound.chapterTitles)
        #expect(Hound.chapters.chapters.map(\.number) == Array(1...15))
        #expect(Hound.chapters.firstChapterHref == nil)
    }

    @Test(arguments: [
        ("OEBPS/wrap0000.xhtml", 1), // cover
        (Hound.file(0), 1), // title page
        (Hound.file(1), 1), // the letter before the contents
        (Hound.file(2), nil), // contents: the reader leaves it out
        (Hound.file(3), 1),
        (Hound.file(4), 2),
        (Hound.file(4) + "#pgepubid00004", 2),
        (Hound.file(17), 15),
        (Hound.file(18), 15), // license
    ])
    func placeIsInTheRightChapter(href: String, chapter: Int?) {
        #expect(Hound.chapters.chapter(at: href) == chapter)
    }

    @Test func fileNotInTheBookHasNoChapter() {
        #expect(Hound.chapters.chapter(at: "OEBPS/other.xhtml") == nil)
    }

    /// A Study in Scarlet (244): a flat contents list where "PART I." and
    /// "PART II." start in the same file as a chapter.
    @Test func entriesInOneFileAreOneChapter() {
        func file(_ number: Int) -> String { "244-h-\(number).htm.xhtml" }
        let chapters = BookChapters(
            readingOrder: ["wrap0000.xhtml"] + (0...17).map(file),
            tableOfContents: [
                .init(title: "A STUDY IN SCARLET", href: file(0) + "#a"),
                .init(title: "CONTENTS", href: file(1) + "#b"),
                .init(title: "A STUDY IN SCARLET.", href: file(2) + "#c"),
                .init(title: "PART I.", href: file(2) + "#d"),
            ]
            + (3...9).map { .init(title: "CHAPTER \($0 - 2)", href: file($0)) }
            + [
                .init(title: "PART II. The Country of the Saints.", href: file(10) + "#e"),
                .init(title: "CHAPTER I. ON THE GREAT ALKALI PLAIN.", href: file(10) + "#f"),
            ]
            + (11...16).map { .init(title: "CHAPTER \($0 - 9)", href: file($0)) }
            + [.init(title: "THE FULL PROJECT GUTENBERG™ LICENSE", href: file(17) + "#pg-footer-heading")],
            bookTitle: "A Study in Scarlet"
        )
        #expect(chapters.count == 15)
        #expect(chapters.chapters[0].title == "A STUDY IN SCARLET.")
        #expect(chapters.chapter(at: file(10)) == 9)
        #expect(chapters.chapters[8].title == "PART II. The Country of the Saints.")
        #expect(chapters.chapter(at: file(16)) == 15)
    }

    /// The Adventures of Sherlock Holmes (1661): title and contents share the first file.
    @Test func titleAndContentsInOneFile() {
        let chapters = BookChapters(
            readingOrder: ["wrap.xhtml", "h-0.xhtml", "h-1.xhtml", "h-2.xhtml", "h-3.xhtml"],
            tableOfContents: [
                .init(title: "The Adventures of Sherlock Holmes", href: "h-0.xhtml#a"),
                .init(title: "Contents", href: "h-0.xhtml#b"),
                .init(title: "I. A SCANDAL IN BOHEMIA", href: "h-1.xhtml#c"),
                .init(title: "II. THE RED-HEADED LEAGUE", href: "h-2.xhtml#d"),
                .init(title: "THE FULL PROJECT GUTENBERG™ LICENSE", href: "h-3.xhtml#pg-footer-heading"),
            ],
            bookTitle: "The Adventures of Sherlock Holmes"
        )
        #expect(chapters.chapters.map(\.title) == ["I. A SCANDAL IN BOHEMIA", "II. THE RED-HEADED LEAGUE"])
        #expect(chapters.chapter(at: "h-0.xhtml") == nil) // left out, it has the contents
        #expect(chapters.chapter(at: "h-2.xhtml") == 2)
    }

    @Test func titlePageWithoutContentsIsLeftOut() {
        let chapters = BookChapters(
            readingOrder: ["title.xhtml", "one.xhtml", "two.xhtml"],
            tableOfContents: [
                .init(title: "MY BOOK.", href: "title.xhtml"),
                .init(title: "One", href: "one.xhtml"),
                .init(title: "Two", href: "two.xhtml"),
            ],
            bookTitle: "My Book"
        )
        #expect(chapters.chapters.map(\.title) == ["One", "Two"])
    }

    /// Pride and Prejudice (1342): ten chapters in each file, and the title page,
    /// the preface and Chapters I to X all in the first one. There is no "Contents" entry.
    @Test func numberedChaptersInTheTitlePagesFileAreNotLeftOut() {
        let chapters = BookChapters(
            readingOrder: ["wrap.xhtml", "h-0.xhtml", "h-1.xhtml", "h-2.xhtml"],
            tableOfContents: [
                .init(title: "PRIDE. and PREJUDICE", href: "h-0.xhtml#title"),
                .init(title: "Chapter I.", href: "h-0.xhtml#c1"),
                .init(title: "I hope Mr. Bingley will like it. CHAPTER II.", href: "h-0.xhtml#c2"),
                .init(title: "CHAPTER XI.", href: "h-1.xhtml#c11"),
                .init(title: "THE FULL PROJECT GUTENBERG™ LICENSE", href: "h-2.xhtml#pg-footer-heading"),
            ],
            bookTitle: "Pride and Prejudice"
        )
        #expect(chapters.chapters.map(\.title) == ["Chapter I.", "CHAPTER XI."])
        #expect(chapters.chapter(at: "h-0.xhtml") == 1)
        #expect(chapters.chapter(at: "h-1.xhtml") == 2)
        #expect(chapters.firstChapterHref == "h-0.xhtml#c1")
    }

    /// "Contents" in the same file as the first chapters: the file stays in the reader.
    @Test func numberedChaptersInTheContentsFileAreNotLeftOut() {
        let chapters = BookChapters(
            readingOrder: ["h-0.xhtml", "h-1.xhtml"],
            tableOfContents: [
                .init(title: "Contents", href: "h-0.xhtml#contents"),
                .init(title: "I.", href: "h-0.xhtml#c1"),
                .init(title: "II.", href: "h-1.xhtml#c2"),
            ],
            bookTitle: "A Book"
        )
        #expect(chapters.chapters.map(\.title) == ["I.", "II."])
        #expect(chapters.hiddenFiles.isEmpty)
        #expect(chapters.firstChapterHref == "h-0.xhtml#c1")
    }

    @Test func knowsTheFilesThatHoldSeveralChapters() {
        let chapters = BookChapters(
            readingOrder: ["h-0.xhtml", "h-0b.xhtml", "h-1.xhtml"],
            tableOfContents: [
                .init(title: "I.", href: "h-0.xhtml#c1"),
                .init(title: "II.", href: "h-0.xhtml#c2"),
                .init(title: "III.", href: "h-1.xhtml#c3"),
            ],
            bookTitle: nil
        )
        #expect(chapters.sharedFile(at: "h-0.xhtml") == 0)
        // The next file carries the same chapter on.
        #expect(chapters.sharedFile(at: "h-0b.xhtml#more") == 1)
        // A chapter with a file to itself.
        #expect(chapters.sharedFile(at: "h-1.xhtml") == nil)
    }

    @Test func noContentsMeansOneChapterPerFile() {
        let chapters = BookChapters(readingOrder: ["a.xhtml", "b.xhtml", "c.xhtml"], tableOfContents: [], bookTitle: nil)
        #expect(chapters.count == 3)
        #expect(chapters.chapter(at: "c.xhtml") == 3)
    }

    @Test func entryPointingBackIsSkipped() {
        let chapters = BookChapters(
            readingOrder: ["a.xhtml", "b.xhtml", "c.xhtml"],
            tableOfContents: [
                .init(title: "A", href: "a.xhtml"),
                .init(title: "C", href: "c.xhtml"),
                .init(title: "B", href: "b.xhtml"),
            ],
            bookTitle: nil
        )
        #expect(chapters.chapters.map(\.title) == ["A", "C"])
        #expect(chapters.chapter(at: "b.xhtml") == 1)
    }
}

// MARK: - Reader: save your place, know your chapter

/// A book with a cover, title page, contents and three chapters (see `FakeBookOpener`).
private func place(_ file: String, _ progression: Double = 0.5) -> ReadingPlace {
    ReadingPlace(href: file, locator: #"{"href":"\#(file)","type":"application/xhtml+xml","locations":{"progression":\#(progression)}}"#)
}

/// Fails the first time, then opens. Like a "Try again" that works.
@MainActor
private final class FailsOnceOpener: BookOpener {
    private var failed = false

    func open(_ file: URL) async throws -> OpenedBook {
        if !failed {
            failed = true
            throw FakeBookOpener.Failed()
        }
        return try await FakeBookOpener().open(file)
    }
}

/// Chapters I and II in one file, III in the next, like Pride and Prejudice.
@MainActor
private struct SharedFileOpener: BookOpener {
    func open(_ file: URL) async throws -> OpenedBook {
        let chapters = BookChapters(
            readingOrder: ["h-0.xhtml", "h-1.xhtml"],
            tableOfContents: [
                .init(title: "I.", href: "h-0.xhtml#c1"),
                .init(title: "II.", href: "h-0.xhtml#c2"),
                .init(title: "III.", href: "h-1.xhtml#c3"),
            ],
            bookTitle: nil
        )
        return OpenedBook(chapters: chapters, publication: nil)
    }
}

@MainActor
struct ReaderModelTests {
    private let folder = URL.temporaryDirectory
        .appending(path: "ReaderTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    /// A new model with new stores on the same folder, like the app after a restart.
    private func model(
        book: ReaderBook = FakeBookOpener.sampleBook,
        opener: any BookOpener = FakeBookOpener()
    ) -> ReaderModel {
        ReaderModel(
            book: book,
            opener: opener,
            places: ReadingPlaceStore(folder: folder),
            chapterStore: ChapterProgressStore(folder: folder)
        )
    }

    private func startPlace(of model: ReaderModel) -> ReadingPlace? {
        guard case .reading(_, let start) = model.phase else { return nil }
        return start
    }

    private func isReading(_ model: ReaderModel) -> Bool {
        if case .reading = model.phase { return true }
        return false
    }

    @Test func opensAtTheBeginningTheFirstTime() async {
        let reader = model()
        #expect(!isReading(reader))
        await reader.open()
        #expect(isReading(reader))
        #expect(startPlace(of: reader) == nil)
        #expect(reader.currentChapter == 1)
        #expect(reader.reachedChapter == 1)
    }

    @Test func aLinkToALaterChapterAsksBeforeItUnlocks() async {
        let reader = model()
        await reader.open()
        reader.moved(to: place("ch1.xhtml", 0.1))

        #expect(!reader.followsLink(to: "ch3.xhtml#note", ahead: 0))
        #expect(reader.linkOffer == LinkOffer(href: "ch3.xhtml#note", chapter: 3))
        #expect(reader.reachedChapter == 1)
        #expect(reader.jump == nil)

        reader.stayOnPage()
        #expect(reader.linkOffer == nil)
        #expect(reader.reachedChapter == 1)

        _ = reader.followsLink(to: "ch3.xhtml#note", ahead: 0)
        reader.goThroughLink()
        #expect(reader.linkOffer == nil)
        #expect(reader.reachedChapter == 3)
        #expect(reader.jump?.link == "ch3.xhtml#note")
    }

    @Test func aLinkBackOrAlreadyReachedNeverAsks() async {
        let reader = model()
        await reader.open()
        reader.go(toChapter: 3)
        reader.moved(to: place("ch2.xhtml", 0.1))

        #expect(reader.followsLink(to: "ch1.xhtml#start", ahead: nil))
        #expect(reader.followsLink(to: "ch3.xhtml", ahead: 0))
        #expect(reader.linkOffer == nil)
    }

    @Test func aLinkFurtherOnInAFileWithSeveralChaptersAsks() async {
        let reader = model(opener: SharedFileOpener())
        await reader.open()
        reader.moved(to: place("h-0.xhtml", 0.1))
        reader.read(paragraph: 20, startingWith: ["twentieth"], in: "h-0.xhtml")

        // On screen or behind, and already read: no message.
        #expect(reader.followsLink(to: "h-0.xhtml#c1", ahead: nil))
        #expect(reader.followsLink(to: "h-0.xhtml#c1", ahead: 12))
        #expect(reader.linkOffer == nil)

        #expect(!reader.followsLink(to: "h-0.xhtml#c2", ahead: 45))
        #expect(reader.linkOffer == LinkOffer(href: "h-0.xhtml#c2", chapter: 1))

        reader.goThroughLink()
        #expect(reader.jump?.link == "h-0.xhtml#c2")
    }

    @Test func aFlickIntoAReachedChapterTurnsFromAnywhere() async {
        let reader = model()
        await reader.open()
        reader.go(toChapter: 3)
        reader.moved(to: place("ch1.xhtml", 0.5))

        // Reached up to 3, back on 1: on and back, from anywhere. Chapter 3 isn't finished.
        #expect(reader.turnsFreely(to: "ch2.xhtml"))
        #expect(reader.turnsFreely(to: "ch3.xhtml"))
        #expect(reader.turnsFreely(to: "title.xhtml"))
        // The license counts as the last chapter. Pages left out, or not in the book, only at the edge.
        #expect(reader.turnsFreely(to: "license.xhtml"))
        #expect(!reader.turnsFreely(to: "contents.xhtml"))
        #expect(!reader.turnsFreely(to: "somewhere-else.xhtml"))
    }

    /// Bug B1: a flick mid-chapter towards a chapter not reached must not unlock it.
    @Test func aFlickIntoAChapterNotReachedTurnsOnlyAtTheEnd() async {
        let reader = model()
        await reader.open()
        reader.moved(to: place("ch1.xhtml", 0.5))

        #expect(!reader.turnsFreely(to: "ch2.xhtml"))
        #expect(!reader.turnsFreely(to: "ch3.xhtml"))
        #expect(reader.reachedChapter == 1)

        reader.go(toChapter: 2)
        #expect(reader.turnsFreely(to: "ch2.xhtml"))
        #expect(!reader.turnsFreely(to: "ch3.xhtml"))
    }

    @Test func aFlickCountsFilesInABookWithSeveralChaptersInAFile() async {
        let reader = model(opener: SharedFileOpener())
        await reader.open()
        reader.moved(to: place("h-0.xhtml", 0.2))
        // h-1 is the next file, and the next chapter: not reached.
        #expect(!reader.turnsFreely(to: "h-1.xhtml"))

        reader.moved(to: place("h-1.xhtml", 0.1))
        reader.moved(to: place("h-0.xhtml", 0.5))
        #expect(reader.turnsFreely(to: "h-1.xhtml"))
        #expect(reader.turnsFreely(to: "h-0.xhtml"))
    }

    @Test func aLaterFileOfAReachedChapterTurnsFreelyOnlyAsFarAsRead() async {
        // Chapter 1 has I and II in h-0, and goes on in h-0b, which has no entry of its own.
        struct Opener: BookOpener {
            func open(_ file: URL) async throws -> OpenedBook {
                OpenedBook(chapters: BookChapters(
                    readingOrder: ["h-0.xhtml", "h-0b.xhtml", "h-1.xhtml"],
                    tableOfContents: [
                        .init(title: "I.", href: "h-0.xhtml#c1"),
                        .init(title: "II.", href: "h-0.xhtml#c2"),
                        .init(title: "III.", href: "h-1.xhtml#c3"),
                    ],
                    bookTitle: nil
                ), publication: nil)
            }
        }
        let reader = model(opener: Opener())
        await reader.open()
        reader.moved(to: place("h-0.xhtml", 0.3))
        reader.read(paragraph: 12, startingWith: ["twelfth"], in: "h-0.xhtml")
        #expect(!reader.turnsFreely(to: "h-0b.xhtml"))

        reader.read(paragraph: 4, startingWith: ["fourth"], in: "h-0b.xhtml")
        #expect(reader.turnsFreely(to: "h-0b.xhtml"))
        #expect(!reader.turnsFreely(to: "h-1.xhtml"))
    }

    @Test func nextChapterOpensAtAChaptersEndWithNoMessage() async {
        let reader = model()
        await reader.open()
        reader.moved(to: place("ch1.xhtml", 0.9))
        #expect(reader.nextChapter == 2)

        reader.goToNextChapter()
        #expect(reader.reachedChapter == 2)
        #expect(reader.jump?.chapter == 2)
        #expect(reader.linkOffer == nil)

        // A second tap before the new page shows goes nowhere.
        #expect(reader.nextChapter == nil)
        reader.goToNextChapter()
        #expect(reader.reachedChapter == 2)
    }

    /// 10.5: on the cover, Chapter 1 is the current row, but tapping it must open the story.
    @Test func theCoverAndTitlePageAreBeforeChapterOne() async {
        let reader = model()
        await reader.open()
        #expect(!reader.isBeforeChapterOne) // No page shown yet.
        for front in ["cover.xhtml", "title.xhtml"] {
            reader.moved(to: place(front, 0.5))
            #expect(reader.currentChapter == 1)
            #expect(reader.isBeforeChapterOne, "\(front) is before the story")
        }
        reader.go(toChapter: 1)
        let chapters = FakeBookOpener.sampleChapters
        #expect(reader.jump?.chapter == 1)
        #expect(reader.jump?.file == chapters.chapters[0].startFile)
        #expect(reader.jump?.link == nil)

        reader.moved(to: place("ch1.xhtml", 0))
        #expect(!reader.isBeforeChapterOne)
        reader.moved(to: place("ch2.xhtml", 0))
        #expect(!reader.isBeforeChapterOne)
    }

    /// Pride and Prejudice starts Chapter 1 in the title page's file, so the jump goes to its link.
    @Test func chapterOneInTheTitlePagesFileOpensAtItsLink() async {
        let chapters = BookChapters(
            readingOrder: ["wrap.xhtml", "h-0.xhtml", "h-1.xhtml", "h-2.xhtml"],
            tableOfContents: [
                .init(title: "PRIDE. and PREJUDICE", href: "h-0.xhtml#title"),
                .init(title: "Chapter I.", href: "h-0.xhtml#c1"),
                .init(title: "CHAPTER XI.", href: "h-1.xhtml#c11"),
                .init(title: "THE FULL PROJECT GUTENBERG™ LICENSE", href: "h-2.xhtml#pg-footer-heading"),
            ],
            bookTitle: "Pride and Prejudice"
        )
        let reader = model(opener: FakeBookOpener(chapters: chapters))
        await reader.open()
        reader.moved(to: place("wrap.xhtml", 0))
        #expect(reader.isBeforeChapterOne)
        reader.go(toChapter: 1)
        #expect(reader.jump?.link == "h-0.xhtml#c1")
        // Other chapters open at their file's top.
        reader.go(toChapter: 2)
        #expect(reader.jump?.link == nil)
    }

    @Test func theLastChapterHasNoNextOne() async {
        let reader = model()
        await reader.open()
        reader.go(toChapter: 3)
        reader.moved(to: place("ch3.xhtml", 0.9))
        #expect(reader.nextChapter == nil)
    }

    @Test func aLinkOutsideTheBookDoesNothing() async {
        let reader = model()
        await reader.open()
        #expect(!reader.followsLink(to: "elsewhere.xhtml", ahead: 0))
        #expect(reader.linkOffer == nil)
    }

    @Test func opensOnTheSamePageAfterTheAppCloses() async {
        let first = model()
        await first.open()
        first.moved(to: place("ch1.xhtml", 0.3))
        first.moved(to: place("ch2.xhtml", 0.42))
        await first.saved()

        let afterRestart = model()
        await afterRestart.open()
        #expect(startPlace(of: afterRestart) == place("ch2.xhtml", 0.42))
        #expect(afterRestart.currentChapter == 2)
        #expect(afterRestart.reachedChapter == 2)
    }

    @Test func knowsTheChapterAsYouRead() async {
        let reader = model()
        await reader.open()

        reader.moved(to: place("title.xhtml"))
        #expect(reader.currentChapter == 1)

        reader.moved(to: place("ch3.xhtml"))
        #expect(reader.currentChapter == 3)
        #expect(reader.reachedChapter == 3)

        // Going back lowers the open chapter, never the reached one.
        reader.moved(to: place("ch2.xhtml"))
        #expect(reader.currentChapter == 2)
        #expect(reader.reachedChapter == 3)

        // The license after the last chapter is still the last chapter.
        reader.moved(to: place("license.xhtml"))
        #expect(reader.currentChapter == 3)
    }

    @Test func reachedChapterIsSavedForTheWholeApp() async throws {
        let reader = model()
        await reader.open()
        reader.moved(to: place("ch3.xhtml"))
        reader.moved(to: place("ch1.xhtml"))
        await reader.saved()

        // The AI member, quiz and club read it from the store, without the reader.
        let saved = try await ChapterProgressStore(folder: folder).progress(for: FakeBookOpener.sampleBook.id)
        #expect(saved == ChapterProgress(reached: 3, open: 1, listedOpen: 1, listedReached: 3))
    }

    @Test func remembersHowFarIntoASharedFileYouHaveRead() async {
        let first = model(opener: SharedFileOpener())
        await first.open()
        first.moved(to: place("h-0.xhtml", 0.1))
        #expect(first.reachedSpot == nil)
        first.read(paragraph: 7, startingWith: ["seventh", "sixth"], in: "h-0.xhtml")
        await first.saved()

        let afterRestart = model(opener: SharedFileOpener())
        await afterRestart.open()
        #expect(afterRestart.reachedSpot == ["seventh", "sixth"])

        // The next file is a new chapter, with one chapter in it.
        afterRestart.moved(to: place("h-1.xhtml"))
        afterRestart.read(paragraph: 2, startingWith: ["second"], in: "h-1.xhtml")
        #expect(afterRestart.reachedSpot == nil)
    }

    @Test func fileNotInTheBookKeepsTheChapter() async {
        let reader = model()
        await reader.open()
        reader.moved(to: place("ch2.xhtml"))
        reader.moved(to: place("somewhere-else.xhtml"))
        #expect(reader.currentChapter == 2)
    }

    @Test func movingBeforeTheBookOpensDoesNothing() async {
        let reader = model()
        reader.moved(to: place("ch3.xhtml"))
        await reader.saved()
        #expect(reader.reachedChapter == 1)

        await reader.open()
        #expect(startPlace(of: reader) == nil)
    }

    @Test func twoBooksKeepTheirOwnPlace() async {
        let hound = model()
        await hound.open()
        hound.moved(to: place("ch2.xhtml"))
        await hound.saved()

        let other = ReaderBook(id: "gutenberg-244", title: "A Study in Scarlet", file: FakeBookOpener.sampleBook.file)
        let scarlet = model(book: other)
        await scarlet.open()
        #expect(startPlace(of: scarlet) == nil)
        #expect(scarlet.currentChapter == 1)
    }

    @Test func brokenSavedPlaceOpensAtTheBeginning() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: folder.appending(path: "place-gutenberg-2852.json"))

        let reader = model()
        await reader.open()
        #expect(isReading(reader))
        #expect(startPlace(of: reader) == nil)
    }

    @Test func bookThatDoesNotOpenShowsFailed() async {
        let reader = model(opener: FakeBookOpener(fails: true))
        await reader.open()
        guard case .failed = reader.phase else {
            Issue.record("Expected failed, got \(reader.phase)")
            return
        }
    }

    @Test func tryAgainOpensTheBook() async {
        let reader = model(opener: FailsOnceOpener())
        await reader.open()
        #expect(!isReading(reader))
        await reader.open()
        #expect(isReading(reader))
    }
}

// MARK: - Stores

struct ReadingPlaceStoreTests {
    private let folder = URL.temporaryDirectory
        .appending(path: "PlaceTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    @Test func savesAndLoads() async throws {
        let store = ReadingPlaceStore(folder: folder)
        #expect(try await store.place(for: "gutenberg-1") == nil)

        try await store.save(place("ch1.xhtml", 0.25), for: "gutenberg-1")
        #expect(try await ReadingPlaceStore(folder: folder).place(for: "gutenberg-1") == place("ch1.xhtml", 0.25))

        try await store.remove(for: "gutenberg-1")
        #expect(try await store.place(for: "gutenberg-1") == nil)
    }

    @Test func oddIDsStayInTheFolder() async throws {
        let store = ReadingPlaceStore(folder: folder)
        try await store.save(place("a.xhtml"), for: "../outside")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
        #expect(files.count == 1)
        #expect(try await store.place(for: "../outside") == place("a.xhtml"))
    }
}

/// `ChapterProgress` and its store came with the 3.2 prep work; 3.1 is the first code to use them.
struct ChapterProgressTests {
    @Test func theSpotOnlyMovesOnInTheReachedChapter() throws {
        func spot(_ order: Int) -> ChapterProgress.Spot { .init(order: order, starts: ["p\(order)"]) }
        var progress = ChapterProgress(reached: 2, open: 2)

        progress.read(to: spot(5), in: 1)
        #expect(progress.spot == nil)
        progress.read(to: spot(5), in: 2)
        progress.read(to: spot(3), in: 2)
        progress.go(to: 1)
        #expect(progress.spot == spot(5))
        progress.go(to: 3)
        #expect(progress.spot == nil)

        // A file saved before spots has none.
        let old = try JSONDecoder().decode(ChapterProgress.self, from: Data(#"{"reached":2,"open":2}"#.utf8))
        #expect(old.spot == nil)
    }

    @Test func newBookStartsOnChapterOne() {
        let progress = ChapterProgress()
        #expect(progress.reached == 1)
        #expect(progress.open == 1)
    }

    @Test func goingAheadRaisesReached() {
        var progress = ChapterProgress()
        let raised = progress.go(to: 4)
        #expect(raised)
        #expect(progress.reached == 4)
        #expect(progress.open == 4)
    }

    @Test func goingBackKeepsReached() {
        var progress = ChapterProgress(reached: 4, open: 4)
        let raised = progress.go(to: 2)
        #expect(!raised)
        #expect(progress.reached == 4)
        #expect(progress.open == 2)
    }

    @Test func chapterZeroIsIgnored() {
        var progress = ChapterProgress(reached: 3, open: 2)
        let raised = progress.go(to: 0)
        #expect(!raised)
        #expect(progress == ChapterProgress(reached: 3, open: 2))
    }

    @Test func chapterStates() {
        let progress = ChapterProgress(reached: 3, open: 2)
        #expect(progress.state(of: 1) == .read)
        #expect(progress.state(of: 2) == .current)
        #expect(progress.state(of: 3) == .read)
        #expect(progress.state(of: 4) == .later)
    }

    @Test func brokenSavedValuesAreFixed() throws {
        let progress = try JSONDecoder().decode(ChapterProgress.self, from: Data(#"{"reached":0,"open":5}"#.utf8))
        #expect(progress == ChapterProgress(reached: 5, open: 5))
    }

    @Test func storeSavesAndLoads() async throws {
        let folder = URL.temporaryDirectory.appending(path: "ProgressTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let store = ChapterProgressStore(folder: folder)
        #expect(try await store.progress(for: "gutenberg-1") == nil)

        try await store.save(ChapterProgress(reached: 5, open: 3), for: "gutenberg-1")
        #expect(try await ChapterProgressStore(folder: folder).progress(for: "gutenberg-1") == ChapterProgress(reached: 5, open: 3))

        try await store.remove(for: "gutenberg-1")
        #expect(try await store.progress(for: "gutenberg-1") == nil)
    }
}
