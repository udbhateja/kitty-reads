import Foundation

/// What is at the end of the AI chat. When it changes, the chat scrolls.
nonisolated struct ChatScrollKey: Equatable, Sendable {
    let entries: Int
    /// The last entry: "waiting", "failed", "answered" or "none".
    let status: String
    let note: String
    let voiceProblem: String
}

/// Where the AI chat scrolls when something new shows at its end.
nonisolated enum ChatScroll: Equatable, Sendable {
    /// The end of the chat: a new question, "Looking in…", a note.
    case end
    /// The last question at the top of the chat, with its new answer under it, so a long
    /// answer is read from its start (ticket 3.9). A short one still ends up with the end
    /// on screen, because the chat can't scroll past its end.
    case lastQuestion

    static func target(from old: ChatScrollKey, to new: ChatScrollKey) -> ChatScroll {
        let justAnswered = new.entries == old.entries && new.status == "answered" && old.status != "answered"
        return justAnswered ? .lastQuestion : .end
    }
}
