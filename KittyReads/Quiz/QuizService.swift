import Foundation

/// Makes quizzes. The live one asks our server; a fake in tests and previews.
nonisolated protocol QuizService: Sendable {
    /// Five questions from the finished chapters, in `language`, in English letters.
    /// Three or four when the spoiler check dropped some.
    /// Throws `AppError`: `.badReply` when the questions were not usable,
    /// `.server(status: 429)` when the day's AI questions are used up, `.noInternet` when offline.
    func makeQuiz(language: AILanguage, from book: QuizBook) async throws -> [QuizQuestion]
}

/// Asks our server, which asks Sarvam. One quiz is one call, and counts as one AI question.
/// No retry here: the server already tries a bad reply twice.
nonisolated struct ServerQuizService: QuizService {
    let server: any EdgeFunctionService
    /// Picks the passages. Tests pass their own.
    var pickPassages: @Sendable (QuizBook) -> [BookPassage] = { $0.pickPassages() }
    /// The order the 4 choices are shown in, as places in the server's list. Tests pass their own.
    var order: @Sendable () -> [Int] = { Array(0..<QuizQuestion.choiceCount).shuffled() }

    func makeQuiz(language: AILanguage, from book: QuizBook) async throws -> [QuizQuestion] {
        let finished = book.finishedChapter
        // The spoiler rule, in code, before the request: passages only from finished chapters.
        let passages = pickPassages(book).filter { (1...max(1, finished)).contains($0.chapter) && !$0.text.isBlank }
        guard finished >= 1, !passages.isEmpty else { throw AppError.badReply }

        let reply = try await server.call(
            "make-quiz",
            body: QuizRequest(
                bookTitle: book.title,
                author: book.author,
                finishedChapter: finished,
                language: language,
                passages: passages
            ),
            as: QuizReply.self
        )
        do {
            try reply.check(finishedChapter: finished)
        } catch {
            throw AppError.from(error)
        }

        // The spoiler rule again, after the reply: no name that only later chapters use.
        // If it drops too many, a shorter quiz is better than none.
        let kept = reply.questions.filter { book.laterNames.found(in: $0) == nil }
        guard kept.count >= QuizRules.fewestQuestions else { throw AppError.badReply }
        // The AI tends to put the right choice first. The server shuffles too; this makes sure.
        return kept.prefix(QuizRules.questions).map { $0.inOrder(order()) }
    }
}

/// Field names match `supabase/functions/make-quiz/index.ts`. Don't change one side without the other.
private nonisolated struct QuizRequest: Encodable, Sendable {
    let bookTitle: String
    let author: String?
    /// The server turns away any passage after it.
    let finishedChapter: Int
    let language: AILanguage
    let passages: [BookPassage]
}
