import Foundation

/// A book ready for questions: its details, split into passages.
///
/// Build it once per book with `load(_:with:)`. Reading and splitting a whole
/// book takes a moment, so it runs off the main actor.
nonisolated struct BookIndex: Sendable {
    let title: String
    let author: String?
    /// Such as "English". The search text is in this language.
    let language: String
    let passages: PassageFinder

    init(_ book: BookText) {
        // Cut to what the server takes, so a long title doesn't turn every question away.
        title = book.title.prefix(utf16: ServerLimits.bookTitle)
        author = book.author.map { $0.prefix(utf16: ServerLimits.author) }
        language = book.language
        passages = PassageFinder(chapters: book.chapters)
    }

    /// Reads the downloaded EPUB on the phone and splits it into passages.
    @concurrent
    static func load(_ file: URL, with loader: any BookTextLoader = ReadiumBookTextLoader()) async throws -> BookIndex {
        BookIndex(try await loader.text(of: file))
    }
}

/// One earlier message in the chat. Field names match the server's `history`.
nonisolated struct ChatTurn: Encodable, Equatable, Sendable {
    enum From: String, Encodable, Sendable {
        case reader
        case member
    }

    let from: From
    let text: String
}

/// A question for the AI member, and how far the reader is.
nonisolated struct ReaderQuestion: Equatable, Sendable {
    /// What the reader typed or said, in any of the 11 languages.
    /// Cut to `ServerLimits.question` before it is sent; the chat screen should stop typing there.
    let text: String
    /// `ChapterProgress.reached`. Nothing after this chapter is ever sent.
    let reachedChapter: Int
    /// `ChapterProgress.spot`: how far into the reached chapter, when its file holds several.
    var reachedSpot: [String]?
    /// The line the reader selected in the book, with its chapter.
    /// Left out if it is after `reachedChapter`.
    var selectedLine: BookPassage?
    /// Earlier messages in this chat, oldest first. Only the last `ServerLimits.historyTurns` are sent.
    var history: [ChatTurn] = []
    /// The language hear-question found, when the reader talked instead of typing.
    var spokenLanguage: AILanguage?
    /// A question about the whole story so far, like the chat's first suggestions.
    /// Then passages are spread over the reached chapters instead of searched for.
    var wantsOverview = false
    /// Ask AI in a club chat: the server also posts the answer there, as this AI member's message.
    var club: ClubAskTarget?
}

/// The AI member's answer, checked and ready to show. The chat saves it on the phone.
nonisolated struct MemberAnswer: Codable, Equatable, Sendable {
    let kind: AskReply.Kind
    /// In English letters, for the chat.
    let text: String
    /// In the language's own letters, only for the voice. Never shown.
    let voiceText: String
    /// The language the reader asked in. `text` and `voiceText` are in it.
    let language: AILanguage
    /// The book line behind the answer, with its chapter. Only for `.answer`.
    let quote: AskReply.Quote?
    /// Two questions the reader could ask next, or none. Then hide them.
    let suggestions: [String]
}

/// Answers questions about the book. The live one asks our server; a fake in tests and previews.
protocol AnswerService: Sendable {
    /// Throws `AppError`: `.badReply` when the answer was not usable,
    /// `.server(status: 429)` when the day's AI questions are used up, `.noInternet` when offline.
    func answer(_ question: ReaderQuestion, in book: BookIndex) async throws -> MemberAnswer
}

/// Asks our server, which asks Sarvam. Each question makes two calls, and the server
/// counts each one against its own daily limit:
/// 1. translate-question finds the language and puts the question into the book's language;
/// 2. the app picks passages from chapters the reader has reached;
/// 3. ask answers from those passages.
///
/// No retry here: the server already tries a bad reply twice.
nonisolated struct ServerAnswerService: AnswerService {
    let server: any EdgeFunctionService

    func answer(_ question: ReaderQuestion, in book: BookIndex) async throws -> MemberAnswer {
        // Everything is cut to the server's limits first. Text over a limit would be turned
        // away with a 400, after translate-question had already used one of the day's AI questions.
        let reached = max(1, question.reachedChapter)
        let text = question.text.prefix(utf16: ServerLimits.question)
        let history = question.history
            .filter { !$0.text.isBlank } // The server turns away an empty message.
            .suffix(ServerLimits.historyTurns)
            .map { ChatTurn(from: $0.from, text: $0.text.prefix(utf16: ServerLimits.historyText)) }
        // The spoiler rule: a line from a later chapter is never sent.
        let selectedLine = question.selectedLine.flatMap { line in
            (1...reached).contains(line.chapter) && !line.text.isBlank
                ? BookPassage(chapter: line.chapter, text: line.text.prefix(utf16: ServerLimits.passage))
                : nil
        }

        // With no text at all from where the reader is, the AI member could only say the book
        // doesn't tell. The app says why instead, and uses none of the day's AI questions.
        guard selectedLine != nil || book.passages.knowsSomething(reachedChapter: reached, spot: question.reachedSpot) else {
            throw AppError.nothingReadYet
        }

        let translated = try await server.call(
            "translate-question",
            body: TranslateRequest(
                bookTitle: book.title,
                bookLanguage: book.language,
                question: text,
                spokenLanguage: question.spokenLanguage,
                history: history
            ),
            as: TranslatedQuestion.self
        )

        // The spoiler rule, in code, before the request: passages only from chapters 1...reached.
        // PassageFinder already drops later chapters; this keeps the rule next to the request too.
        let query = [translated.searchText, text, selectedLine?.text].compactMap(\.self).joined(separator: " ")
        let found = question.wantsOverview
            ? book.passages.overview(reachedChapter: reached, spot: question.reachedSpot)
            : book.passages.best(
                for: query,
                reachedChapter: reached,
                spot: question.reachedSpot,
                keeping: selectedLine
            )
        let passages = found.filter { $0.chapter <= reached }

        let reply = try await server.call(
            "ask",
            body: AskRequest(
                bookTitle: book.title,
                author: book.author,
                chapter: reached,
                language: translated.language,
                question: text,
                selectedLine: selectedLine,
                passages: passages,
                history: history,
                club: question.club
            ),
            as: AskReply.self
        )
        do {
            try reply.check(readerChapter: reached, language: translated.language)
        } catch {
            throw AppError.from(error)
        }

        return MemberAnswer(
            kind: reply.kind,
            text: reply.answer,
            voiceText: reply.voiceText,
            language: translated.language,
            quote: reply.quote,
            suggestions: reply.suggestions
        )
    }
}

// MARK: - Server shapes

// Field names match `supabase/functions/translate-question/index.ts`
// and `supabase/functions/ask/index.ts`. Don't change one side without the other.

private nonisolated struct TranslateRequest: Encodable, Sendable {
    let bookTitle: String
    let bookLanguage: String
    let question: String
    let spokenLanguage: AILanguage?
    let history: [ChatTurn]
}

/// What translate-question returns: `{ "language": "hi-IN", "searchText": "..." }`.
nonisolated struct TranslatedQuestion: CheckedReply, Equatable {
    /// The language to reply in.
    let language: AILanguage
    /// The question in the book's language, for the search. Never shown.
    let searchText: String

    func check() throws {
        if searchText.isBlank {
            throw ReplyCheckError(reason: "searchText is empty")
        }
    }
}

private nonisolated struct AskRequest: Encodable, Sendable {
    let bookTitle: String
    let author: String?
    /// The reader's reached chapter. The server turns away any passage after it.
    let chapter: Int
    let language: AILanguage
    let question: String
    let selectedLine: BookPassage?
    let passages: [BookPassage]
    let history: [ChatTurn]
    /// Only for Ask AI in a club. Left out of the JSON otherwise.
    let club: ClubAskTarget?
}
