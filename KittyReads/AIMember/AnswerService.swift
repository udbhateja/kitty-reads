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
        title = book.title
        author = book.author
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
    /// What the reader typed or said, in any of the 11 languages. Up to 1,000 characters.
    let text: String
    /// `ChapterProgress.reached`. Nothing after this chapter is ever sent.
    let reachedChapter: Int
    /// The line the reader selected in the book, with its chapter.
    /// Left out if it is after `reachedChapter`.
    var selectedLine: BookPassage?
    /// Earlier messages in this chat, oldest first. Only the last 6 are sent.
    var history: [ChatTurn] = []
    /// The language hear-question found, when the reader talked instead of typing.
    var spokenLanguage: AILanguage?
}

/// The AI member's answer, checked and ready to show.
nonisolated struct MemberAnswer: Equatable, Sendable {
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

    /// The server takes up to 6 earlier messages, each up to 2,000 characters.
    static let historyLimit = 6
    static let historyTextLimit = 2000
    /// The server takes a selected line of up to 2,500 characters.
    static let selectedLineLimit = 2500

    func answer(_ question: ReaderQuestion, in book: BookIndex) async throws -> MemberAnswer {
        let reached = max(1, question.reachedChapter)
        let history = question.history.suffix(Self.historyLimit).map {
            ChatTurn(from: $0.from, text: String($0.text.prefix(Self.historyTextLimit)))
        }
        // The spoiler rule: a line from a later chapter is never sent.
        let selectedLine = question.selectedLine.flatMap { line in
            (1...reached).contains(line.chapter)
                ? BookPassage(chapter: line.chapter, text: String(line.text.prefix(Self.selectedLineLimit)))
                : nil
        }

        let translated = try await server.call(
            "translate-question",
            body: TranslateRequest(
                bookTitle: book.title,
                bookLanguage: book.language,
                question: question.text,
                spokenLanguage: question.spokenLanguage,
                history: history
            ),
            as: TranslatedQuestion.self
        )

        // The spoiler rule, in code, before the request: passages only from chapters 1...reached.
        // PassageFinder already drops later chapters; this keeps the rule next to the request too.
        let query = [translated.searchText, question.text, selectedLine?.text].compactMap(\.self).joined(separator: " ")
        let passages = book.passages.best(for: query, reachedChapter: reached).filter { $0.chapter <= reached }

        let reply = try await server.call(
            "ask",
            body: AskRequest(
                bookTitle: book.title,
                author: book.author,
                chapter: reached,
                language: translated.language,
                question: question.text,
                selectedLine: selectedLine,
                passages: passages,
                history: history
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
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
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
}
