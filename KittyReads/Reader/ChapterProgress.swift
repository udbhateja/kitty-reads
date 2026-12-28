import Foundation

/// Where the reader is in one book, by chapter.
///
/// - `reached`: the highest chapter the reader has opened. It only goes up.
///   Skipping ahead unlocks every chapter before it (SPEC.md, Decisions).
///   This is the one "reached" for the whole app: pass it to
///   `PassageFinder.best(for:reachedChapter:)` and to `ClubRoom.setMyChapter(_:)`.
/// - `open`: the chapter on screen now. Going back lowers `open`, never `reached`.
/// - `finished`: the highest chapter the reader has finished, or 0. The quiz uses only these.
///   A chapter is finished when the reader reaches its end or moves on to a later one
///   (SPEC.md, Quiz), so every chapter before `reached` is finished. It only goes up.
/// - `spot`: for a file that holds several of the book's chapters, the furthest paragraph
///   read in `reached`. The AI member goes no further. nil for other chapters.
///
/// Chapters are numbered from 1.
///
/// Ticket 3.7: `listedOpen` and `listedReached` count the chapters as the book itself does
/// (`BookChapters.listed`), only for the chapter list, the header and Home. Everything else
/// counts `BookChapters.chapters`. nil in progress saved before.
nonisolated struct ChapterProgress: Codable, Sendable, Equatable {
    private(set) var reached: Int
    private(set) var open: Int
    private(set) var finished: Int
    private(set) var spot: Spot?
    /// The listed chapter on screen.
    private(set) var listedOpen: Int?
    /// The furthest listed chapter the reader has had on screen. It only goes up.
    private(set) var listedReached: Int?

    /// The last paragraphs the reader has read at one place.
    nonisolated struct Spot: Codable, Sendable, Equatable {
        /// The last one's place in the book: a later paragraph has a higher number.
        let order: Int
        /// How each starts, as lowercase letters and digits, the last one first.
        /// `PassageFinder` finds them in the book's text by these.
        let starts: [String]

        /// The `order` of paragraph `paragraph` in the book's file number `file`.
        /// No file has as many as 100,000 paragraphs, so later files always come after.
        static func order(file: Int, paragraph: Int) -> Int { file * 100_000 + paragraph }
    }

    /// A new book starts on Chapter 1, with nothing finished.
    init(reached: Int = 1, open: Int = 1, finished: Int = 0, spot: Spot? = nil,
         listedOpen: Int? = nil, listedReached: Int? = nil) {
        self.reached = max(1, reached, open)
        self.open = max(1, open)
        self.finished = min(max(finished, self.reached - 1, 0), self.reached)
        self.spot = spot
        self.listedOpen = listedOpen.map { max(1, $0) }
        self.listedReached = listedReached.map { max(1, $0, self.listedOpen ?? 1) }
    }

    /// Listed chapter `listed` is on screen.
    /// - Returns: true when that changed anything, so the caller can save it.
    @discardableResult
    mutating func show(listed: Int) -> Bool {
        let before = self
        listedOpen = max(1, listed)
        listedReached = max(listedReached ?? 1, listedOpen ?? 1)
        return self != before
    }

    /// A guess at the listed chapter on screen, before the page has said which it is.
    /// It moves `listedOpen` only, and never past `listedReached` or `floor`: a guess must
    /// never show a later chapter's name, because `listedReached` only goes up.
    /// - Parameter floor: a listed chapter reached anyway, like the first one in the file on screen.
    /// - Returns: true when that changed anything, so the caller can save it.
    @discardableResult
    mutating func guess(listed: Int, floor: Int) -> Bool {
        let before = self
        listedOpen = min(max(1, listed), max(listedReached ?? 1, floor, 1))
        return self != before
    }

    /// The book's chapters were counted again, like when the AI's answer came (ticket 3.7):
    /// the listed numbers saved before mean other chapters now.
    mutating func forgetListed() {
        listedOpen = nil
        listedReached = nil
    }

    /// Moves to another chapter. Opening a later chapter is never blocked;
    /// it raises `reached`, which unlocks every chapter before it.
    /// - Returns: true when `reached` went up, so the caller can tell the club.
    @discardableResult
    mutating func go(to chapter: Int) -> Bool {
        guard chapter >= 1 else { return false }
        open = chapter
        guard chapter > reached else { return false }
        reached = chapter
        spot = nil
        // Moving on finishes every chapter before it.
        finished = max(finished, chapter - 1)
        return true
    }

    /// The reader read as far as `spot` in `chapter`. Only the reached chapter counts.
    /// - Returns: true when that is further than before, so the caller can save it.
    @discardableResult
    mutating func read(to spot: Spot, in chapter: Int) -> Bool {
        guard chapter == reached, spot.order > (self.spot?.order ?? -1) else { return false }
        self.spot = spot
        return true
    }

    /// The reader saw the end of `chapter`. A chapter after `reached` can't be finished.
    /// - Returns: true when `finished` went up, so the caller can save it.
    @discardableResult
    mutating func finish(_ chapter: Int) -> Bool {
        let chapter = min(chapter, reached)
        guard chapter > finished else { return false }
        finished = chapter
        return true
    }

    /// Read, current or later. Later means the name stays hidden.
    func state(of chapter: Int) -> ChapterState {
        if chapter == open { return .current }
        return chapter <= reached ? .read : .later
    }

    // A saved file could be broken or old. Keep the same rules as `init`.
    // Files saved before the quiz have no `finished`: every chapter before `reached` counts.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            reached: try container.decode(Int.self, forKey: .reached),
            open: try container.decode(Int.self, forKey: .open),
            finished: try container.decodeIfPresent(Int.self, forKey: .finished) ?? 0,
            spot: try container.decodeIfPresent(Spot.self, forKey: .spot),
            listedOpen: try container.decodeIfPresent(Int.self, forKey: .listedOpen),
            listedReached: try container.decodeIfPresent(Int.self, forKey: .listedReached)
        )
    }
}

/// A chapter's place in the chapter list (DESIGN.md, Reader, Chapter list).
nonisolated enum ChapterState: Sendable, Equatable {
    /// Reached, not open now. Number and name show.
    case read
    /// The chapter on screen now.
    case current
    /// After `reached`. The name is hidden: a `track` bar shows instead.
    case later
}
