import Foundation

/// Which chapter scene a book gets: mystery, love story, or "No scene".
///
/// Picked from the subjects in the book's own EPUB, which Gutenberg writes,
/// like "Detective and mystery stories" or "Love stories". They are read on
/// the phone, with no internet (agreed with Uday, 25 Dec 2026).
nonisolated enum BookScene: Sendable, Equatable {
    case mystery
    case loveStory
    /// "No scene": plain paper layers.
    case plain

    /// A mystery or detective subject gives `.mystery`, a love subject gives
    /// `.loveStory`, anything else `.plain`. Mystery wins when a book has both.
    init(subjects: [String]) {
        let words = Set(subjects.flatMap { $0.lowercased().split { !$0.isLetter }.map(String.init) })
        if !words.isDisjoint(with: ["mystery", "mysteries", "detective", "detectives"]) {
            self = .mystery
        } else if !words.isDisjoint(with: ["love", "lovers"]) {
            self = .loveStory
        } else {
            self = .plain
        }
    }
}
