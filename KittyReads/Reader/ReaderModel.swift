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
}

extension ReaderBook {
    init(_ book: GutenbergBook, file: URL) {
        self.init(id: "gutenberg-\(book.id)", title: book.title, file: file)
    }
}

/// A book opened and ready to show.
struct OpenedBook {
    let chapters: BookChapters
    /// For Readium's navigator. nil for a fake book in tests and previews.
    let publication: Publication?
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

    /// The chapter on screen now.
    var currentChapter: Int { progress.open }
    /// The highest chapter the reader has opened. The AI member, quiz and club
    /// may use chapters up to this one, never later ones.
    var reachedChapter: Int { progress.reached }

    private let opener: any BookOpener
    private let places: ReadingPlaceStore
    private let chapterStore: ChapterProgressStore
    /// Saves run one after another, so an older place never overwrites a newer one.
    private var lastSave: Task<Void, Never>?

    private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Reader")

    init(
        book: ReaderBook,
        opener: any BookOpener = ReadiumBookOpener(),
        places: ReadingPlaceStore = ReadingPlaceStore(),
        chapterStore: ChapterProgressStore = ChapterProgressStore()
    ) {
        self.book = book
        self.opener = opener
        self.places = places
        self.chapterStore = chapterStore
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

        phase = .reading(opened, startAt: place)
    }

    /// The reader turned a page or scrolled. Saves the place, and the chapter if it changed.
    func moved(to place: ReadingPlace) {
        guard case .reading(let opened, _) = phase else { return }

        let before = progress
        if let chapter = opened.chapters.chapter(at: place.href) {
            progress.go(to: chapter)
        }
        let changed = progress != before ? progress : nil

        let previous = lastSave
        let bookID = book.id
        let places = places
        let chapterStore = chapterStore
        lastSave = Task {
            await previous?.value
            do {
                try await places.save(place, for: bookID)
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
