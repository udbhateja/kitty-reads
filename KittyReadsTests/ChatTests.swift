import Foundation
import Synchronization
import Testing
@testable import KittyReads

/// Ticket 4.5: the AI member chat. Everything runs with fakes: no server, no Sarvam calls.
@MainActor
struct ChatTests {
    private let folder = URL.temporaryDirectory.appending(path: "ChatTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let defaults = UserDefaults(suiteName: "ChatTests-\(UUID().uuidString)") ?? .standard
    private let clock = TestClock()

    private func chat(
        members: [AIMember] = AIMember.members(count: 3),
        reached: Int = 2,
        chapterCount: Int? = 15,
        answers: any AnswerService = SpyAnswerService(),
        loadIndex: @escaping @Sendable (URL) async throws -> BookIndex = { _ in FakeAnswerService.sampleBook }
    ) -> ChatModel {
        let clock = clock
        return ChatModel(
            book: FakeBookOpener.sampleBook,
            members: members,
            reachedChapter: reached,
            chapterCount: chapterCount,
            answers: answers,
            loadIndex: loadIndex,
            store: ChatStore(folder: folder),
            dailyLimit: DailyLimit(defaults: defaults, now: { clock.now })
        )
    }

    // MARK: "Done when": type a question, see the answer, its chapter and line, and suggestions

    @Test func typedQuestionGetsAnAnswerWithItsChapterLineAndSuggestions() async {
        let model = chat()
        await model.load()
        model.type("Mortimer ki chhadi par kya likha tha?")
        #expect(model.canAsk)

        model.send()
        #expect(model.draft.isEmpty)
        #expect(model.entries.count == 1)
        #expect(model.entries[0].status == .waiting)
        #expect(model.isThinking)
        #expect(model.suggestions.isEmpty, "Suggestions hide while the answer is loading")
        #expect(!model.canAsk)

        await model.settled()
        let answer = model.entries[0].answer
        #expect(answer?.text == FakeAnswerService.sampleAnswer.text)
        #expect(answer?.quote?.chapter == 1)
        #expect(answer?.quote?.text.contains("James Mortimer") == true)
        #expect(model.suggestions == FakeAnswerService.sampleAnswer.suggestions)
        #expect(!model.isThinking)
    }

    @Test func tappingASuggestionAsksIt() async {
        let spy = SpyAnswerService()
        let model = chat(answers: spy)
        await model.load()
        model.type("half typed")

        model.ask(suggestion: "Who is who so far?")
        await model.settled()

        #expect(spy.questions.map(\.text) == ["Who is who so far?"])
        #expect(model.entries.map(\.question) == ["Who is who so far?"])
        #expect(model.draft == "half typed", "What was typed stays")
    }

    @Test func questionsCarryHowFarIntoTheChapterTheReaderIs() async {
        let spy = SpyAnswerService()
        let model = chat(answers: spy)
        model.reachedSpot = ["itisatruth"]
        await model.load()

        model.ask(suggestion: "Who is who so far?")
        await model.settled()

        #expect(spy.questions.map(\.reachedSpot) == [["itisatruth"]])
    }

    @Test func firstSuggestionsAskForTheStorySoFar() async {
        let spy = SpyAnswerService()
        let model = chat(answers: spy)
        await model.load()

        for question in AIMember.firstSuggestions + ["Who is Mortimer?"] {
            model.ask(suggestion: question)
            await model.settled()
        }

        // The first suggestions get passages from the whole story so far, not from a word search.
        #expect(spy.questions.map(\.wantsOverview) == [true, true, false])
    }

    // MARK: Before the first question

    @Test func labelsSayReadUpToAfterGoingBack() {
        let model = chat(reached: 2)
        model.openChapter = 2
        #expect(model.about == "AI member.\nOn Chapter 2, like you")

        model.openChapter = 1

        #expect(model.about == "AI member.\nRead up to Chapter 2, like you")
        #expect(model.greeting == "We’ve both read up to Chapter 2. Is there a line you didn’t get?")
    }

    @Test func greetingAndFirstSuggestionsAreInEnglish() async {
        let model = chat(reached: 2)
        await model.load()

        #expect(model.showsGreeting)
        #expect(model.greeting == "We’re both on Chapter 2. Is there a line you didn’t get?")
        #expect(model.suggestions == ["What has happened so far?", "Who is who so far?"])

        model.select(.quill)
        #expect(model.greeting == "We’re both on Chapter 2. Did a word seem hard?")
        model.select(.paige)
        #expect(model.greeting == "We’re both on Chapter 2. How do you like the story so far?")
    }

    @Test(arguments: [(1, "Looking in Chapter 1"), (2, "Looking in Chapters 1 and 2"), (12, "Looking in Chapters 1 to 12")])
    func loadingTextNamesTheChaptersTheMemberLooksIn(reached: Int, text: String) {
        #expect(chat(reached: reached).lookingText == text)
    }

    // MARK: One, two or three members

    @Test func membersAreMargoQuillAndPaigeInThatOrder() {
        #expect(AIMember.allCases.map(\.name) == ["Margo", "Quill", "Paige"])
        #expect(AIMember.members(count: 1) == [.margo])
        #expect(AIMember.members(count: 2) == [.margo, .quill])
        #expect(AIMember.members(count: 3) == [.margo, .quill, .paige])
        #expect(AIMember.members(count: 0) == [.margo])
        #expect(AIMember.members(count: 7) == [.margo, .quill, .paige])
    }

    @Test(arguments: [1, 2, 3])
    func worksWithOneTwoOrThreeMembers(count: Int) async {
        let model = chat(members: AIMember.members(count: count))
        await model.load()
        #expect(model.members.count == count)
        #expect(model.selected == .margo)

        model.type("Kya hua?")
        model.send()
        await model.settled()
        #expect(model.entries.count == 1)
        #expect(model.entries[0].answer != nil)
    }

    @Test func eachMemberKeepsItsOwnChat() async {
        let spy = SpyAnswerService()
        let model = chat(answers: spy)
        await model.load()

        model.type("To Margo")
        model.send()
        await model.settled()

        model.select(.quill)
        #expect(model.entries.isEmpty)
        #expect(model.showsGreeting)
        model.type("To Quill")
        model.send()
        await model.settled()
        #expect(model.entries.map(\.question) == ["To Quill"])
        // Quill's question doesn't carry Margo's chat.
        #expect(spy.questions.last?.history.isEmpty == true)

        model.select(.margo)
        #expect(model.entries.map(\.question) == ["To Margo"])
    }

    @Test func aMemberNotInTheChatCantBeSelected() {
        let model = chat(members: [.margo])
        model.select(.paige)
        #expect(model.selected == .margo)
    }

    // MARK: The spoiler rule

    @Test func everyQuestionCarriesTheReachedChapterAndTheEarlierAnswers() async {
        let spy = SpyAnswerService()
        let model = chat(reached: 2, answers: spy)
        await model.load()

        model.type("First")
        model.send()
        await model.settled()

        // The reader read on, then came back to the chat.
        model.reachedChapter = 5
        model.type("Second")
        model.send()
        await model.settled()

        #expect(spy.questions.map(\.reachedChapter) == [2, 5])
        #expect(spy.questions[1].history == [
            ChatTurn(from: .reader, text: "First"),
            ChatTurn(from: .member, text: FakeAnswerService.sampleAnswer.text),
        ])
    }

    @Test func aQuotedLineGoesWithTheNextQuestionOnly() async {
        let spy = SpyAnswerService()
        let model = chat(answers: spy)
        await model.load()
        let line = BookPassage(chapter: 1, text: "But one false statement was made by Barrymore at the inquest.")

        model.quotedLine = line
        model.type("Barrymore ne jhooth bola tha kya?")
        model.send()
        await model.settled()
        model.type("Aur kuch?")
        model.send()
        await model.settled()

        #expect(spy.questions.map(\.selectedLine) == [line, nil])
        #expect(model.entries.map(\.line) == [line, nil])
        #expect(model.quotedLine == nil)
    }

    @Test func spoilerSaysWhichChapterIsStillClosed() {
        #expect(chat(reached: 2, chapterCount: 15).closedChapterText == "Chapter 3 is still closed")
        #expect(chat(reached: 15, chapterCount: 15).closedChapterText == nil)
        #expect(chat(reached: 4, chapterCount: nil).closedChapterText == "Chapter 5 is still closed")
    }

    // MARK: Typing

    @Test func askIsOffWhileTheFieldIsEmpty() {
        let model = chat()
        #expect(!model.canAsk)
        model.type("   ")
        #expect(!model.canAsk)
        model.send()
        #expect(model.entries.isEmpty)
        model.type("Kya?")
        #expect(model.canAsk)
    }

    @Test func typingStopsAtTheServersLimit() {
        let model = chat()
        model.type(String(repeating: "a", count: 1_200))
        #expect(model.draft.utf16Length == ServerLimits.question)

        // The server counts UTF-16, so a long Hindi question stops sooner, and never mid-letter.
        let hindi = String(repeating: "क्षमा ", count: 300)
        model.type(hindi)
        #expect(model.draft.utf16Length <= ServerLimits.question)
        #expect(hindi.hasPrefix(model.draft))
    }

    // MARK: Errors

    @Test func badReplyKeepsTheQuestionAndTryAgainAnswersIt() async {
        let spy = SpyAnswerService(results: [.failure(.badReply), .success(FakeAnswerService.sampleAnswer)])
        let model = chat(answers: spy)
        await model.load()

        model.type("Kya hua?")
        model.send()
        await model.settled()
        let entry = model.entries[0]
        #expect(entry.status == .failed(.badReply))
        #expect(entry.question == "Kya hua?")
        #expect(model.problem(for: entry) == .badReply(canRetry: true))
        #expect(model.suggestions.isEmpty, "Suggestions hide when the answer didn't come")
        #expect(model.note == nil)

        model.retry(entry.id)
        await model.settled()
        #expect(model.entries.count == 1)
        #expect(model.entries[0].answer == FakeAnswerService.sampleAnswer)
        #expect(spy.questions.count == 2)
    }

    @Test func serverErrorSaysThatDidntWork() async {
        let model = chat(answers: SpyAnswerService(results: [.failure(.server(status: 503))]))
        await model.load()
        model.type("Kya hua?")
        model.send()
        await model.settled()
        #expect(model.entries[0].status == .failed(.didntWork))
        #expect(model.problem(for: model.entries[0]) == .didntWork(canRetry: true))
    }

    @Test func errorWordsAreUdaysWords() {
        #expect(ChatWords.badReply == "Sorry, that answer came out wrong. Please ask again.")
        #expect(ChatWords.dailyLimit == "You’ve asked all 50 questions for today. More come tomorrow.")
    }

    @Test func notSignedInSaysSo() async {
        let model = chat(answers: SpyAnswerService(results: [.failure(.notSignedIn)]))
        await model.load()
        model.type("Kya hua?")
        model.send()
        await model.settled()
        #expect(model.problem(for: model.entries[0]) == .notSignedIn)
    }

    @Test func bookTextThatDidntLoadIsReadAgainOnTryAgain() async {
        let attempts = Mutex(0)
        let model = chat(loadIndex: { _ in
            let attempt = attempts.withLock { count in
                count += 1
                return count
            }
            if attempt == 1 { throw CocoaError(.fileReadCorruptFile) }
            return FakeAnswerService.sampleBook
        })
        await model.load()

        model.type("Kya hua?")
        model.send()
        await model.settled()
        #expect(model.entries[0].status == .failed(.didntWork))

        model.retry(model.entries[0].id)
        await model.settled()
        #expect(model.entries[0].answer != nil)
        #expect(attempts.withLock { $0 } == 2)
    }

    // MARK: No internet

    @Test func noInternetShowsTheNoteAndTurnsAskOff() async {
        let model = chat()
        await model.load()
        model.isOnline = false
        model.type("Inquest kya hai?")

        #expect(model.note == .offline)
        #expect(!model.canAsk)
        #expect(model.suggestions.isEmpty)
        model.send()
        #expect(model.entries.isEmpty)
        #expect(model.draft == "Inquest kya hai?", "The field keeps what was typed")

        // The note goes away by itself when the internet is back.
        model.isOnline = true
        #expect(model.note == nil)
        #expect(model.canAsk)
        #expect(!model.suggestions.isEmpty)
    }

    @Test func questionThatFailedOfflineShowsTryAgainOnceOnline() async {
        let model = chat(answers: SpyAnswerService(results: [.failure(.noInternet), .success(FakeAnswerService.sampleAnswer)]))
        await model.load()
        model.type("Kya hua?")
        model.send()
        await model.settled()
        model.isOnline = false

        let entry = model.entries[0]
        #expect(entry.status == .failed(.noInternet))
        // Only one strip: the chat's "No internet" note, in the same place.
        #expect(model.problem(for: entry) == nil)
        #expect(model.note == .offline)

        model.isOnline = true
        #expect(model.problem(for: entry) == .didntWork(canRetry: true))
    }

    // MARK: Daily limit

    @Test func dailyLimitTurnsAskOffUntilTomorrow() async {
        let model = chat(answers: SpyAnswerService(results: [.failure(.server(status: 429))]))
        await model.load()
        model.type("Kya hua?")
        model.send()
        await model.settled()

        #expect(model.entries[0].status == .failed(.dailyLimit))
        #expect(model.note == .dailyLimit)
        #expect(model.problem(for: model.entries[0]) == nil)
        #expect(model.suggestions.isEmpty)
        model.type("One more?")
        #expect(!model.canAsk)
        #expect(model.draft == "One more?", "People can still type")

        // Still today, in a chat opened again.
        let again = chat()
        await again.load()
        #expect(again.limitReached)

        // Tomorrow it all comes back.
        clock.now = clock.now.addingTimeInterval(24 * 60 * 60)
        let tomorrow = chat()
        await tomorrow.load()
        #expect(!tomorrow.limitReached)
        #expect(tomorrow.note == nil)
        #expect(tomorrow.problem(for: tomorrow.entries[0]) == .didntWork(canRetry: true))
    }

    // MARK: Kept on the phone

    @Test func chatIsThereWhenTheBookOpensAgain() async {
        let model = chat()
        await model.load()
        model.type("Kya hua?")
        model.send()
        await model.settled()
        model.select(.paige)
        model.type("Kaisa laga?")
        model.send()
        await model.settled()

        let reopened = chat()
        await reopened.load()
        #expect(reopened.entries.map(\.question) == ["Kya hua?"])
        #expect(reopened.entries[0].answer == FakeAnswerService.sampleAnswer)
        // The last answer's suggestions show again, in that chat's language.
        #expect(reopened.suggestions == FakeAnswerService.sampleAnswer.suggestions)
        #expect(!reopened.showsGreeting)
        reopened.select(.paige)
        #expect(reopened.entries.map(\.question) == ["Kaisa laga?"])
    }

    @Test func questionWithNoAnswerComesBackAsTryAgain() async throws {
        let store = ChatStore(folder: folder)
        let entry = ChatEntry(question: "Kya hua?", line: BookPassage(chapter: 1, text: "A line."), status: .waiting)
        try await store.save([.margo: [entry]], for: FakeBookOpener.sampleBook.id)

        let model = chat()
        await model.load()
        #expect(model.entries.map(\.id) == [entry.id])
        #expect(model.entries[0].status == .failed(.didntWork))
        #expect(model.entries[0].line == entry.line)
    }

    @Test func eachBookHasItsOwnChat() async throws {
        let store = ChatStore(folder: folder)
        try await store.save([.margo: [ChatEntry(question: "Q", status: .answered(FakeAnswerService.sampleAnswer))]], for: "gutenberg-1")
        #expect(try await store.chats(for: "gutenberg-2").isEmpty)
        #expect(try await store.chats(for: "gutenberg-1")[.margo]?.count == 1)
    }
}

/// Answers with queued results, the last one repeating, and keeps every question it got.
private nonisolated final class SpyAnswerService: AnswerService {
    private struct State {
        var results: [Result<MemberAnswer, AppError>]
        var questions: [ReaderQuestion] = []
    }

    private let state: Mutex<State>

    init(results: [Result<MemberAnswer, AppError>] = [.success(FakeAnswerService.sampleAnswer)]) {
        state = Mutex(State(results: results))
    }

    var questions: [ReaderQuestion] { state.withLock { $0.questions } }

    func answer(_ question: ReaderQuestion, in book: BookIndex) async throws -> MemberAnswer {
        let result = state.withLock { state in
            state.questions.append(question)
            return state.results.count > 1 ? state.results.removeFirst() : state.results[0]
        }
        return try result.get()
    }
}

/// A clock the test can move forward.
private final class TestClock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_798_200_000) // 25 Dec 2026
}

/// Where the AI chat scrolls when something new shows at its end (ticket 3.9).
struct ChatScrollTests {
    private func key(_ entries: Int, _ status: String, note: String = "nil") -> ChatScrollKey {
        ChatScrollKey(entries: entries, status: status, note: note, voiceProblem: "nil")
    }

    @Test func aNewAnswerShowsFromItsQuestion() {
        #expect(ChatScroll.target(from: key(2, "waiting"), to: key(2, "answered")) == .lastQuestion)
    }

    @Test func anAnswerAfterTryAgainShowsFromItsQuestion() {
        #expect(ChatScroll.target(from: key(2, "failed"), to: key(2, "answered")) == .lastQuestion)
    }

    @Test(arguments: [
        ("a new question", 1, "answered", 2, "waiting"),
        ("the answer didn't come", 2, "waiting", 2, "failed"),
        ("the first question", 0, "none", 1, "waiting"),
    ])
    func everythingElseGoesToTheEnd(_ what: String, oldCount: Int, oldStatus: String, newCount: Int, newStatus: String) {
        #expect(ChatScroll.target(from: key(oldCount, oldStatus), to: key(newCount, newStatus)) == .end, "\(what)")
    }

    @Test func aNoteUnderAnAnswerGoesToTheEnd() {
        #expect(ChatScroll.target(from: key(2, "answered"), to: key(2, "answered", note: "limit")) == .end)
    }
}
