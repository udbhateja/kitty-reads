import Foundation

/// The skip message, for a reader who taps a later chapter in the list.
/// Words are Version A in DESIGN.md (Reader, Skip message words).
///
/// Going is never blocked. The message only says what gets unlocked.
nonisolated struct SkipOffer: Sendable, Equatable {
    /// The chapter on screen now.
    let from: Int
    /// The tapped chapter.
    let to: Int
    /// The chapters that open up: after `reached`, up to and including `to`.
    let unlocks: ClosedRange<Int>

    /// nil when the tapped chapter is already reached: open it with no message.
    init?(tapped chapter: Int, progress: ChapterProgress) {
        guard chapter > progress.reached else { return nil }
        from = progress.open
        to = chapter
        unlocks = (progress.reached + 1)...chapter
    }

    /// "Go to Chapter 5?"
    var title: String { "Go to Chapter \(to)?" }

    /// "This unlocks all chapters up to Chapter 5. Your AI members and your club may talk about them."
    /// - Parameters:
    ///   - inClub: the book is a club book.
    ///   - aiMemberCount: with one AI member the text says "AI member".
    func text(inClub: Bool, aiMemberCount: Int) -> String {
        let members = aiMemberCount == 1 ? "Your AI member" : "Your AI members"
        let who = inClub ? "\(members) and your club" : members
        return "This unlocks all chapters up to Chapter \(to). \(who) may talk about them."
    }

    /// "Go to Chapter 5"
    var goButton: String { "Go to Chapter \(to)" }

    /// "Stay on Chapter 2"
    var stayButton: String { "Stay on Chapter \(from)" }
}
