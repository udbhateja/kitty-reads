import Foundation
import Testing
@testable import KittyReads

/// Tickets 7.1.1 and 7.1: the quiz. Everything runs against fakes: no Sarvam calls.

// MARK: - Finished chapters

struct FinishedChapterTests {
    @Test func newBookHasNothingFinished() {
        #expect(ChapterProgress().finished == 0)
    }

    @Test func movingOnFinishesTheChaptersBefore() {
        var progress = ChapterProgress()
        progress.go(to: 2)
        #expect(progress.finished == 1)
        // Skipping ahead unlocks every chapter before, so they count as finished too.
        progress.go(to: 5)
        #expect(progress.finished == 4)
    }

    @Test func goingBackKeepsFinished() {
        var progress = ChapterProgress(reached: 4, open: 4)
        progress.go(to: 1)
        #expect(progress.finished == 3)
    }

    @Test func reachingTheEndFinishesTheChapter() {
        var progress = ChapterProgress(reached: 2, open: 2)
        let first = progress.finish(2)
        let again = progress.finish(2)
        let earlier = progress.finish(1)
        #expect(first)
        #expect(!again)
        #expect(!earlier)
        #expect(progress.finished == 2)
    }

    @Test func aChapterAfterReachedCantBeFinished() {
        var progress = ChapterProgress(reached: 2, open: 2)
        progress.finish(5)
        #expect(progress.finished == 2)
    }

    @Test func oldSavedFilesCountChaptersBeforeReached() throws {
        let old = try JSONDecoder().decode(ChapterProgress.self, from: Data(#"{"reached":3,"open":2}"#.utf8))
        #expect(old.finished == 2)
        let saved = try JSONDecoder().decode(ChapterProgress.self, from: JSONEncoder().encode(ChapterProgress(reached: 3, open: 3, finished: 3)))
        #expect(saved.finished == 3)
        let broken = try JSONDecoder().decode(ChapterProgress.self, from: Data(#"{"reached":2,"open":2,"finished":9}"#.utf8))
        #expect(broken.finished == 2)
    }
}

struct ChapterEndTests {
    private let chapters = FakeBookOpener.sampleChapters

    @Test(arguments: [
        ("ch1.xhtml", 0.99, 1),
        ("ch1.xhtml#c1", 1.0, 1),
        ("ch1.xhtml", 0.5, nil),
        ("ch2.xhtml", 0.97, nil),
        ("ch3.xhtml", 1.0, 3),
        ("license.xhtml", 0.0, 3), // past the last chapter
        ("title.xhtml", 1.0, nil),
        ("contents.xhtml", 1.0, nil),
        ("other.xhtml", 1.0, nil),
    ] as [(String, Double, Int?)])
    func endOfChapter(href: String, bottom: Double, chapter: Int?) {
        #expect(chapters.chapterEnded(at: href, bottom: bottom) == chapter)
    }

    @Test func aChapterInTwoFilesEndsInItsLastFile() {
        let chapters = BookChapters(
            readingOrder: ["ch1.xhtml", "ch2a.xhtml", "ch2b.xhtml", "ch3.xhtml"],
            tableOfContents: [
                .init(title: "Chapter 1", href: "ch1.xhtml"),
                .init(title: "Chapter 2", href: "ch2a.xhtml"),
                .init(title: "Chapter 3", href: "ch3.xhtml"),
            ],
            bookTitle: nil
        )
        #expect(chapters.chapterEnded(at: "ch2a.xhtml", bottom: 1) == nil)
        #expect(chapters.chapterEnded(at: "ch2b.xhtml", bottom: 0.99) == 2)
    }
}

@MainActor
struct ReaderFinishedTests {
    private let folder = URL.temporaryDirectory
        .appending(path: "QuizReaderTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func model() -> ReaderModel {
        ReaderModel(
            book: FakeBookOpener.sampleBook,
            opener: FakeBookOpener(),
            places: ReadingPlaceStore(folder: folder),
            chapterStore: ChapterProgressStore(folder: folder)
        )
    }

    @Test func seeingTheEndOfAChapterFinishesItAndSavesIt() async {
        let reader = model()
        await reader.open()
        #expect(reader.finishedChapter == 0)

        reader.showedBottom(of: "ch1.xhtml", at: 0.4)
        #expect(reader.finishedChapter == 0)
        reader.showedBottom(of: "ch1.xhtml", at: 1)
        #expect(reader.finishedChapter == 1)
        await reader.saved()

        let again = model()
        await again.open()
        #expect(again.finishedChapter == 1)
        #expect(again.reachedChapter == 1)
    }

    @Test func goingToTheNextChapterFinishesTheOneBefore() async {
        let reader = model()
        await reader.open()
        reader.go(toChapter: 3)
        #expect(reader.finishedChapter == 2)
    }

    /// The end of a chapter the reader hasn't reached yet can't show, but if it did, it wouldn't count.
    @Test func theEndOfALaterChapterDoesntCount() async {
        let reader = model()
        await reader.open()
        reader.showedBottom(of: "ch3.xhtml", at: 1)
        #expect(reader.finishedChapter == 1)
    }
}

// MARK: - Words

struct QuizWordsTests {
    @Test func chapters() {
        #expect(QuizWords.chapters(upTo: 1) == "Chapter 1")
        #expect(QuizWords.chapters(upTo: 2) == "Chapters 1 and 2")
        #expect(QuizWords.chapters(upTo: 12) == "Chapters 1 to 12")
    }

    @Test func noQuizButtonBeforeChapterOneIsFinished() {
        #expect(QuizWords.quizMe(finished: 0) == nil)
        #expect(QuizWords.quizMe(finished: 1) == "Quiz me on Chapter 1")
        #expect(QuizWords.quizMe(finished: 3) == "Quiz me on Chapters 1 to 3")
    }

    @Test func otherWords() {
        #expect(QuizWords.making(upTo: 2) == "Making 5 questions from Chapters 1 and 2")
        #expect(QuizWords.progress(question: 2) == "Question 2 of 5")
        #expect(QuizWords.progress(question: 2, of: 4) == "Question 2 of 4")
        #expect(QuizWords.scoreSource(upTo: 2, title: "The Hound of the Baskervilles")
            == "From Chapters 1 and 2 of The Hound of the Baskervilles.")
    }
}

// MARK: - Picking passages and later names

struct QuizBookTests {
    @Test(arguments: [1, 2])
    func onlyFinishedChaptersArePicked(finished: Int) async throws {
        let book = QuizBook(try await BookIndex.load(ThreeChapterBook.file), finishedChapter: finished)
        #expect(!book.passages.isEmpty)
        #expect(book.passages.allSatisfy { $0.chapter <= finished })
        #expect(book.pickPassages().allSatisfy { $0.chapter <= finished })
    }

    /// A file that holds several chapters counts only once it is read to its end.
    @Test func aSharedFileStillBeingReadGivesNothing() {
        let index = BookIndex(BookText(title: "T", author: nil, language: "English", chapters: [
            ChapterText(chapter: 1, text: "Read to the end."),
            ChapterText(chapter: 2, holdsSeveral: true, text: "Still being read."),
        ]))
        #expect(QuizBook(index, finishedChapter: 1).passages.map(\.chapter) == [1])
    }

    @Test func passagesAreSpreadInBookOrder() {
        let chapters = (1...4).map { chapter in
            ChapterText(chapter: chapter, text: (1...6).map { "Chapter \(chapter) paragraph \($0). " + String(repeating: "Words here. ", count: 60) }.joined(separator: "\n\n"))
        }
        let index = BookIndex(BookText(title: "Long Book", author: nil, language: "English", chapters: chapters))
        let book = QuizBook(index, finishedChapter: 3)

        let first = book.pickPassages(count: 4) { $0.lowerBound }
        #expect(first.count == 4)
        #expect(first.first == book.passages.first)
        #expect(first.map(\.chapter) == first.map(\.chapter).sorted())
        #expect(Set(first.map(\.chapter)) == [1, 2, 3])

        let last = book.pickPassages(count: 4) { $0.upperBound - 1 }
        #expect(last.last == book.passages.last)
        #expect(first != last)
    }

    @Test func neverMoreThanTheServerTakes() {
        let chapters = [ChapterText(chapter: 1, text: (1...40).map { "Paragraph \($0). " + String(repeating: "Words. ", count: 120) }.joined(separator: "\n\n"))]
        let book = QuizBook(BookIndex(BookText(title: "T", author: nil, language: "English", chapters: chapters)), finishedChapter: 1)
        #expect(book.pickPassages(count: 50).count == ServerLimits.passages)
        #expect(book.pickPassages().count == QuizRules.passages)
    }

    @Test func laterNamesAreOnlyInLaterChapters() async throws {
        let book = QuizBook(try await BookIndex.load(ThreeChapterBook.file), finishedChapter: 2)
        #expect(book.laterNames.found(in: question("Who is Kesh?")) == "Kesh")
        #expect(book.laterNames.found(in: question("Who left the lantern?", choices: ["Mira", "kesh", "Arun", "A cat"])) == "kesh")
        // Mira and Arun are in the finished chapters. Words in Hindi are not names in the book.
        #expect(book.laterNames.found(in: question("Mira ne kaunsa darwaza chuna?", choices: ["Neela", "Hara", "Laal", "Arun ka"])) == nil)
        // Once Chapter 3 is finished, Kesh is fine.
        let all = QuizBook(try await BookIndex.load(ThreeChapterBook.file), finishedChapter: 3)
        #expect(all.laterNames.found(in: question("Who is Kesh?")) == nil)
    }

    @Test func wordsThatStartASentenceAreNotNames() {
        let names = LaterNames(
            read: ["Mira walked in."],
            later: ["However, it rained. “Suddenly the door opened,” said Mr. Lyons. Mira met Selden."]
        )
        #expect(names.found(in: question("However?")) == nil)
        #expect(names.found(in: question("Suddenly?")) == nil)
        #expect(names.found(in: question("Who is Lyons?")) == "Lyons")
        #expect(names.found(in: question("Who is Selden?")) == "Selden")
    }

    /// 10.5: everyday words in a wrong choice dropped whole questions, so the quiz failed.
    @Test func everydayWordsAreNotNames() {
        let names = LaterNames(
            read: ["Mira walked in.", "The Hound of the Baskervilles", "Arthur Conan Doyle"],
            later: ["They drove to Baskerville Hall that Morning. The hall was cold, and the morning grey. " +
                    "On Friday, Sir Henry met Mrs. Lyons at the Station. He left the station."]
        )
        for word in ["Hall", "hall", "Morning", "Station", "Friday", "Sir", "Mrs", "Baskerville"] {
            #expect(names.found(in: question("Was it \(word)?")) == nil, "\(word) is not a later name")
        }
        #expect(names.found(in: question("Who is Henry?")) == "Henry")
        #expect(names.found(in: question("Who did he meet?", choices: ["Mira", "lyons", "A cat", "Nobody"])) == "lyons")
    }
}

// MARK: - The server call

struct QuizServiceTests {
    @Test(arguments: [1, 2])
    func laterChaptersAreNeverSent(finished: Int) async throws {
        let book = QuizBook(try await BookIndex.load(ThreeChapterBook.file), finishedChapter: finished)
        let fake = try await backend(reply: Self.reply(5))

        let questions = try await ServerQuizService(server: fake).makeQuiz(language: .hindi, from: book)
        #expect(questions.count == 5)

        let sent = await fake.sentBodies
        #expect(sent.map(\.function) == ["make-quiz"])
        let text = String(decoding: try #require(sent.first).body, as: UTF8.self).lowercased()
        for word in ThreeChapterBook.chapter3Words {
            #expect(!text.contains(word), "make-quiz sent “\(word)” from Chapter 3 to a reader who finished Chapter \(finished)")
        }
        let request = try JSONDecoder().decode(SentQuiz.self, from: try #require(sent.first).body)
        #expect(request.finishedChapter == finished)
        #expect(request.language == "hi-IN")
        #expect(request.bookTitle == "The Three Rooms")
        #expect(!request.passages.isEmpty)
        #expect(request.passages.allSatisfy { $0.chapter <= finished })
    }

    @Test func aQuestionWithALaterNameIsDroppedAndTheSpareUsed() async throws {
        let book = QuizBook(try await BookIndex.load(ThreeChapterBook.file), finishedChapter: 2)
        var questions = Self.questions(6)
        questions[1] = question("Who hid the bottle?", choices: ["Mira", "Arun", "Kesh", "Nobody"])
        let fake = try await backend(reply: QuizReply(questions: questions))

        let made = try await ServerQuizService(server: fake, order: { [0, 1, 2, 3] })
            .makeQuiz(language: .english, from: book)
        #expect(made.count == 5)
        #expect(!made.contains { $0.question == "Who hid the bottle?" })
        #expect(made.last == questions[5])
    }

    /// 10.5: the quiz failed on the first try when the check dropped one of 5. Now it's a quiz of 4.
    @Test func aDroppedQuestionGivesAShorterQuiz() async throws {
        let book = QuizBook(try await BookIndex.load(ThreeChapterBook.file), finishedChapter: 2)
        var questions = Self.questions(5)
        questions[0] = question("Kesh kaun hai?")
        let fake = try await backend(reply: QuizReply(questions: questions))

        let made = try await ServerQuizService(server: fake, order: { [0, 1, 2, 3] })
            .makeQuiz(language: .hindi, from: book)
        #expect(made == Array(questions.dropFirst()))
    }

    @Test func fewerThanThreeLeftIsABadReply() async throws {
        let book = QuizBook(try await BookIndex.load(ThreeChapterBook.file), finishedChapter: 2)
        var questions = Self.questions(5)
        for place in 0..<3 { questions[place] = question("Kesh kaun hai \(place)?") }
        let fake = try await backend(reply: QuizReply(questions: questions))

        await #expect(throws: AppError.badReply) {
            try await ServerQuizService(server: fake).makeQuiz(language: .hindi, from: book)
        }
    }

    /// 10.5: the right answer was first in 4 of 5 questions. The app puts the choices in its own order.
    @Test func choicesAreShuffledAndTheRightOneFollows() async throws {
        let book = QuizBook(FakeAnswerService.sampleBook, finishedChapter: 2)
        let sent = Self.questions(5).map {
            QuizQuestion(question: $0.question, choices: ["Right", "W1", "W2", "W3"], right: 0, quote: $0.quote)
        }
        let fake = try await backend(reply: QuizReply(questions: sent))

        let made = try await ServerQuizService(server: fake, order: { [2, 3, 0, 1] })
            .makeQuiz(language: .english, from: book)
        for question in made {
            #expect(question.choices == ["W2", "W3", "Right", "W1"])
            #expect(question.right == 2)
            #expect(question.choices[question.right] == "Right")
        }
    }

    @Test func theRealShuffleKeepsEveryChoiceAndTheRightOne() {
        let asked = QuizQuestion(question: "Q?", choices: ["A", "B", "C", "D"], right: 1, quote: BookPassage(chapter: 1, text: "Line."))
        var places: Set<Int> = []
        for _ in 0..<200 {
            let shown = asked.inOrder(ServerQuizService(server: FakeBackend()).order())
            #expect(shown.choices.sorted() == ["A", "B", "C", "D"])
            #expect(shown.choices[shown.right] == "B")
            places.insert(shown.right)
        }
        #expect(places == [0, 1, 2, 3])
        // A broken order keeps the question as it came.
        #expect(asked.inOrder([0, 0, 1, 2]) == asked)
        #expect(asked.inOrder([0, 1]) == asked)
    }

    @Test func aLineFromALaterChapterIsABadReply() async throws {
        let book = QuizBook(FakeAnswerService.sampleBook, finishedChapter: 2)
        var questions = Self.questions(5)
        questions[2] = QuizQuestion(question: "Q?", choices: ["A", "B", "C", "D"], right: 0, quote: BookPassage(chapter: 3, text: "Later."))
        let fake = try await backend(reply: QuizReply(questions: questions))

        await #expect(throws: AppError.badReply) {
            try await ServerQuizService(server: fake).makeQuiz(language: .english, from: book)
        }
    }

    @Test func theDailyLimitComesThrough() async throws {
        let book = QuizBook(FakeAnswerService.sampleBook, finishedChapter: 1)
        let fake = FakeBackend()
        await fake.setReplies(for: "make-quiz", [.failure(AppError.server(status: 429))])

        await #expect(throws: AppError.server(status: 429)) {
            try await ServerQuizService(server: fake).makeQuiz(language: .english, from: book)
        }
    }

    @Test func badRepliesAreCaught() throws {
        let good = Self.reply(5)
        #expect(throws: Never.self) { try good.check(finishedChapter: 2) }
        for bad in [
            QuizReply(questions: Self.questions(4)),
            QuizReply(questions: Self.questions(7)),
            QuizReply(questions: [question("Q?", choices: ["A", "B", "C"])] + Self.questions(4)),
            QuizReply(questions: [question("क्या?")] + Self.questions(4)),
            QuizReply(questions: [question("Q?", choices: ["A", "B", "C", "डी"])] + Self.questions(4)),
            QuizReply(questions: [QuizQuestion(question: "Q?", choices: ["A", "B", "C", "D"], right: 4, quote: BookPassage(chapter: 1, text: "L."))] + Self.questions(4)),
            QuizReply(questions: [QuizQuestion(question: "Q?", choices: ["A", "B", "C", "D"], right: 0, quote: BookPassage(chapter: 1, text: " "))] + Self.questions(4)),
        ] {
            #expect(throws: ReplyCheckError.self) { try bad.check() }
        }
    }

    // MARK: Helpers

    static func questions(_ count: Int) -> [QuizQuestion] {
        (1...count).map { question("Question \($0)?", choices: ["Right \($0)", "B\($0)", "C\($0)", "D\($0)"]) }
    }

    static func reply(_ count: Int) -> QuizReply { QuizReply(questions: questions(count)) }

    private func backend(reply: QuizReply) async throws -> FakeBackend {
        let fake = FakeBackend()
        await fake.setReply(for: "make-quiz", data: try JSONEncoder().encode(SentReply(questions: reply.questions)))
        return fake
    }

    /// The reply as the server sends it.
    private struct SentReply: Encodable {
        let questions: [QuizQuestion]
    }

    private struct SentQuiz: Decodable {
        let bookTitle: String
        let finishedChapter: Int
        let language: String
        let passages: [BookPassage]
    }
}


private func question(_ text: String, choices: [String] = ["A", "B", "C", "D"]) -> QuizQuestion {
    QuizQuestion(question: text, choices: choices, right: 0, quote: BookPassage(chapter: 1, text: "A line from the book."))
}

// MARK: - The quiz screen's model

/// Counts the quizzes it makes, so a test can tell no AI question was used.
private actor CountingQuizService: QuizService {
    private(set) var made = 0
    private(set) var languages: [AILanguage] = []
    private var results: [Result<[QuizQuestion], AppError>]

    init(_ results: [Result<[QuizQuestion], AppError>] = [.success(FakeQuizService.sampleQuiz)]) {
        self.results = results
    }

    func makeQuiz(language: AILanguage, from book: QuizBook) async throws -> [QuizQuestion] {
        made += 1
        languages.append(language)
        let next = results.count > 1 ? results.removeFirst() : results[0]
        return try next.get()
    }
}

@MainActor
struct QuizModelTests {
    private let defaults = "QuizTests-\(UUID().uuidString)"

    private func model(
        _ service: any QuizService,
        finished: Int = 2,
        language: AILanguage = .hindi,
        limitReached: Bool = false
    ) throws -> QuizModel {
        let limit = DailyLimit(defaults: try #require(UserDefaults(suiteName: defaults)))
        if limitReached { limit.reached() }
        return QuizModel(
            book: FakeBookOpener.sampleBook,
            finishedChapter: finished,
            service: service,
            loadIndex: { _ in FakeAnswerService.sampleBook },
            language: { language },
            dailyLimit: limit
        )
    }

    @Test func makesFiveQuestionsInTheLastChatsLanguage() async throws {
        let service = CountingQuizService()
        let quiz = try model(service)
        #expect(quiz.phase == .making)
        await quiz.make()
        #expect(quiz.phase == .asking)
        #expect(quiz.questions.count == 5)
        #expect(quiz.question == FakeQuizService.sampleQuiz[0])
        #expect(await service.languages == [.hindi])
        #expect(quiz.progressText == "Question 1 of 5")
        #expect(quiz.chaptersText == "Chapters 1 and 2")
        #expect(quiz.progress == 0.2)
    }

    @Test func oneTapAnswersAndTheChoiceCantChange() async throws {
        let quiz = try model(CountingQuizService())
        await quiz.make()
        quiz.next() // nothing picked yet
        #expect(quiz.index == 0)

        quiz.pick(0) // wrong: the right one is 1
        #expect(quiz.isAnswered)
        #expect(!quiz.wasRight)
        quiz.pick(1)
        #expect(quiz.picked == 0)
        #expect(quiz.score == 0)
    }

    @Test func fiveAnswersGiveTheScore() async throws {
        let quiz = try model(CountingQuizService())
        await quiz.make()
        for (number, question) in FakeQuizService.sampleQuiz.enumerated() {
            #expect(quiz.index == number)
            // Right, except the last one.
            quiz.pick(number == 4 ? (question.right + 1) % 4 : question.right)
            #expect(quiz.isLastQuestion == (number == 4))
            quiz.next()
        }
        #expect(quiz.phase == .scored)
        #expect(quiz.score == 4)
        #expect(quiz.scoreSource == "From Chapters 1 and 2 of The Hound of the Baskervilles.")
    }

    /// 10.5: when the spoiler check dropped one, the quiz has 4 questions and says so.
    @Test func aQuizOfFourCountsToFour() async throws {
        let four = Array(FakeQuizService.sampleQuiz.prefix(4))
        let quiz = try model(CountingQuizService([.success(four)]))
        await quiz.make()
        #expect(quiz.phase == .asking)
        #expect(quiz.progressText == "Question 1 of 4")
        #expect(quiz.progress == 0.25)
        for question in four {
            quiz.pick(question.right)
            quiz.next()
        }
        #expect(quiz.phase == .scored)
        #expect(quiz.score == 4)
    }

    @Test func fewerThanThreeQuestionsDidntWork() async throws {
        let quiz = try model(CountingQuizService([.success(Array(FakeQuizService.sampleQuiz.prefix(2)))]))
        await quiz.make()
        #expect(quiz.phase == .failed(.didntWork))
    }

    @Test func newQuestionsStartAgain() async throws {
        let service = CountingQuizService()
        let quiz = try model(service)
        await quiz.make()
        quiz.pick(1)
        quiz.next()
        await quiz.make()
        #expect(quiz.phase == .asking)
        #expect(quiz.index == 0)
        #expect(quiz.picks.isEmpty)
        #expect(await service.made == 2)
    }

    @Test func atTheDailyLimitNoQuizIsMade() async throws {
        let service = CountingQuizService()
        let quiz = try model(service, limitReached: true)
        await quiz.make()
        #expect(quiz.phase == .failed(.dailyLimit))
        #expect(await service.made == 0)
    }

    @Test func offlineNoQuizIsMade() async throws {
        let service = CountingQuizService()
        let quiz = try model(service)
        quiz.isOnline = false
        await quiz.make()
        #expect(quiz.phase == .failed(.noInternet))
        #expect(await service.made == 0)
    }

    @Test func theServersLimitIsRemembered() async throws {
        let quiz = try model(CountingQuizService([.failure(.server(status: 429))]))
        await quiz.make()
        #expect(quiz.phase == .failed(.dailyLimit))
        // The next quiz today doesn't even try.
        let next = try model(CountingQuizService())
        await next.make()
        #expect(next.phase == .failed(.dailyLimit))
    }

    @Test(arguments: [
        (AppError.badReply, QuizFailure.didntWork),
        (.server(status: 500), .didntWork),
        (.noInternet, .noInternet),
        (.notSignedIn, .didntWork),
    ])
    func failuresShowTheirNote(error: AppError, failure: QuizFailure) async throws {
        let quiz = try model(CountingQuizService([.failure(error)]))
        await quiz.make()
        #expect(quiz.phase == .failed(failure))
    }

    @Test func tryAgainWorksAfterAFailure() async throws {
        let quiz = try model(CountingQuizService([.failure(.badReply), .success(FakeQuizService.sampleQuiz)]))
        await quiz.make()
        #expect(quiz.phase == .failed(.didntWork))
        await quiz.make()
        #expect(quiz.phase == .asking)
    }

    @Test func noInternetAfterTheQuestionsCameChangesNothing() async throws {
        let quiz = try model(CountingQuizService())
        await quiz.make()
        quiz.isOnline = false
        quiz.pick(1)
        quiz.next()
        #expect(quiz.phase == .asking)
        #expect(quiz.index == 1)
    }

    @Test func aQuizUnderWayCanCarryOn() async throws {
        let quiz = try model(CountingQuizService())
        #expect(!quiz.canResume)
        await quiz.make()
        #expect(quiz.canResume)
    }
}

// MARK: - The last chat's language

struct LastChatLanguageTests {
    @Test func englishBeforeTheFirstChat() {
        #expect(LastChatLanguage(suiteName: "LastChat-\(UUID().uuidString)").language == .english)
    }

    @Test func eachAnswerIsRemembered() async throws {
        let languages = LastChatLanguage(suiteName: "LastChat-\(UUID().uuidString)")
        let service = LanguageNotingAnswerService(base: FakeAnswerService(), languages: languages)
        _ = try await service.answer(ReaderQuestion(text: "Chhadi kiski thi?", reachedChapter: 1), in: FakeAnswerService.sampleBook)
        #expect(languages.language == .hindi)
    }
}
