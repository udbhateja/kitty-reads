import Foundation
import Synchronization
import Testing
@testable import KittyReads

/// Ticket 4.12 (B8): every answer sits under the question it answers, on screen and in the
/// saved chat, after a retry, a cancel, a spoken question, or two asks close together.
/// Everything runs with fakes: no server, no Sarvam calls.
@MainActor
struct ChatPairingTests {
    private let folder = URL.temporaryDirectory.appending(path: "ChatPairingTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let defaults = UserDefaults(suiteName: "ChatPairingTests-\(UUID().uuidString)") ?? .standard

    private func chat(
        answers: EchoAnswers,
        voice: FakeVoiceService = FakeVoiceService(heard: .success(HeardQuestion(text: "Spoken question", language: .hindi))),
        recorder: FakeVoiceRecorder = FakeVoiceRecorder()
    ) -> ChatModel {
        ChatModel(
            book: FakeBookOpener.sampleBook,
            members: AIMember.members(count: 3),
            reachedChapter: 2,
            chapterCount: 15,
            answers: answers,
            loadIndex: { _ in FakeAnswerService.sampleBook },
            store: ChatStore(folder: folder.appending(path: "chats")),
            dailyLimit: DailyLimit(defaults: defaults),
            voice: voice,
            recorder: recorder,
            player: FakeVoicePlayer(),
            voiceCache: VoiceCache(folder: folder.appending(path: "voices"))
        )
    }

    private func typeAndSend(_ model: ChatModel, _ text: String) {
        model.show(.type)
        model.type(text)
        model.send()
    }

    /// Each answered entry holds the answer to its own question, on screen and after reopening the book.
    private func expectPairs(_ model: ChatModel, _ member: AIMember, _ questions: [String]) async {
        model.select(member)
        #expect(model.entries.map(\.question) == questions)
        for entry in model.entries {
            #expect(entry.answer?.text == EchoAnswers.text(for: entry.question), "\(entry.question)")
        }

        let reopened = chat(answers: EchoAnswers())
        await reopened.load()
        reopened.select(member)
        #expect(reopened.entries.map(\.question) == questions)
        #expect(reopened.entries.map(\.id) == model.entries.map(\.id))
        for entry in reopened.entries {
            #expect(entry.answer?.text == EchoAnswers.text(for: entry.question), "saved: \(entry.question)")
        }
    }

    @Test func aSecondAskWhileAnAnswerIsOnItsWayIsIgnored() async {
        let answers = EchoAnswers(delay: .milliseconds(200))
        let model = chat(answers: answers)
        await model.load()

        typeAndSend(model, "Who is Dr. Mortimer?")
        // Tapped at once, before the first answer came.
        model.type("Who is Sir Charles?")
        model.send()
        model.ask(suggestion: "Who is who so far?")
        await model.settled()

        #expect(answers.asked == ["Who is Dr. Mortimer?"])
        #expect(model.draft == "Who is Sir Charles?", "What was typed stays for later")
        model.send()
        await model.settled()
        await expectPairs(model, .margo, ["Who is Dr. Mortimer?", "Who is Sir Charles?"])
    }

    @Test func tryAgainPutsTheAnswerUnderTheQuestionThatFailed() async {
        let answers = EchoAnswers(failsOnce: ["Who is Sir Charles?"])
        let model = chat(answers: answers)
        await model.load()

        typeAndSend(model, "Who is Sir Charles?")
        await model.settled()
        let failed = model.entries[0]
        #expect(failed.status == .failed(.didntWork))

        // A newer question is answered first, then the old one is tried again.
        typeAndSend(model, "What did Dr. Mortimer bring?")
        await model.settled()
        model.retry(failed.id)
        await model.settled()

        #expect(answers.asked == ["Who is Sir Charles?", "What did Dr. Mortimer bring?", "Who is Sir Charles?"])
        await expectPairs(model, .margo, ["Who is Sir Charles?", "What did Dr. Mortimer bring?"])
    }

    @Test func aSpokenQuestionSentWhileATypedOneWaitsGetsItsOwnAnswer() async {
        let answers = EchoAnswers(delay: .milliseconds(200))
        let model = chat(answers: answers)
        await model.load()

        typeAndSend(model, "Who is Sir Charles?")
        model.show(.talk)
        model.talkTapped()
        await model.talk.started()
        model.talkTapped()
        await model.talk.settled()
        await model.settled()

        #expect(answers.asked == ["Who is Sir Charles?", "Spoken question"])
        #expect(model.entries.map(\.spokenLanguage) == [nil, .hindi])
        await expectPairs(model, .margo, ["Who is Sir Charles?", "Spoken question"])
    }

    @Test func aCancelledRecordingAddsNoQuestionAndTheNextGetsItsOwnAnswer() async {
        let answers = EchoAnswers()
        let voice = FakeVoiceService(heard: .success(HeardQuestion(text: "Never sent", language: .hindi)))
        let model = chat(answers: answers, voice: voice)
        await model.load()

        model.talkTapped()
        await model.talk.started()
        model.cancelTalking()
        typeAndSend(model, "Who is Sir Charles?")
        await model.settled()

        #expect(voice.hearCount == 0)
        #expect(answers.asked == ["Who is Sir Charles?"])
        await expectPairs(model, .margo, ["Who is Sir Charles?"])
    }

    @Test func anAnswerStaysWithItsMemberAfterSwitchingTabsOrLeaving() async {
        let answers = EchoAnswers(delay: .milliseconds(200))
        let model = chat(answers: answers)
        await model.load()

        typeAndSend(model, "Who is Sir Charles?")
        // While Margo looks, the reader opens Quill's tab, then leaves the chat.
        model.select(.quill)
        model.pause()
        await model.settled()

        typeAndSend(model, "What did Dr. Mortimer bring?")
        await model.settled()

        await expectPairs(model, .margo, ["Who is Sir Charles?"])
        await expectPairs(model, .quill, ["What did Dr. Mortimer bring?"])
    }

    /// What happened on the iPhone 17e: `-chatDemo answer` gives every question the same
    /// fake stick answer. Those chats must never reach the book's real chat file.
    @Test func theChatDemoNeverSavesIntoTheRealChats() {
        #expect(AppChatStore.make(demo: false).folder == ChatStore().folder)
        #expect(AppChatStore.make(demo: true).folder == AppChatStore.demoFolder)
        #expect(AppChatStore.demoFolder != ChatStore().folder)
    }
}

/// Answers each question with "About: <question>", so a wrong pair shows at once.
/// Can fail a question's first try, and can wait first.
private nonisolated final class EchoAnswers: AnswerService {
    private struct State {
        var failsOnce: Set<String>
        var asked: [String] = []
    }

    private let state: Mutex<State>
    private let delay: Duration

    init(failsOnce: Set<String> = [], delay: Duration = .zero) {
        state = Mutex(State(failsOnce: failsOnce))
        self.delay = delay
    }

    /// Every question it got, in order.
    var asked: [String] { state.withLock { $0.asked } }

    static func text(for question: String) -> String { "About: \(question)" }

    func answer(_ question: ReaderQuestion, in book: BookIndex) async throws -> MemberAnswer {
        let fails = state.withLock { state in
            state.asked.append(question.text)
            return state.failsOnce.remove(question.text) != nil
        }
        if delay > .zero { try await Task.sleep(for: delay) }
        if fails { throw AppError.server(status: 503) }
        let text = Self.text(for: question.text)
        return MemberAnswer(kind: .answer, text: text, voiceText: text, language: .english,
                            quote: nil, suggestions: ["More about \(question.text)"])
    }
}
