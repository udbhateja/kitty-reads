import Foundation

// The club data, as the server sends it. Column names are in snake_case.
// See supabase/migrations for the tables and who can see what.

/// A book club. Every club reads one free book.
nonisolated struct Club: Codable, Sendable, Hashable, Identifiable {
    let id: UUID
    let name: String
    /// 6 letters and numbers, without I, O, 0 and 1.
    let inviteCode: String
    let bookTitle: String
    /// Empty only for an imported book. Clubs use free books for now.
    let gutenbergID: Int?
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, name
        case inviteCode = "invite_code"
        case bookTitle = "book_title"
        case gutenbergID = "gutenberg_id"
        case createdAt = "created_at"
    }
}

/// A person in a club, and where they are in the book.
nonisolated struct ClubMember: Codable, Sendable, Hashable, Identifiable {
    let userID: UUID
    var name: String
    var currentChapter: Int
    /// How far into the current chapter: 0 is the start, 1 is the end.
    var chapterProgress: Double
    let joinedAt: Date

    var id: UUID { userID }
}

/// One chat message. It comes from a person, an AI member, or a person who deleted their account.
nonisolated struct ClubMessage: Codable, Sendable, Hashable, Identifiable {
    let id: Int64
    let clubID: UUID
    /// The friend who wrote it. Empty for an AI member's answer, and once the friend deleted their account.
    let senderID: UUID?
    /// Which AI member answered: 1, 2 or 3. Empty for a friend's message.
    let aiMember: Int?
    let body: String
    /// The chapter the message is about. Readers before it can't see it,
    /// unless it is for everyone. An AI answer carries the chapter of the friend who asked.
    let chapter: Int
    /// Sent to "Everyone": the whole club can read it, whatever their chapter.
    let forEveryone: Bool
    let createdAt: Date

    // Only an AI member's answer has these (ticket 6.5). Only our server writes them.

    /// The friend whose Ask AI question this answers.
    var askedBy: UUID? = nil
    /// The book's own line behind the answer, and its chapter. Empty for "no spoiler" and "not found".
    var quoteText: String? = nil
    var quoteChapter: Int? = nil
    /// The answer in its language's own letters, only for Listen. Never shown.
    var voiceText: String? = nil
    /// The answer's language, which the voice needs.
    var voiceLanguage: AILanguage? = nil

    /// The name of a friend who deleted their account (ticket 11.8). The chat shows "Neha (Deleted)".
    var deletedSenderName: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, body, chapter
        case clubID = "club_id"
        case senderID = "sender_id"
        case aiMember = "ai_member"
        case forEveryone = "for_everyone"
        case createdAt = "created_at"
        case deletedSenderName = "deleted_sender_name"
        case askedBy = "asked_by"
        case quoteText = "quote_text"
        case quoteChapter = "quote_chapter"
        case voiceText = "voice_text"
        case voiceLanguage = "voice_language"
    }

    /// The quoted line, when it is a whole one.
    var quote: AskReply.Quote? {
        guard let quoteText, let quoteChapter, !quoteText.isBlank else { return nil }
        return AskReply.Quote(chapter: quoteChapter, text: quoteText)
    }
}

/// Which club and which AI member an Ask AI question is for. The server posts the answer there.
/// Field names match `supabase/functions/ask/club.ts`.
nonisolated struct ClubAskTarget: Encodable, Equatable, Sendable {
    let clubId: UUID
    let aiMember: Int
}

/// A message from a chapter I haven't reached: who wrote it and its chapter,
/// never its words. The chat shows it as a placeholder line.
/// `id` is the message's own id, so it turns into the real message when I get there.
nonisolated struct HiddenMessage: Codable, Sendable, Hashable, Identifiable {
    let id: Int64
    let clubID: UUID
    /// The friend who wrote it. Empty for an AI member's answer.
    let senderID: UUID?
    /// Which AI member answered: 1, 2 or 3. Empty for a friend's message.
    let aiMember: Int?
    let chapter: Int
    let createdAt: Date
    /// The name of a friend who deleted their account (ticket 11.8).
    var deletedSenderName: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, chapter
        case clubID = "club_id"
        case senderID = "sender_id"
        case aiMember = "ai_member"
        case createdAt = "created_at"
        case deletedSenderName = "deleted_sender_name"
    }
}

/// One line in the chat: a message, or a placeholder for a hidden one.
nonisolated enum ChatItem: Sendable, Hashable, Identifiable {
    case message(ClubMessage)
    case hidden(HiddenMessage)

    var id: Int64 {
        switch self {
        case .message(let message): message.id
        case .hidden(let hidden): hidden.id
        }
    }
}

/// Who can read a message. The "Send to" row in the club chat.
nonisolated enum SendTo: Sendable, Hashable {
    /// Readers on my chapter or later. The default, and the pick after every message.
    case myChapter
    /// Everyone in the club. The message keeps my chapter, but nobody's chat hides it.
    case everyone
}

/// Something that changed in a club while its chat is open.
nonisolated enum ClubChange: Sendable {
    /// Live again, after opening or after the internet came back.
    /// Load the members and messages again, to catch up.
    case connected
    /// A new message I am allowed to see.
    case message(ClubMessage)
    /// A new message from a chapter I haven't reached, without its words.
    case hiddenMessage(HiddenMessage)
    /// A friend moved on in the book.
    case progress(userID: UUID, chapter: Int, chapterProgress: Double)
    /// Someone joined. Load the members again to get their name.
    case memberJoined
}

/// Errors that only the club screens show.
nonisolated enum ClubError: LocalizedError, Equatable {
    case noClubWithCode(String)

    var errorDescription: String? {
        switch self {
        case .noClubWithCode(let code): "No club has the code “\(code)”."
        }
    }
}
