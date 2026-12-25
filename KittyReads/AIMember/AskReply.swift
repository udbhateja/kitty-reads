import Foundation

/// What the `ask` Edge Function returns. Field names match
/// `supabase/functions/ask/index.ts`. Don't change one side without the other.
///
///   { "kind": "answer", "answer": "...", "voiceText": "...",
///     "quote": { "chapter": 1, "text": "..." }, "suggestions": ["...", "..."] }
///
/// Checks run twice:
/// - `check()` needs nothing else. `fetchChecked` runs it on arrival.
/// - `check(readerChapter:language:)` also needs what the app sent.
///   Call it right after the reply arrives, before showing it.
///
/// The app doesn't retry a bad reply: the server already tried twice,
/// and every call uses one of the reader's daily AI questions.
nonisolated struct AskReply: CheckedReply, Equatable {
    enum Kind: String, Decodable, Sendable {
        /// The passages had the answer.
        case answer
        /// The answer is in a chapter the reader hasn't reached.
        case spoiler
        /// The book doesn't say. The AI doesn't guess.
        case notFound = "not_found"
    }

    struct Quote: Decodable, Equatable, Sendable {
        let chapter: Int
        let text: String
    }

    let kind: Kind
    /// In English letters, for the chat.
    let answer: String
    /// In the language's own letters, only for the voice. Never shown.
    let voiceText: String
    /// Only for `.answer`.
    let quote: Quote?
    /// Two questions, or none when the server dropped bad ones. Then hide them.
    let suggestions: [String]

    /// Bulbul reads at most 2,500 characters. Counted like the server does.
    static let voiceLimit = 2500

    func check() throws {
        if answer.isBlank { throw ReplyCheckError(reason: "answer is empty") }
        if !answer.isEnglishLetters { throw ReplyCheckError(reason: "answer must use English letters") }

        if voiceText.isBlank { throw ReplyCheckError(reason: "voiceText is empty") }
        if voiceText.utf16.count > Self.voiceLimit { throw ReplyCheckError(reason: "voiceText is too long") }

        switch (kind, quote) {
        case (.answer, nil):
            throw ReplyCheckError(reason: "an answer needs a quote")
        case (.answer, let quote?):
            if quote.chapter < 1 { throw ReplyCheckError(reason: "quote chapter must be 1 or more") }
            if quote.text.isBlank { throw ReplyCheckError(reason: "quote is empty") }
        case (_, .some):
            throw ReplyCheckError(reason: "only an answer has a quote")
        case (_, nil):
            break
        }

        if suggestions.count != 0 && suggestions.count != 2 {
            throw ReplyCheckError(reason: "suggestions must be 2 or none")
        }
        for suggestion in suggestions where suggestion.isBlank || !suggestion.isEnglishLetters {
            throw ReplyCheckError(reason: "suggestions must be questions in English letters")
        }
    }

    /// Runs `check()`, then the checks that need what the app sent.
    /// Throws `ReplyCheckError`. Turn it into a message with `AppError.from(_:)`.
    func check(readerChapter: Int, language: AILanguage) throws {
        try check()
        if let quote, quote.chapter > readerChapter {
            throw ReplyCheckError(reason: "quote is from a later chapter")
        }
        if !language.isOwnLetters(voiceText) {
            throw ReplyCheckError(reason: "voiceText is not in \(language.rawValue) letters")
        }
    }
}

private nonisolated extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
