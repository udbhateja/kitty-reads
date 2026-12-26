import Foundation

/// The quiz's words (DESIGN.md, Quiz). Every word on the quiz screens stays in English,
/// except the questions and choices.
nonisolated enum QuizWords {
    /// "Chapter 1", "Chapters 1 and 2", "Chapters 1 to 12", like the AI chat's loading text.
    static func chapters(upTo finished: Int) -> String {
        switch finished {
        case ...1: "Chapter 1"
        case 2: "Chapters 1 and 2"
        default: "Chapters 1 to \(finished)"
        }
    }

    /// The button in the chapter list, or nil before Chapter 1 is finished: then there is no quiz.
    static func quizMe(finished: Int) -> String? {
        finished >= 1 ? "Quiz me on \(chapters(upTo: finished))" : nil
    }

    static func making(upTo finished: Int) -> String {
        "Making \(QuizRules.questions) questions from \(chapters(upTo: finished))"
    }

    /// "Question 2 of 5". A quiz has fewer than 5 only when the spoiler check dropped some.
    static func progress(question number: Int, of total: Int = QuizRules.questions) -> String {
        "Question \(number) of \(total)"
    }

    /// Under the score: "From Chapters 1 and 2 of The Hound of the Baskervilles."
    static func scoreSource(upTo finished: Int, title: String) -> String {
        "From \(chapters(upTo: finished)) of \(title)."
    }

    static let title = "Quiz"
    static let right = "Right!"
    static let notRight = "Not this time."
    static let next = "Next question"
    static let seeScore = "See my score"
    static let yourScore = "Your score"
    static let backToBook = "Back to the book"
    static let newQuestions = "New questions"
    static let didntWork = "That didn’t work."
    static let noInternet = "No internet. You need it to make the questions."
    /// A quiz is one of the day's AI questions, so it says the same as the chat.
    @MainActor static var dailyLimit: String { ChatWords.dailyLimit }
    static let tryAgain = "Try again"
}
