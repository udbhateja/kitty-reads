import Foundation

/// One row of the chapter list (DESIGN.md, Reader, Chapter list).
///
/// A later chapter's name never gets into the row, because some names
/// give the story away. The view shows a `track` bar instead.
nonisolated struct ChapterRow: Identifiable, Sendable, Equatable {
    let number: Int
    let state: ChapterState
    /// nil for a later chapter, and for a chapter with no name.
    let name: String?
    /// The book's own heading, like "CHAPTER VI.", only for a reached chapter with no name
    /// (ticket 3.7.1). The row then shows "Chapter 6" with this under it.
    var heading: String? = nil

    var id: Int { number }

    /// What VoiceOver reads for the row.
    /// "Chapter 1, The Curse", "Chapter 3, name hidden", or "Chapter 6, CHAPTER VI." with no name.
    /// The view adds the selected trait to the current row.
    var voiceOverText: String {
        if state == .later { return "Chapter \(number), name hidden" }
        guard let under = name ?? heading else { return "Chapter \(number)" }
        return "Chapter \(number), \(under)"
    }

    /// The rows for a book.
    /// - Parameters:
    ///   - names: the chapter names in book order, Chapter 1 first. nil or empty for no name.
    ///   - headings: the book's own headings, in the same order. Shown where there is no name.
    ///   - progress: where the reader is.
    static func rows(names: [String?], headings: [String] = [], progress: ChapterProgress) -> [ChapterRow] {
        rows(names: names, headings: headings) { progress.state(of: $0) }
    }

    /// The rows for a book, by the chapters as it counts them itself (ticket 3.7).
    /// - Parameters:
    ///   - names: the chapter names in book order, Chapter 1 first. nil or empty for no name.
    ///   - headings: the book's own headings, in the same order. Shown where there is no name.
    ///   - current: the chapter on screen.
    ///   - reached: the furthest chapter reached. Later ones keep their names and headings hidden.
    static func rows(names: [String?], headings: [String] = [], current: Int, reached: Int) -> [ChapterRow] {
        rows(names: names, headings: headings) { number in
            if number == current { return .current }
            return number <= max(reached, current) ? .read : .later
        }
    }

    private static func rows(names: [String?], headings: [String], state: (Int) -> ChapterState) -> [ChapterRow] {
        names.enumerated().map { index, name in
            let number = index + 1
            let state = state(number)
            let shown = name?.trimmingCharacters(in: .whitespacesAndNewlines)
            var row = ChapterRow(
                number: number,
                state: state,
                name: state == .later || shown?.isEmpty != false ? nil : shown
            )
            if state != .later, row.name == nil, headings.indices.contains(index), !headings[index].isEmpty {
                row.heading = headings[index]
            }
            return row
        }
    }
}
