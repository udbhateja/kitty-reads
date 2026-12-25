import Foundation

/// Where the reader is in one book, by chapter.
///
/// - `reached`: the highest chapter the reader has opened. It only goes up.
///   Skipping ahead unlocks every chapter before it (SPEC.md, Decisions).
///   This is the one "reached" for the whole app: pass it to
///   `PassageFinder.best(for:reachedChapter:)` and to `ClubRoom.setMyChapter(_:)`.
/// - `open`: the chapter on screen now. Going back lowers `open`, never `reached`.
///
/// Chapters are numbered from 1.
nonisolated struct ChapterProgress: Codable, Sendable, Equatable {
    private(set) var reached: Int
    private(set) var open: Int

    /// A new book starts on Chapter 1.
    init(reached: Int = 1, open: Int = 1) {
        self.reached = max(1, reached, open)
        self.open = max(1, open)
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
        return true
    }

    /// Read, current or later. Later means the name stays hidden.
    func state(of chapter: Int) -> ChapterState {
        if chapter == open { return .current }
        return chapter <= reached ? .read : .later
    }

    // A saved file could be broken or old. Keep the same rules as `init`.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            reached: try container.decode(Int.self, forKey: .reached),
            open: try container.decode(Int.self, forKey: .open)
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
