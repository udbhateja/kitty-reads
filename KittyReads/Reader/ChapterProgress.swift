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
///
/// Chapters are numbered from 1.
nonisolated struct ChapterProgress: Codable, Sendable, Equatable {
    private(set) var reached: Int
    private(set) var open: Int
    private(set) var finished: Int

    /// A new book starts on Chapter 1, with nothing finished.
    init(reached: Int = 1, open: Int = 1, finished: Int = 0) {
        self.reached = max(1, reached, open)
        self.open = max(1, open)
        self.finished = min(max(finished, self.reached - 1, 0), self.reached)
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
        // Moving on finishes every chapter before it.
        finished = max(finished, chapter - 1)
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
            finished: try container.decodeIfPresent(Int.self, forKey: .finished) ?? 0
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
