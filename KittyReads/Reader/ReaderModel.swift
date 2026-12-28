import Foundation
import Observation
import OSLog
import ReadiumShared

/// A book on the phone that the reader can open.
nonisolated struct ReaderBook: Hashable, Sendable, Identifiable {
    /// A stable ID, such as "gutenberg-2852". It names the saved place and chapter progress.
    let id: String
    let title: String
    /// The EPUB on the phone.
    let file: URL
    /// Shown in the big header's top row when a chapter has no name. nil for anonymous books.
    var author: String? = nil
}

extension ReaderBook {
    init(_ book: GutenbergBook, file: URL) {
        self.init(id: "gutenberg-\(book.id)", title: book.title, file: file, author: book.author)
    }
}

/// A request to show the start of a chapter, from the chapter list.
/// `serial` goes up with each request, so tapping the same chapter twice still jumps.
nonisolated struct ChapterJump: Equatable, Sendable {
    let chapter: Int
    /// The chapter's first file: its index in the book's reading order.
    let file: Int
    let serial: Int
    /// Where a tapped link goes, when that is what asked. Else the chapter's start.
    var link: String? = nil
}

/// A book opened and ready to show.
struct OpenedBook {
    let chapters: BookChapters
    /// For Readium's navigator. nil for a fake book in tests and previews.
    let publication: Publication?
    /// The scene in the big chapter header, from the book's subjects.
    var scene: BookScene = .plain
    /// A PDF shows its pages in `PDFReader`. Its chapters have one file per page (ticket 2.3.3).
    var format: BookFormat = .epub
    /// How many pages a PDF has. nil for an EPUB.
    var pageCount: Int? = nil
}

/// Opens an EPUB on the phone. Readium in the app, a fake in tests and previews.
protocol BookOpener {
    /// Throws when the book can't be opened. The reader then shows "This book didn't open."
    func open(_ file: URL) async throws -> OpenedBook
}

/// The reader: opens the book where the reader left it, and keeps track of the chapter.
///
/// The chapter numbers here are the ones the no-spoiler rule uses.
/// `reachedChapter` is saved by `ChapterProgressStore`, so the AI member,
/// quiz and club can read it without the reader being open.
@MainActor
@Observable
final class ReaderModel {
    enum Phase {
        /// "Opening your book", with paper bars where the text will be.
        case opening
        /// "This book didn't open." with "Try again".
        case failed
        /// `startAt` is the saved place, or nil to start at the beginning.
        case reading(OpenedBook, startAt: ReadingPlace?)
    }

    let book: ReaderBook
    private(set) var phase: Phase = .opening
    /// Saved on the phone with every change.
    private(set) var progress = ChapterProgress()

    /// How far into the chapter on screen, from 0 to 1.
    private(set) var chapterFraction: Double = 0
    /// The book text size from the "Aa" box. Saved on the phone.
    private(set) var textSize: BookTextSize
    /// Set when the chapter list or a link asks for another place. The reader view shows it.
    private(set) var jump: ChapterJump?
    /// A link in the book that waits for the reader's yes. The reader view shows it.
    private(set) var linkOffer: LinkOffer?

    /// The PDF page on screen, from 1. nil for an EPUB, and until the page shows.
    private(set) var page: Int?

    /// The chapter on screen now.
    var currentChapter: Int { progress.open }
    /// The highest chapter the reader has opened. The AI member and club
    /// may use chapters up to this one, never later ones.
    var reachedChapter: Int { progress.reached }
    /// How far into the reached chapter the reader has read, when its file holds several.
    var reachedSpot: [String]? { progress.spot?.starts }
    /// The highest chapter the reader has finished, or 0. The quiz uses only chapters up to this one.
    var finishedChapter: Int { progress.finished }

    /// True for a PDF: chapters and Ask (ticket 2.3.3), but no quiz and no line to pick.
    var isPDF: Bool {
        guard case .reading(let opened, _) = phase else { return false }
        return opened.format == .pdf
    }

    /// "Page 12 of 306" for a PDF. nil until the page shows, and for an EPUB.
    var pageText: String? {
        guard case .reading(let opened, _) = phase, let count = opened.pageCount, let page else { return nil }
        return "Page \(page) of \(count)"
    }

    /// The book's chapters, once it is open.
    var chapters: BookChapters? {
        guard case .reading(let opened, _) = phase else { return nil }
        return opened.chapters
    }

    /// "Chapter 2 of 15", as the book counts its chapters. nil until the book is open.
    var chapterText: String? {
        guard let chapters else { return nil }
        return "Chapter \(currentListed) of \(chapters.listed.count)"
    }

    /// The one progress bar for the whole book, from 0 to 1.
    var bookProgress: Double {
        chapters?.bookProgress(chapter: currentChapter, fraction: chapterFraction) ?? 0
    }

    /// The chapter on screen, for the header, as the book counts it. nil until the book is open.
    var currentChapterInfo: BookChapters.Chapter? {
        guard let listed = chapters?.listed, !listed.isEmpty else { return nil }
        return listed[min(currentListed, listed.count) - 1]
    }

    /// The chapter list, as the book counts its chapters. Names of later chapters are never in it.
    var chapterRows: [ChapterRow] {
        guard let chapters else { return [] }
        let listed = chapters.listed
        return ChapterRow.rows(names: listed.map(\.name), headings: listed.map(\.heading),
                               current: currentListed, reached: reachedListed)
    }

    // MARK: The book's own chapters (ticket 3.7)

    /// The chapter on screen as the book itself counts it (`BookChapters.listed`).
    /// The header, the chapter list and Home show this number. Everything else uses `currentChapter`.
    var currentListed: Int {
        guard let chapters else { return 1 }
        let fallback = chapters.listedReached(byChapter: progress.open)
        return min(max(progress.listedOpen ?? fallback, 1), max(chapters.listed.count, 1))
    }

    /// The furthest listed chapter reached. Names of later ones stay hidden.
    var reachedListed: Int {
        guard let chapters else { return 1 }
        return max(progress.listedReached ?? 1, currentListed, chapters.listedReached(byChapter: progress.reached))
    }

    /// The last listed chapter the quiz covers, or 0 when nothing is finished.
    var finishedListed: Int {
        chapters?.lastListed(throughChapter: progress.finished) ?? 0
    }

    /// In the file on screen, how many listed chapters start above the middle of the screen,
    /// as the page last said. nil until it says, and for a file with one start or none.
    private var passedOnPage: (file: String, passed: Int)?

    /// The page says how many of the listed chapters that start in `href` the reader has passed.
    func passedListed(_ passed: Int, in href: String) {
        guard let chapters, let listed = chapters.listedChapter(at: href, passed: passed) else { return }
        passedOnPage = (Self.file(href), passed)
        guard pageHref.map(Self.file) == Self.file(href) else { return }
        let before = progress
        progress.show(listed: listed)
        save(place: nil, progress: progress != before ? progress : nil)
    }

    /// The listed chapter at a place the page hasn't measured yet: the one on screen when
    /// it starts in this file, else a guess from how far into the file, until the page says.
    ///
    /// Only the file alone, or the page (`passedListed`), may raise `listedReached`. A guess
    /// from how far into the file can overshoot, as chapters aren't the same length, and a
    /// raised `listedReached` is never taken back: the names of chapters the reader hasn't
    /// reached would show for good (PR #6 review). So a guess never goes past what is reached.
    private func guessListed(at place: ReadingPlace) {
        guard let chapters, let before = chapters.listedBefore(place.href) else { return }
        let here = chapters.listedStarts(in: place.href).count
        if here <= 1 {
            // The file alone says which chapter it is.
            progress.show(listed: max(before + here, 1))
            return
        }
        let listed: Int
        if let open = progress.listedOpen, (before + 1...before + here).contains(open) {
            listed = open
        } else {
            let fraction = min(max(place.progression ?? 0, 0), 0.999)
            listed = before + 1 + Int(fraction * Double(here))
        }
        // Being in the file reaches its first chapter, as `BookChapters.listedReached(byChapter:)` says.
        progress.guess(listed: listed, floor: before + 1)
    }

    private static func file(_ href: String) -> String {
        String(href.prefix { $0 != "#" })
    }

    /// For the skip message's words: the book is a club book.
    let inClub: Bool
    /// Who the "Ask" button shows, and how many the chat has.
    let aiMemberCount: Int
    /// The file on screen, as the page last reported it.
    private var pageHref: String?

    private let opener: any BookOpener
    private let places: ReadingPlaceStore
    private let chapterStore: ChapterProgressStore
    private let textSizes: BookTextSizeStore
    /// Saves run one after another, so an older place never overwrites a newer one.
    private var lastSave: Task<Void, Never>?

    private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Reader")

    init(
        book: ReaderBook,
        opener: any BookOpener = ReadiumBookOpener(),
        places: ReadingPlaceStore = ReadingPlaceStore(),
        chapterStore: ChapterProgressStore = ChapterProgressStore(),
        textSizes: BookTextSizeStore = BookTextSizeStore(),
        inClub: Bool = false,
        aiMemberCount: Int = AIMember.defaultCount
    ) {
        self.book = book
        self.opener = opener
        self.places = places
        self.chapterStore = chapterStore
        self.textSizes = textSizes
        self.inClub = inClub
        self.aiMemberCount = aiMemberCount
        textSize = textSizes.size
    }

    /// Opens the book at the saved place. "Try again" calls it too.
    func open() async {
        if case .reading = phase { return }
        phase = .opening

        let opened: OpenedBook
        do {
            opened = try await opener.open(book.file)
        } catch {
            Self.log.error("Book \(self.book.id, privacy: .public) didn't open: \(error)")
            phase = .failed
            return
        }

        // A saved file that can't be read is not worth an error on screen:
        // the book still opens, at the beginning.
        let place: ReadingPlace?
        do {
            place = try await places.place(for: book.id)
        } catch {
            Self.log.error("Saved place for \(self.book.id, privacy: .public) can't be read: \(error)")
            place = nil
        }
        do {
            progress = try await chapterStore.progress(for: book.id) ?? ChapterProgress()
        } catch {
            Self.log.error("Chapter progress for \(self.book.id, privacy: .public) can't be read: \(error)")
        }

        // A place on a page the reader leaves out, like the book's own
        // "Contents", opens at the beginning instead. A PDF's place is a page, never left out.
        let start = opened.format == .pdf ? place : place.flatMap { opened.chapters.chapter(at: $0.href) == nil ? nil : $0 }
        phase = .reading(opened, startAt: start)
    }

    /// The reader turned a page or scrolled. Saves the place, and the chapter if it changed.
    func moved(to place: ReadingPlace) {
        guard case .reading(let opened, _) = phase else { return }
        // A PDF's chapter comes from its page (`showedPage`). Only the place is saved here.
        guard opened.format != .pdf else {
            save(place: place, progress: nil)
            return
        }

        let before = progress
        if pageHref.map(Self.file) != Self.file(place.href) { passedOnPage = nil }
        pageHref = place.href
        if let chapter = opened.chapters.chapter(at: place.href) {
            progress.go(to: chapter)
            chapterFraction = opened.chapters.fraction(at: place.href, progression: place.progression ?? 0)
        }
        if let passed = passedOnPage?.passed, let listed = opened.chapters.listedChapter(at: place.href, passed: passed) {
            progress.show(listed: listed)
        } else {
            guessListed(at: place)
        }
        save(place: place, progress: progress != before ? progress : nil)
    }

    /// A PDF page showed. Its place is saved by `moved(to:)`, like an EPUB's.
    ///
    /// The page's chapter is the one on screen, and reached, as when an EPUB's page shows a
    /// chapter (ticket 2.3.3). The page on screen counts as read, so the last page fills the bar,
    /// and a chapter's last page finishes it.
    func showedPage(_ page: Int) {
        self.page = page
        guard isPDF, let chapters else { return }
        let href = PDFChapters.pageHref(page)
        guard let chapter = chapters.chapter(at: href) else { return }
        let before = progress
        progress.go(to: chapter)
        progress.show(listed: chapter)
        if let ended = chapters.chapterEnded(at: href, bottom: 1) {
            progress.finish(ended)
        }
        chapterFraction = chapters.fraction(at: href, progression: 1)
        save(place: nil, progress: progress != before ? progress : nil)
    }

    /// The bottom of the screen moved. When a chapter's end shows, that chapter is finished.
    /// - Parameters:
    ///   - href: the last file on screen.
    ///   - bottom: how far into it the bottom of the screen is, from 0 to 1.
    func showedBottom(of href: String, at bottom: Double) {
        guard let chapters, let ended = chapters.chapterEnded(at: href, bottom: bottom) else { return }
        let before = progress
        progress.finish(ended)
        save(place: nil, progress: progress != before ? progress : nil)
    }

    /// The file `href` has been read up to its paragraph `index`; `starts` is how that one
    /// and the few before it begin. Kept only for a file that holds several chapters.
    func read(paragraph index: Int, startingWith starts: [String], in href: String) {
        guard let chapters, let file = chapters.sharedFile(at: href), let chapter = chapters.chapter(at: href) else { return }
        let before = progress
        let order = ChapterProgress.Spot.order(file: file, paragraph: index)
        progress.read(to: ChapterProgress.Spot(order: order, starts: starts), in: chapter)
        save(place: nil, progress: progress != before ? progress : nil)
    }

    // MARK: Next chapter

    /// The chapter after the one on screen, when the page shows its chapter's last file.
    /// Else nil: no "Next chapter" button.
    var nextChapter: Int? {
        guard let chapters, let pageHref,
              let ended = chapters.chapterEnded(at: pageHref, bottom: 1),
              // Right after a tap the old page is still up: don't go one further.
              ended == currentChapter, ended < chapters.count
        else { return nil }
        return ended + 1
    }

    /// "Next chapter", at a chapter's end. The next chapter is not a jump, so nothing is asked.
    func goToNextChapter() {
        guard let nextChapter else { return }
        go(toChapter: nextChapter)
    }

    // MARK: Flicks

    /// Whether a sideways flick may turn to the file `href` from anywhere on the page
    /// (ticket 3.6). True when going there unlocks nothing: its chapter is already reached.
    /// Else the flick turns only at the end of the page, so a slip mid-page unlocks nothing.
    ///
    /// The flick turns files, not chapters. In a file that holds several of the book's
    /// chapters, like Pride and Prejudice, a later file of the reached chapter counts only
    /// when the reader has read that far (`ChapterProgress.spot`).
    func turnsFreely(to href: String) -> Bool {
        guard let chapters, let chapter = chapters.chapter(at: href) else { return false }
        if chapter < progress.reached { return true }
        guard chapter == progress.reached else { return false }
        guard let file = chapters.sharedFile(at: href) else { return true }
        let firstOrder = ChapterProgress.Spot.order(file: file, paragraph: 0)
        return file == chapters.chapters[chapter - 1].startFile || firstOrder <= progress.spot?.order ?? -1
    }

    // MARK: Chapter list

    /// True on the cover, the title page and the other pages before Chapter 1's own file.
    /// They count as Chapter 1, so its row is the current one, but tapping it must still open
    /// the story (ticket 10.5).
    var isBeforeChapterOne: Bool {
        // A PDF's cover and title page, before the outline's first chapter.
        if isPDF, let chapters, let page, let first = chapters.chapters.first {
            return page - 1 < first.startFile
        }
        guard let chapters, let pageHref, chapters.chapter(at: pageHref) != nil,
              chapters.listedBefore(pageHref) == 0
        else { return false }
        // Chapter 1 starts further on in this file, like after Pride and Prejudice's title page.
        if !chapters.listedStarts(in: pageHref).isEmpty {
            return passedOnPage?.file == Self.file(pageHref) && passedOnPage?.passed == 0
        }
        return true
    }

    /// The skip message for a tapped row of the chapter list (a listed chapter), or nil when
    /// it is already reached and opens with no message.
    func skipOffer(for listed: Int) -> SkipOffer? {
        SkipOffer(tapped: listed, current: currentListed, reached: reachedListed)
    }

    /// Shows the start of a listed chapter, a row of the chapter list. Like `go(toChapter:)`,
    /// going later is never blocked.
    func go(toListed number: Int) {
        guard let chapters, (1...chapters.listed.count).contains(number) else { return }
        let target = chapters.listed[number - 1]
        go(toChapter: chapters.chapter(ofListed: number), link: target.href, file: target.startFile, listed: number)
    }

    /// Shows the start of a chapter, or where `link` points in it. Going to a later chapter
    /// is never blocked: it unlocks every chapter before it, and the AI member, quiz and
    /// club may use them.
    /// Chapter 1 starts where the story starts, also when the title page is in its file.
    func go(toChapter chapter: Int, link: String? = nil) {
        go(toChapter: chapter, link: link, file: nil, listed: nil)
    }

    /// - Parameters:
    ///   - file: where the jump lands, when not at the chapter's first file.
    ///   - listed: the listed chapter it shows, when known.
    private func go(toChapter chapter: Int, link: String?, file: Int?, listed: Int?) {
        guard let chapters, (1...chapters.count).contains(chapter) else { return }
        let link = link ?? (chapter == 1 ? chapters.firstChapterHref : nil)
        let before = progress
        progress.go(to: chapter)
        chapterFraction = 0
        passedOnPage = nil
        if let listed {
            progress.show(listed: listed)
        } else if link == nil {
            // The chapter's start: the listed chapter there.
            progress.show(listed: max(chapters.listedReached(byChapter: chapter), 1))
        }
        jump = ChapterJump(
            chapter: chapter,
            file: file ?? chapters.chapters[chapter - 1].startFile,
            serial: (jump?.serial ?? 0) + 1,
            link: link
        )
        // The place is saved when the page shows the chapter.
        save(place: nil, progress: progress != before ? progress : nil)
    }

    // MARK: Links in the book

    /// A link in the book was tapped. Going back is never asked about.
    /// - Parameters:
    ///   - href: where it goes. A "#fragment" at the end is fine.
    ///   - ahead: when that is further on than the screen, the number of its paragraph
    ///     in its file (0 for a later file). nil when it is on screen or behind.
    /// - Returns: true when the page should go there now. Else `linkOffer` asks first.
    func followsLink(to href: String, ahead: Int?) -> Bool {
        guard let chapters, let chapter = chapters.chapter(at: href) else { return false }
        if SkipOffer(tapped: chapter, progress: progress) != nil {
            linkOffer = LinkOffer(href: href, chapter: chapter)
            return false
        }
        // In a file with several chapters, further on in the reached one unlocks more too.
        if chapter == progress.reached, let ahead, let file = chapters.sharedFile(at: href),
           ChapterProgress.Spot.order(file: file, paragraph: ahead) > progress.spot?.order ?? -1 {
            linkOffer = LinkOffer(href: href, chapter: chapter)
            return false
        }
        return true
    }

    /// "Jump ahead".
    func goThroughLink() {
        guard let offer = linkOffer else { return }
        linkOffer = nil
        go(toChapter: offer.chapter, link: offer.href)
    }

    /// "Stay here", or a tap outside the message.
    func stayOnPage() {
        linkOffer = nil
    }

    // MARK: Text size

    /// A tap on "Aa": 18, 21, 24, then 18 again. Remembered on the phone.
    func changeTextSize() {
        textSize = textSize.next
        textSizes.size = textSize
    }

    // MARK: Saving

    private func save(place: ReadingPlace?, progress changed: ChapterProgress?) {
        guard place != nil || changed != nil else { return }
        let previous = lastSave
        let bookID = book.id
        let places = places
        let chapterStore = chapterStore
        lastSave = Task {
            await previous?.value
            do {
                if let place {
                    try await places.save(place, for: bookID)
                }
                if let changed {
                    try await chapterStore.save(changed, for: bookID)
                }
            } catch {
                Self.log.error("Place for \(bookID, privacy: .public) not saved: \(error)")
            }
        }
    }

    /// Waits until every save so far is on the phone. For tests.
    func saved() async {
        await lastSave?.value
    }
}
