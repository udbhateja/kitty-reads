import Foundation

/// The message that asks before a jump ahead, for a later chapter tapped in the list.
/// Words agreed with Uday (ticket 3.4).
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
        self.init(tapped: chapter, current: progress.open, reached: progress.reached)
    }

    /// nil when the tapped chapter is already reached: open it with no message.
    /// - Parameters:
    ///   - current: the chapter on screen now.
    ///   - reached: the furthest chapter reached.
    init?(tapped chapter: Int, current: Int, reached: Int) {
        guard chapter > reached else { return nil }
        from = current
        to = chapter
        unlocks = (reached + 1)...chapter
    }

    /// "Go to Chapter 5?"
    var title: String { "Go to Chapter \(to)?" }

    /// "Everything before it counts as read. Your AI members and your club may give away what happens."
    /// - Parameters:
    ///   - inClub: the book is a club book.
    ///   - aiMemberCount: with one AI member the text says "AI member".
    func text(inClub: Bool, aiMemberCount: Int) -> String {
        let members = aiMemberCount == 1 ? "Your AI member" : "Your AI members"
        let who = inClub ? "\(members) and your club" : members
        return "Everything before it counts as read. \(who) may give away what happens."
    }

    /// "Go to Chapter 5"
    var goButton: String { "Go to Chapter \(to)" }

    /// "Stay on Chapter 2"
    var stayButton: String { "Stay on Chapter \(from)" }
}

/// A link in the book that takes the reader further on. It asks first.
/// The words name no chapter, because a link's chapter number isn't always right.
nonisolated struct LinkOffer: Sendable, Equatable {
    /// Where the link goes.
    let href: String
    let chapter: Int

    static let title = "Jump ahead?"
    static let text = "Everything before this counts as read. The AI members may give away what happens."
    static let goButton = "Jump ahead"
    static let stayButton = "Stay here"
}
