import Foundation
import Observation
import OSLog

/// Why a quiz didn't come, in the words the screen shows (DESIGN.md, Quiz).
nonisolated enum QuizFailure: Equatable, Sendable {
    /// "That didn't work." with "Try again".
    case didntWork
    /// "No internet. You need it to make the questions." with "Try again".
    case noInternet
    /// The daily limit strip, with no button. Making a quiz counts as one AI question.
    case dailyLimit

    init(_ error: AppError) {
        switch error {
        case .server(status: 429): self = .dailyLimit
        case .noInternet: self = .noInternet
        default: self = .didntWork
        }
    }
}

/// One quiz: 5 questions from the finished chapters, the reader's answers and the score.
///
/// All 5 questions come in one go, so once they are here the quiz needs no internet.
/// The spoiler rule: `QuizBook` sends only finished chapters, and `QuizService` checks the rest.
@MainActor
@Observable
final class QuizModel {
    enum Phase: Equatable {
        /// "Making 5 questions from Chapters 1 and 2", with still paper shapes.
        case making
        case failed(QuizFailure)
        /// A question is on screen.
        case asking
        case scored
    }

    let book: ReaderBook
    /// The quiz uses Chapters 1 to this one. 1 or more: with nothing finished there is no quiz.
    let finishedChapter: Int
    private(set) var phase: Phase = .making
    private(set) var questions: [QuizQuestion] = []
    /// The question on screen, from 0.
    private(set) var index = 0
    /// The choice the reader tapped for each question so far.
    private(set) var picks: [Int] = []
    /// Set from the phone's network status. Only needed to make the questions.
    var isOnline = true

    private let service: any QuizService
    private let loadIndex: @Sendable (URL) async throws -> BookIndex
    private let language: @Sendable () -> AILanguage
    private let dailyLimit: DailyLimit
    private var quizBook: QuizBook?
    private var isMaking = false

    private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Quiz")

    init(
        book: ReaderBook,
        finishedChapter: Int,
        service: any QuizService,
        loadIndex: @escaping @Sendable (URL) async throws -> BookIndex = { try await BookIndex.load($0) },
        language: @escaping @Sendable () -> AILanguage = { LastChatLanguage().language },
        dailyLimit: DailyLimit = DailyLimit()
    ) {
        self.book = book
        self.finishedChapter = max(1, finishedChapter)
        self.service = service
        self.loadIndex = loadIndex
        self.language = language
        self.dailyLimit = dailyLimit
    }

    // MARK: What the screen shows

    var question: QuizQuestion? {
        guard phase == .asking, questions.indices.contains(index) else { return nil }
        return questions[index]
    }

    /// The reader's choice for the question on screen, once tapped.
    var picked: Int? { picks.indices.contains(index) ? picks[index] : nil }
    var isAnswered: Bool { picked != nil }
    var wasRight: Bool { picked != nil && picked == question?.right }
    var isLastQuestion: Bool { index == questions.count - 1 }
    var score: Int { zip(picks, questions).count { $0 == $1.right } }

    /// "Chapters 1 and 2".
    var chaptersText: String { QuizWords.chapters(upTo: finishedChapter) }
    /// "Question 2 of 5".
    var progressText: String { QuizWords.progress(question: index + 1, of: questions.count) }
    /// Each question fills one fifth of the bar (a quarter in a quiz of 4).
    var progress: Double { questions.isEmpty ? 0 : Double(index + 1) / Double(questions.count) }
    var makingText: String { QuizWords.making(upTo: finishedChapter) }
    var scoreSource: String { QuizWords.scoreSource(upTo: finishedChapter, title: book.title) }

    /// Going back and opening the quiz again keeps a quiz that is under way,
    /// so it doesn't use another of the day's AI questions.
    var canResume: Bool { phase == .asking }

    // MARK: Answering

    /// One tap answers. After that, no choice can be tapped.
    func pick(_ choice: Int) {
        guard let question, !isAnswered, question.choices.indices.contains(choice) else { return }
        picks.append(choice)
    }

    /// "Next question", or "See my score" on the last one. Waits for an answer.
    func next() {
        guard phase == .asking, isAnswered else { return }
        if isLastQuestion {
            phase = .scored
        } else {
            index += 1
        }
    }

    // MARK: Making the questions

    /// Makes 5 questions. Opening the quiz, "Try again" and "New questions" call it.
    /// Each quiz the server makes counts as one of the day's AI questions.
    func make() async {
        guard !isMaking else { return }
        isMaking = true
        defer { isMaking = false }

        questions = []
        picks = []
        index = 0
        // No call when it can't work, so no AI question is used up.
        if dailyLimit.isReached {
            phase = .failed(.dailyLimit)
            return
        }
        if !isOnline {
            phase = .failed(.noInternet)
            return
        }
        phase = .making

        do {
            let book = try await quizBook()
            let made = try await service.makeQuiz(language: language(), from: book)
            guard (QuizRules.fewestQuestions...QuizRules.questions).contains(made.count) else { throw AppError.badReply }
            questions = made
            phase = .asking
        } catch is CancellationError {
            // The reader left. Nothing to show.
        } catch {
            let failure = QuizFailure(AppError.from(error))
            if failure == .dailyLimit { dailyLimit.reached() }
            Self.log.error("No quiz for \(self.book.id, privacy: .public): \(error)")
            phase = .failed(failure)
        }
    }

    /// The finished chapters, read once. If reading failed, "Try again" reads them again.
    private func quizBook() async throws -> QuizBook {
        if let quizBook { return quizBook }
        let index = try await loadIndex(book.file)
        let made = await QuizBook.make(index, finishedChapter: finishedChapter)
        quizBook = made
        return made
    }
}
