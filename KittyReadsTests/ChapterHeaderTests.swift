import Foundation
import ReadiumShared
import Testing
@testable import KittyReads

// Ticket 3.2: chapter header, progress and the chapter list.

// MARK: - Chapter names

@MainActor
struct ChapterNameTests {
    @Test(arguments: [
        ("Chapter 2. The Curse of the Baskervilles", "The Curse of the Baskervilles"),
        ("CHAPTER II: The Problem", "The Problem"),
        ("Chapter 1 — Mr.  Sherlock\nHolmes", "Mr. Sherlock Holmes"),
        ("chapter xiv - Fixing the Nets", "Fixing the Nets"),
        ("II. The Curse", "The Curse"),
        ("12: Death on the Moor", "Death on the Moor"),
        ("CHAPTER 2", ""),
        ("I Remember", "I Remember"), // "I" with no mark after it is a word
        ("Mill: The Floss", "Mill: The Floss"), // not a Roman number
        ("A Retrospection", "A Retrospection"),
    ])
    func numberInFrontIsLeftOut(title: String, name: String) {
        #expect(BookChapters.name(fromTitle: title) == name)
    }

    @Test func chapterGivesItsName() {
        let chapters = FakeBookOpener.sampleChapters.chapters
        #expect(chapters.map(\.name) == ["Mr. Sherlock Holmes", "The Curse of the Baskervilles", "The Problem"])
    }
}

// MARK: - Progress

/// `FakeBookOpener.sampleChapters`: cover, title page, contents, ch1, ch2, ch3, license.
@MainActor
struct ChapterFractionTests {
    private let chapters = FakeBookOpener.sampleChapters

    @Test(arguments: [
        ("cover.xhtml", 0.7, 0.0), // before Chapter 1
        ("contents.xhtml", 0.9, 0.0),
        ("ch1.xhtml", 0.0, 0.0),
        ("ch2.xhtml", 0.25, 0.25),
        ("ch2.xhtml#c2", 0.5, 0.5),
        ("ch3.xhtml", 1.0, 1.0),
        ("ch1.xhtml", 1.5, 1.0), // odd values are kept in 0...1
        ("ch1.xhtml", -1.0, 0.0),
        ("license.xhtml", 0.3, 1.0), // after the last chapter
        ("other.xhtml", 0.5, 0.0), // not in the book
    ])
    func fractionInChapter(href: String, progression: Double, fraction: Double) {
        #expect(chapters.fraction(at: href, progression: progression) == fraction)
    }

    @Test func chapterOfSeveralFiles() {
        let chapters = BookChapters(
            readingOrder: ["a.xhtml", "a2.xhtml", "a3.xhtml", "b.xhtml"],
            tableOfContents: [
                .init(title: "Chapter 1. One", href: "a.xhtml"),
                .init(title: "Chapter 2. Two", href: "b.xhtml"),
            ],
            bookTitle: nil
        )
        // Chapter 1 is three files, so the middle of the second is halfway.
        #expect(chapters.fraction(at: "a2.xhtml", progression: 0.5) == 0.5)
        #expect(chapters.fraction(at: "a3.xhtml", progression: 1) == 1)
        // With no license, the last chapter runs to the end of the book.
        #expect(chapters.fraction(at: "b.xhtml", progression: 0.5) == 0.5)
    }

    @Test(arguments: [
        (1, 0.0, 0.0),
        (2, 0.5, 0.5), // 1.5 of 3 chapters
        (3, 1.0, 1.0),
        (0, 0.0, 0.0), // odd values are kept in the book
        (9, 2.0, 1.0),
    ])
    func progressInBook(chapter: Int, fraction: Double, progress: Double) {
        #expect(chapters.bookProgress(chapter: chapter, fraction: fraction) == progress)
    }

    @Test func bigHeaderFiles() {
        #expect(chapters.startFiles == ["ch1.xhtml", "ch2.xhtml", "ch3.xhtml"])
        // The last chapter has no next one.
        #expect(chapters.endFiles == ["ch1.xhtml", "ch2.xhtml"])
    }

    @Test func placeKnowsHowFarIntoItsFile() {
        let place = ReadingPlace(href: "ch2.xhtml", locator: #"{"href":"ch2.xhtml","locations":{"progression":0.42}}"#)
        #expect(place.progression == 0.42)
        #expect(ReadingPlace(href: "ch2.xhtml", locator: #"{"href":"ch2.xhtml"}"#).progression == nil)
        #expect(ReadingPlace(href: "ch2.xhtml", locator: "not a locator").progression == nil)
    }
}

// MARK: - Chapter list: hidden names

struct ChapterRowTests {
    private let names: [String?] = ["Mr. Sherlock Holmes", "The Curse", "The Problem", "Sir Henry", "Three Threads"]

    @Test func laterNamesStayHidden() {
        let rows = ChapterRow.rows(names: names, progress: ChapterProgress(reached: 3, open: 2))
        #expect(rows.map(\.state) == [.read, .current, .read, .later, .later])
        #expect(rows.map(\.name) == ["Mr. Sherlock Holmes", "The Curse", "The Problem", nil, nil])
    }

    @Test func voiceOverSaysTheNameIsHidden() {
        let rows = ChapterRow.rows(names: names + [" "], progress: ChapterProgress(reached: 2, open: 2))
        #expect(rows[0].voiceOverText == "Chapter 1, Mr. Sherlock Holmes")
        #expect(rows[2].voiceOverText == "Chapter 3, name hidden")
        #expect(rows[5].voiceOverText == "Chapter 6, name hidden")
        // A chapter with no name says only its number.
        let noName = ChapterRow.rows(names: [""], progress: ChapterProgress())
        #expect(noName[0].voiceOverText == "Chapter 1")
    }

    // Ticket 3.7.1: a reached chapter with no name shows the book's own heading.

    @Test func aChapterWithNoNameShowsTheBooksHeading() {
        let rows = ChapterRow.rows(names: ["", ""], headings: ["Chapter I.", "CHAPTER II."], current: 2, reached: 2)
        #expect(rows.map(\.name) == [nil, nil])
        #expect(rows.map(\.heading) == ["Chapter I.", "CHAPTER II."])
        #expect(rows[0].voiceOverText == "Chapter 1, Chapter I.")
        #expect(rows[1].voiceOverText == "Chapter 2, CHAPTER II.")
    }

    @Test func aRealNameStaysAsItWas() {
        let rows = ChapterRow.rows(names: names, headings: ["I.", "II.", "III.", "IV.", "V."], current: 5, reached: 5)
        #expect(rows.map(\.name) == names)
        #expect(rows.allSatisfy { $0.heading == nil })
        #expect(rows[1].voiceOverText == "Chapter 2, The Curse")
    }

    @Test func aLockedRowHasNoHeading() {
        let rows = ChapterRow.rows(names: ["", ""], headings: ["Chapter I.", "CHAPTER II."], current: 1, reached: 1)
        #expect(rows[1].state == .later)
        #expect(rows[1].name == nil)
        #expect(rows[1].heading == nil)
        #expect(rows[1].voiceOverText == "Chapter 2, name hidden")
    }
}

// MARK: - Skip message

struct SkipOfferTests {
    @Test func laterChapterAsksFirst() throws {
        let offer = try #require(SkipOffer(tapped: 5, progress: ChapterProgress(reached: 3, open: 2)))
        #expect(offer.to == 5)
        #expect(offer.unlocks == 4...5)
        #expect(offer.title == "Go to Chapter 5?")
        #expect(offer.goButton == "Go to Chapter 5")
        #expect(offer.stayButton == "Stay on Chapter 2")
    }

    /// A new reader may not have met the AI members yet, so the words name none (ticket 3.9).
    @Test func theListNamesNoAIMember() throws {
        let offer = try #require(SkipOffer(tapped: 5, progress: ChapterProgress(reached: 3, open: 2)))
        #expect(offer.text == "Everything before it counts as read. Answers about it may give away what happens.")
    }

    @Test func aLinksWordsNameNoChapter() {
        #expect(LinkOffer.title == "Jump ahead?")
        #expect(LinkOffer.text == "Everything before this counts as read. Answers about it may give away what happens.")
        #expect(LinkOffer.goButton == "Jump ahead")
        #expect(LinkOffer.stayButton == "Stay here")
    }

    @Test(arguments: [1, 2, 3])
    func reachedChapterOpensWithNoMessage(chapter: Int) {
        #expect(SkipOffer(tapped: chapter, progress: ChapterProgress(reached: 3, open: 2)) == nil)
    }
}

// MARK: - Header

struct HeaderPositionTests {
    @Test(arguments: [
        (0.0, true, false, 0.0), // top of a chapter: big header
        (10.0, true, false, 10.0), // a small bounce keeps it
        (11.0, true, true, 11.0), // scrolled: thin bar, big header moves up with the page
        (-30.0, true, false, 0.0), // pulling down doesn't move it down
        (0.0, false, true, 0.0), // not a chapter's first file: thin bar
    ])
    func header(scrolled: CGFloat, atChapterStart: Bool, isThin: Bool, shift: CGFloat) {
        let position = HeaderPosition(scrolled: scrolled, atChapterStart: atChapterStart)
        #expect(position.isThin == isThin)
        #expect(position.bigHeaderShift == shift)
    }
}

// MARK: - Room under the text

struct PageEndTests {
    @Test(arguments: [
        // A short page: its content is as tall as the screen, but the text ends at 36.
        (-171.0, 628.0, 628.0, 36.0, 421.0),
        // Its text nearly fills the screen: the end is still further down.
        (-171.0, 628.0, 628.0, 500.0, -43.0),
        // The page hasn't said where its text ends yet: its full height counts.
        (-171.0, 628.0, 628.0, nil, -171.0),
        // A long page counts its full height.
        (0.0, 628.0, 2_000.0, 1_960.0, -1_372.0),
        (1_442.0, 628.0, 2_000.0, 1_960.0, 70.0),
    ])
    func roomUnderTheText(offset: Double, screen: Double, content: Double, textEnd: Double?, room: Double) {
        let textEnd = textEnd.map { CGFloat($0) }
        let found = PageEnd.room(offset: offset, screen: screen, content: content, textEnd: textEnd)
        // As a Double: #expect doesn't turn CGFloat into Double by itself.
        #expect(Double(found) == room)
    }
}

// MARK: - Reader: progress, list, skip and "Aa"

@MainActor
struct ChapterReaderTests {
    private let folder = URL.temporaryDirectory
        .appending(path: "ChapterReaderTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let defaults = UserDefaults(suiteName: "ChapterReaderTests-\(UUID().uuidString)") ?? .standard

    /// A new model with new stores on the same folder, like the app after a restart.
    private func model() -> ReaderModel {
        ReaderModel(
            book: FakeBookOpener.sampleBook,
            opener: FakeBookOpener(),
            places: ReadingPlaceStore(folder: folder),
            chapterStore: ChapterProgressStore(folder: folder),
            textSizes: BookTextSizeStore(defaults: defaults)
        )
    }

    private func place(_ file: String, _ progression: Double) -> ReadingPlace {
        ReadingPlace(href: file, locator: #"{"href":"\#(file)","locations":{"progression":\#(progression)}}"#)
    }

    @Test func progressFollowsThePage() async {
        let reader = model()
        await reader.open()
        #expect(reader.chapterText == "Chapter 1 of 3")
        #expect(reader.bookProgress == 0)

        reader.moved(to: place("ch2.xhtml", 0.5))
        #expect(reader.chapterText == "Chapter 2 of 3")
        #expect(reader.bookProgress == 0.5)
        #expect(reader.currentChapterInfo?.name == "The Curse of the Baskervilles")

        reader.moved(to: place("license.xhtml", 0.2))
        #expect(reader.bookProgress == 1)
    }

    @Test func listHidesLaterNames() async {
        let reader = model()
        await reader.open()
        reader.moved(to: place("ch2.xhtml", 0.1))

        let rows = reader.chapterRows
        #expect(rows.map(\.state) == [.read, .current, .later])
        #expect(rows.map(\.name) == ["Mr. Sherlock Holmes", "The Curse of the Baskervilles", nil])
        #expect(reader.skipOffer(for: 3)?.unlocks == 3...3)
        #expect(reader.skipOffer(for: 1) == nil)
    }

    @Test func goingToALaterChapterUnlocksIt() async throws {
        let reader = model()
        await reader.open()
        reader.go(toChapter: 3)

        #expect(reader.reachedChapter == 3)
        #expect(reader.currentChapter == 3)
        #expect(reader.bookProgress == 2.0 / 3)
        #expect(reader.jump?.chapter == 3)
        #expect(reader.jump?.file == 4) // ch3.xhtml, in the reading order without "Contents"
        #expect(reader.chapterRows.allSatisfy { $0.name != nil })

        // The AI member, quiz and club see it at once, without the reader.
        await reader.saved()
        let saved = try await ChapterProgressStore(folder: folder).progress(for: FakeBookOpener.sampleBook.id)
        #expect(saved == ChapterProgress(reached: 3, open: 3, listedOpen: 3, listedReached: 3))
    }

    @Test func goingBackKeepsReached() async {
        let reader = model()
        await reader.open()
        reader.go(toChapter: 3)
        let first = reader.jump?.serial
        reader.go(toChapter: 1)

        #expect(reader.reachedChapter == 3)
        #expect(reader.currentChapter == 1)
        #expect(reader.jump?.file == 2) // ch1.xhtml
        // A new jump each time, also to the same chapter twice.
        #expect(reader.jump?.serial != first)
    }

    @Test func placeOnTheContentsPageOpensAtTheBeginning() async throws {
        try await ReadingPlaceStore(folder: folder).save(place("contents.xhtml", 0.5), for: FakeBookOpener.sampleBook.id)
        let reader = model()
        await reader.open()
        guard case .reading(_, let start) = reader.phase else {
            Issue.record("The book didn't open")
            return
        }
        #expect(start == nil)
    }

    @Test func chapterNotInTheBookDoesNothing() async {
        let reader = model()
        await reader.open()
        reader.go(toChapter: 4)
        reader.go(toChapter: 0)
        #expect(reader.jump == nil)
        #expect(reader.reachedChapter == 1)
    }

    @Test func textSizeGoesRoundAndIsRemembered() async {
        let reader = model()
        #expect(reader.textSize == .normal)
        reader.changeTextSize()
        #expect(reader.textSize == .large)
        reader.changeTextSize()
        #expect(reader.textSize == .largest)

        #expect(model().textSize == .largest) // after a restart, for any book

        reader.changeTextSize()
        #expect(reader.textSize == .normal)
    }
}

@MainActor
struct BookTextSizeStoreTests {
    private let defaults = UserDefaults(suiteName: "BookTextSizeStoreTests-\(UUID().uuidString)") ?? .standard

    @Test func startsAt18() {
        #expect(BookTextSizeStore(defaults: defaults).size == .normal)
    }

    @Test func oddSavedValueFallsBackTo18() {
        defaults.set(20.0, forKey: "reader.bookTextSize")
        #expect(BookTextSizeStore(defaults: defaults).size == .normal)
    }

    @Test func nextSize() {
        #expect(BookTextSize.normal.next == .large)
        #expect(BookTextSize.large.next == .largest)
        #expect(BookTextSize.largest.next == .normal)
    }
}

// MARK: - Scene from the book's subjects

struct BookSceneTests {
    @Test func houndIsAMystery() {
        // As in Gutenberg's EPUB of The Hound of the Baskervilles (2852).
        let subjects = [
            "Holmes, Sherlock (Fictitious character) -- Fiction",
            "Private investigators -- England -- Fiction",
            "Dogs -- Fiction",
            "Detective and mystery stories",
            "Blessing and cursing -- Fiction",
            "Dartmoor (England) -- Fiction",
        ]
        #expect(BookScene(subjects: subjects) == .mystery)
    }

    @Test(arguments: [
        (["Courtship -- Fiction", "Love stories", "Sisters -- Fiction"], BookScene.loveStory),
        (["Mystery fiction"], .mystery),
        (["Love stories", "Detective and mystery stories"], .mystery), // mystery wins
        (["Whaling -- Fiction", "Sea stories"], .plain),
        (["Gloves -- Fiction"], .plain), // "love" must be a word of its own
        ([], .plain),
    ])
    func sceneFromSubjects(subjects: [String], scene: BookScene) {
        #expect(BookScene(subjects: subjects) == scene)
    }
}

// MARK: - The book's own "Contents" page is left out

@MainActor
struct HiddenContentsTests {
    @Test func contentsFileIsHidden() {
        let chapters = FakeBookOpener.sampleChapters
        #expect(chapters.hiddenFiles == ["contents.xhtml"])
        #expect(chapters.chapter(at: "contents.xhtml") == nil)
        // Without "Contents": cover 0, title 1, ch1 2, ch2 3, ch3 4.
        #expect(chapters.chapters.map(\.startFile) == [2, 3, 4])
        #expect(chapters.fraction(at: "ch2.xhtml", progression: 0.5) == 0.5)
        #expect(chapters.fraction(at: "license.xhtml", progression: 0) == 1)
    }

    @Test func noContentsEntryHidesNothing() {
        let chapters = BookChapters(readingOrder: ["a.xhtml", "b.xhtml"], tableOfContents: [], bookTitle: nil)
        #expect(chapters.hiddenFiles.isEmpty)
    }
}

// MARK: - The book's own heading under the big header

struct BookHeadingTests {
    private func page(_ body: String) -> String {
        #"<?xml version="1.0"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>x</title></head><body class="b">"#
            + body + "</body></html>"
    }

    @Test func gutenbergHeadingIsHidden() throws {
        let html = page(#"<div class="chapter" id="p9">\#n<h2><a id="chap07"/>Chapter 7.<br/>\#nThe Stapletons</h2>\#n<p>The fresh beauty.</p><h3>Later</h3></div>"#)
        let hidden = try #require(BookHeading.hide(in: html))
        #expect(hidden.contains(#"<h2 data-kitty-hidden=""><a id="chap07"/>Chapter 7."#))
        // The gap above it goes too.
        #expect(hidden.contains(#"<div data-kitty-top="" class="chapter" id="p9">"#))
        #expect(hidden.contains("[data-kitty-hidden]{display:none !important}"))
        #expect(hidden.contains("</style></head>"))
        // A heading after the text starts stays.
        #expect(hidden.contains("<h3>Later</h3>"))
        #expect(hidden.contains("<p>The fresh beauty.</p>"))
    }

    @Test func numberAndNameInTwoHeadingsAreBothHidden() throws {
        let html = page(#"<!-- start --><h2>CHAPTER I.</h2>&nbsp;<h3>The Beginning</h3><p>Once.</p>"#)
        let hidden = try #require(BookHeading.hide(in: html))
        #expect(hidden.contains(#"<h2 data-kitty-hidden="">CHAPTER I.</h2>"#))
        #expect(hidden.contains(#"<h3 data-kitty-hidden="">The Beginning</h3>"#))
    }

    @Test func textBeforeAnyHeadingChangesNothing() {
        #expect(BookHeading.hide(in: page("<p>It was a dark night.</p><h2>Later</h2>")) == nil)
        #expect(BookHeading.hide(in: page("<div><p>No heading here.</p></div>")) == nil)
        #expect(BookHeading.hide(in: "not a page") == nil)
    }

    @Test func fileThatIsNotUTF8StaysTheSame() {
        let latin1 = Data([0x3C, 0x68, 0x32, 0x3E, 0xE9, 0x3C, 0x2F, 0x68, 0x32, 0x3E]) // "<h2>é</h2>" in Latin-1
        #expect(BookHeading.hide(in: latin1) == latin1)
    }
}

// MARK: - All of it, in a real EPUB on the phone

/// For finding the test files.
private final class TestFiles {}

@MainActor
struct BookPagesTests {
    /// mystery-book.epub: made up for this test. Title page, "Contents", two chapters,
    /// and the subject "Detective and mystery stories".
    private func open() async throws -> OpenedBook {
        let file = try #require(Bundle(for: TestFiles.self).url(forResource: "mystery-book", withExtension: "epub"))
        return try await ReadiumBookOpener().open(file)
    }

    @Test func sceneComesFromTheBook() async throws {
        #expect(try await open().scene == .mystery)
    }

    @Test func contentsPageIsNotAPage() async throws {
        let opened = try await open()
        let publication = try #require(opened.publication)
        let pages = publication.readingOrder.map { ReadiumBookOpener.href($0.url()) }
        #expect(pages.allSatisfy { !$0.hasSuffix("contents.xhtml") })
        #expect(pages.count == 3)
        #expect(opened.chapters.chapters.map(\.title) == ["Chapter 1. The Dog", "Chapter 2. The Answer"])
        // The jump to a chapter goes to the right page.
        let first = try #require(opened.chapters.chapters.first)
        #expect(pages[first.startFile].hasSuffix("chapter1.xhtml"))
    }

    @Test func chapterHeadingIsHiddenInThePage() async throws {
        let opened = try await open()
        let publication = try #require(opened.publication)
        let chapter = try #require(publication.readingOrder.first { $0.href.hasSuffix("chapter1.xhtml") })
        // Readium reads off the main actor. Nothing else uses this resource, so it is safe.
        nonisolated(unsafe) let resource = try #require(publication.get(chapter))
        let html = String(decoding: try await resource.read().get(), as: UTF8.self)
        #expect(html.contains("<h2 data-kitty-hidden=\"\">"))
        #expect(html.contains("<h3>Later</h3>"))

        // The title page is not a chapter's start, so it keeps its heading.
        let title = try #require(publication.readingOrder.first { $0.href.hasSuffix("title.xhtml") })
        nonisolated(unsafe) let titleResource = try #require(publication.get(title))
        let titleHTML = String(decoding: try await titleResource.read().get(), as: UTF8.self)
        #expect(!titleHTML.contains("data-kitty-hidden"))
    }
}
