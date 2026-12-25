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
}

/// A book opened and ready to show.
struct OpenedBook {
    let chapters: BookChapters
    /// For Readium's navigator. nil for a fake book in tests and previews.
    let publication: Publication?
    /// The scene in the big chapter header, from the book's subjects.
    var scene: BookScene = .plain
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
    /// Set when the chapter list asks for another chapter. The reader view shows it.
    private(set) var jump: ChapterJump?

    /// The chapter on screen now.
    var currentChapter: Int { progress.open }
    /// The highest chapter the reader has opened. The AI member and club
    /// may use chapters up to this one, never later ones.
    var reachedChapter: Int { progress.reached }
    /// How far into the reached chapter the reader has read, when its file holds several.
    var reachedSpot: [String]? { progress.spot?.starts }
    /// The highest chapter the reader has finished, or 0. The quiz uses only chapters up to this one.
    var finishedChapter: Int { progress.finished }

    /// The book's chapters, once it is open.
    var chapters: BookChapters? {
        guard case .reading(let opened, _) = phase else { return nil }
        return opened.chapters
    }

    /// "Chapter 2 of 15". nil until the book is open.
    var chapterText: String? {
        guard let chapters else { return nil }
        return "Chapter \(currentChapter) of \(chapters.count)"
    }

    /// The one progress bar for the whole book, from 0 to 1.
    var bookProgress: Double {
        chapters?.bookProgress(chapter: currentChapter, fraction: chapterFraction) ?? 0
    }

    /// The chapter on screen, for the header. nil until the book is open.
    var currentChapterInfo: BookChapters.Chapter? {
        guard let chapters, chapters.count > 0 else { return nil }
        return chapters.chapters[min(currentChapter, chapters.count) - 1]
    }

    /// The chapter list. Names of later chapters are never in it.
    var chapterRows: [ChapterRow] {
        guard let chapters else { return [] }
        return ChapterRow.rows(names: chapters.chapters.map(\.name), progress: progress)
    }

    /// For the skip message's words. Clubs and AI members come in later tickets,
    /// so for now the reader is not in a club, and there is more than one AI member.
    let inClub: Bool
    let aiMemberCount: Int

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
        // "Contents", opens at the beginning instead.
        let start = place.flatMap { opened.chapters.chapter(at: $0.href) == nil ? nil : $0 }
        phase = .reading(opened, startAt: start)
    }

    /// The reader turned a page or scrolled. Saves the place, and the chapter if it changed.
    func moved(to place: ReadingPlace) {
        guard case .reading(let opened, _) = phase else { return }

        let before = progress
        if let chapter = opened.chapters.chapter(at: place.href) {
            progress.go(to: chapter)
            chapterFraction = opened.chapters.fraction(at: place.href, progression: place.progression ?? 0)
        }
        save(place: place, progress: progress != before ? progress : nil)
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
        // No file has as many as 100,000 paragraphs, so later files always come after.
        progress.read(to: ChapterProgress.Spot(order: file * 100_000 + index, starts: starts), in: chapter)
        save(place: nil, progress: progress != before ? progress : nil)
    }

    // MARK: Chapter list

    /// The skip message for a tapped chapter, or nil when it is already reached
    /// and opens with no message.
    func skipOffer(for chapter: Int) -> SkipOffer? {
        SkipOffer(tapped: chapter, progress: progress)
    }

    /// Shows the start of a chapter. Going to a later chapter is never blocked:
    /// it unlocks every chapter before it, and the AI member, quiz and club may use them.
    func go(toChapter chapter: Int) {
        guard let chapters, (1...chapters.count).contains(chapter) else { return }
        let before = progress
        progress.go(to: chapter)
        chapterFraction = 0
        jump = ChapterJump(
            chapter: chapter,
            file: chapters.chapters[chapter - 1].startFile,
            serial: (jump?.serial ?? 0) + 1
        )
        // The place is saved when the page shows the chapter.
        save(place: nil, progress: progress != before ? progress : nil)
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
