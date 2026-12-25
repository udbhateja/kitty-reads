import Foundation

/// For previews and tests of the quiz. Gives the same five questions every time, or fails.
nonisolated struct FakeQuizService: QuizService {
    var result: Result<[QuizQuestion], AppError> = .success(FakeQuizService.sampleQuiz)
    /// Waits this long first, to show "Making 5 questions".
    var delay: Duration = .zero

    func makeQuiz(language: AILanguage, from book: QuizBook) async throws -> [QuizQuestion] {
        if delay > .zero {
            try await Task.sleep(for: delay)
        }
        return try result.get()
    }

    /// Hindi questions about Chapters 1 and 2 of The Hound of the Baskervilles, from the design.
    static let sampleQuiz = [
        QuizQuestion(
            question: "Pichhli raat Holmes ke ghar aaya mehmaan kya bhool gaya tha?",
            choices: ["Apni topi", "Apni chhadi", "Apni ghadi", "Ek purani chitthi"],
            right: 1,
            quote: BookPassage(chapter: 1, text: "I stood upon the hearth-rug and picked up the stick which our visitor had left behind him the night before.")
        ),
        QuizQuestion(
            question: "Dr. Mortimer ki chhadi kis naam se jaani jaati hai?",
            choices: ["Malacca cane", "Devon staff", "Penang lawyer", "Irish blackthorn"],
            right: 2,
            quote: BookPassage(chapter: 1, text: "It was a fine, thick piece of wood, bulbous-headed, of the sort which is known as a “Penang lawyer.”")
        ),
        QuizQuestion(
            question: "Dr. Mortimer ki manuscript kis saal ki thi?",
            choices: ["1642", "1884", "1842", "1742"],
            right: 3,
            quote: BookPassage(chapter: 2, text: "“The exact date is 1742.”")
        ),
        QuizQuestion(
            question: "Sir Charles roz raat sone se pehle kahan tehalte the?",
            choices: ["Moor par", "Yew alley mein", "Gaon ki sadak par", "Hall ke baagh mein"],
            right: 1,
            quote: BookPassage(chapter: 2, text: "…every night before going to bed of walking down the famous yew alley…")
        ),
        QuizQuestion(
            question: "Sir Charles ki body ke paas kiske pairon ke nishaan the?",
            choices: ["Ek aadmi ke", "Ek bahut bade hound ke", "Ek aurat ke", "Kisi ke nahi"],
            right: 1,
            quote: BookPassage(chapter: 2, text: "“Mr. Holmes, they were the footprints of a gigantic hound!”")
        ),
    ]
}
