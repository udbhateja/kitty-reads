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

    var id: Int { number }

    /// What VoiceOver reads for the row.
    /// "Chapter 1, The Curse", "Chapter 3, name hidden", or "Chapter 4" with no name.
    /// The view adds the selected trait to the current row.
    var voiceOverText: String {
        if state == .later { return "Chapter \(number), name hidden" }
        guard let name else { return "Chapter \(number)" }
        return "Chapter \(number), \(name)"
    }

    /// The rows for a book.
    /// - Parameters:
    ///   - names: the chapter names in book order, Chapter 1 first. nil or empty for no name.
    ///   - progress: where the reader is.
    static func rows(names: [String?], progress: ChapterProgress) -> [ChapterRow] {
        names.enumerated().map { index, name in
            let number = index + 1
            let state = progress.state(of: number)
            let shown = name?.trimmingCharacters(in: .whitespacesAndNewlines)
            return ChapterRow(
                number: number,
                state: state,
                name: state == .later || shown?.isEmpty != false ? nil : shown
            )
        }
    }
}
