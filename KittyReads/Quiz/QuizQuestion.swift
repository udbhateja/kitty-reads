import Foundation

/// One quiz question, checked and ready to show.
nonisolated struct QuizQuestion: Codable, Equatable, Sendable {
    /// In the language of the last chat, in English letters.
    let question: String
    /// Four answers, in the same language and letters.
    let choices: [String]
    /// The place of the right one in `choices`: 0 to 3.
    let right: Int
    /// The book's own line that proves the right choice, with its chapter.
    let quote: BookPassage

    static let choiceCount = 4

    /// The same question with its choices in `order` (places in `choices`), and `right` moved with them.
    /// An order that isn't 0 to 3 once each keeps the question as it is.
    func inOrder(_ order: [Int]) -> QuizQuestion {
        guard order.sorted() == Array(choices.indices) else { return self }
        return QuizQuestion(
            question: question,
            choices: order.map { choices[$0] },
            right: order.firstIndex(of: right) ?? right,
            quote: quote
        )
    }
}

/// What the `make-quiz` Edge Function returns. Field names match
/// `supabase/functions/make-quiz/index.ts`. Don't change one side without the other.
///
///   { "questions": [{ "question": "...", "choices": ["...", "...", "...", "..."], "right": 1,
///                     "quote": { "chapter": 2, "text": "..." } }] }
///
/// 5 or 6 questions: the app shows 5, and a 6th is a spare in case `LaterNames` drops one.
/// No retry here: the server already tried twice, and every quiz uses one of the day's AI questions.
nonisolated struct QuizReply: CheckedReply, Equatable {
    let questions: [QuizQuestion]

    func check() throws {
        guard (QuizRules.questions...QuizRules.questions + 1).contains(questions.count) else {
            throw ReplyCheckError(reason: "a quiz needs \(QuizRules.questions) questions")
        }
        for question in questions {
            if question.question.isBlank || !question.question.isEnglishLetters {
                throw ReplyCheckError(reason: "a question must be in English letters")
            }
            if question.choices.count != QuizQuestion.choiceCount {
                throw ReplyCheckError(reason: "a question needs 4 choices")
            }
            if question.choices.contains(where: { $0.isBlank || !$0.isEnglishLetters }) {
                throw ReplyCheckError(reason: "choices must be in English letters")
            }
            if !question.choices.indices.contains(question.right) {
                throw ReplyCheckError(reason: "right must be one of the choices")
            }
            if question.quote.chapter < 1 || question.quote.text.isBlank {
                throw ReplyCheckError(reason: "a question needs the book's line")
            }
        }
    }

    /// Runs `check()`, then the spoiler rule: no line from after the finished chapters.
    func check(finishedChapter: Int) throws {
        try check()
        if questions.contains(where: { $0.quote.chapter > finishedChapter }) {
            throw ReplyCheckError(reason: "a line is from a later chapter")
        }
    }
}

/// The quiz's fixed numbers (DESIGN.md, Quiz).
nonisolated enum QuizRules {
    /// Questions in one quiz.
    static let questions = 5
    /// When the spoiler check drops questions, a quiz this short still goes ahead.
    static let fewestQuestions = 3
    /// Passages sent to make one. The server takes up to `ServerLimits.passages`.
    static let passages = 8
}
