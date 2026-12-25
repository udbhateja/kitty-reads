import Foundation
import Observation
import OSLog

/// One question to an AI member and what came back.
nonisolated struct ChatEntry: Identifiable, Equatable, Sendable {
    enum Status: Equatable, Sendable {
        /// "Looking in Chapters 1 to 12".
        case waiting
        /// The answer didn't come. The question stays, with a note strip under it.
        case failed(ChatFailure)
        case answered(MemberAnswer)
    }

    let id: UUID
    /// What the reader typed, or the suggested question they tapped.
    let question: String
    /// The line the reader asked about, shown on top of the question (ticket 3.3).
    let line: BookPassage?
    /// The language hear-question found, when the reader talked (ticket 5.1).
    let spokenLanguage: AILanguage?
    var status: Status

    init(
        id: UUID = UUID(),
        question: String,
        line: BookPassage? = nil,
        spokenLanguage: AILanguage? = nil,
        status: Status = .waiting
    ) {
        self.id = id
        self.question = question
        self.line = line
        self.spokenLanguage = spokenLanguage
        self.status = status
    }

    var answer: MemberAnswer? {
        if case .answered(let answer) = status { answer } else { nil }
    }
}

// Saved on the phone: the question, its line and the answer. A question that never got
// its answer comes back as "That didn't work.", so the reader can try again.
nonisolated extension ChatEntry: Codable {
    private enum CodingKeys: String, CodingKey { case id, question, line, spokenLanguage, answer }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        question = try container.decode(String.self, forKey: .question)
        line = try container.decodeIfPresent(BookPassage.self, forKey: .line)
        spokenLanguage = try container.decodeIfPresent(AILanguage.self, forKey: .spokenLanguage)
        status = try container.decodeIfPresent(MemberAnswer.self, forKey: .answer).map(Status.answered) ?? .failed(.didntWork)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(question, forKey: .question)
        try container.encodeIfPresent(line, forKey: .line)
        try container.encodeIfPresent(spokenLanguage, forKey: .spokenLanguage)
        try container.encodeIfPresent(answer, forKey: .answer)
    }
}

/// Why an answer didn't come, in the words the chat shows.
nonisolated enum ChatFailure: Equatable, Sendable {
    /// A server error, or the book's text didn't load. "That didn't work."
    case didntWork
    /// The server's answer wasn't usable. "Sorry, that answer came out wrong. Please ask again."
    case badReply
    case noInternet
    /// The server said the day's AI questions are used up (429).
    case dailyLimit
    case notSignedIn
    /// The app can't tell where the reader is, so it asked nothing. "Scroll down a little…"
    case nothingReadYet

    init(_ error: AppError) {
        switch error {
        case .server(status: 429): self = .dailyLimit
        case .badReply: self = .badReply
        case .noInternet: self = .noInternet
        case .notSignedIn: self = .notSignedIn
        case .nothingReadYet: self = .nothingReadYet
        default: self = .didntWork
        }
    }
}

/// A note strip for the whole chat, where the next answer would be (DESIGN.md, AI chat).
nonisolated enum ChatNote: Equatable, Sendable {
    /// "No internet. You can still read your book." Goes away when the internet is back.
    case offline
    /// "You've asked all 50 questions for today. More come tomorrow."
    case dailyLimit
    /// "To talk, turn on the microphone." with "Open Settings". Only with the talk bar.
    case micOff
    /// "I didn't hear anything. Please try again."
    case heardNothing
    /// "That didn't work. Please try again." Talking didn't work.
    case talkDidntWork

    /// The internet or the daily limit stops every question, so these say it for the last one too.
    var stopsQuestions: Bool { self == .offline || self == .dailyLimit }
}

/// The talk bar (DESIGN.md, AI chat, "Talk bar").
nonisolated enum TalkBarState: Equatable, Sendable {
    /// `pinkAction`, mic: "Tap or hold to talk"
    case ready
    /// `pinkLive`, moving bars: "Listening. Let go to send"
    case holding
    /// `pinkLive`, moving bars, X to cancel: "Listening. Tap to send"
    case tapped
    /// `pinkAction`, no icon, can't be tapped: "Sending…"
    case sending
    /// `quiet`, `mic.slash.fill`: "Microphone is off"
    case micOff
    /// `quiet`, `wifi.slash`: "No internet"
    case offline
    /// `quiet`, `cup.and.saucer.fill`: "Ask again tomorrow"
    case dailyLimit

    /// The bar takes taps and holds.
    var isOn: Bool { self == .ready || self == .holding || self == .tapped }
}

/// The bottom of the chat: the talk bar, or the typing bar.
nonisolated enum InputMode: Equatable, Sendable {
    case talk
    case type
}

/// The note strip under one question whose answer didn't come.
nonisolated enum EntryProblem: Equatable, Sendable {
    /// "That didn't work." with "Try again" when trying again can work now.
    case didntWork(canRetry: Bool)
    /// "Sorry, that answer came out wrong. Please ask again." with "Try again", like `didntWork`.
    case badReply(canRetry: Bool)
    /// "Please sign in again."
    case notSignedIn
    /// "Scroll down a little so I know where you are." with "Try again", like `didntWork`.
    case nothingReadYet(canRetry: Bool)
}

/// The AI member chat for one book: one chat per member, kept on the phone.
///
/// The spoiler rule: every question carries `reachedChapter`, and `AnswerService`
/// sends nothing from a later chapter.
@MainActor
@Observable
final class ChatModel {
    let book: ReaderBook
    /// One, two or three members. Margo is always first.
    let members: [AIMember]
    /// The member whose tab is selected.
    private(set) var selected: AIMember
    /// Each member's chat, oldest first.
    private(set) var chats: [AIMember: [ChatEntry]] = [:]
    /// What is in the typing bar. Never longer than the server takes.
    private(set) var draft = ""

    /// `ChapterProgress.reached`. The reader sets it each time it opens the chat.
    var reachedChapter: Int
    /// `ChapterProgress.spot`, set with `reachedChapter`.
    var reachedSpot: [String]?
    /// The chapter open in the reader, set with `reachedChapter`. It is lower after going back.
    var openChapter: Int?
    /// The book's chapter count, so "Chapter 16 is still closed" is never shown for a 15-chapter book.
    var chapterCount: Int?
    /// Set from the phone's network status.
    var isOnline = true
    /// A line the reader selected in the book (ticket 3.3). It goes with the next question,
    /// typed or spoken.
    var quotedLine: BookPassage?
    /// The talk bar, as drawn, or the typing bar. A selected line opens the typing bar.
    var inputMode: InputMode = .talk

    /// Talking: the mic and hear-question (ticket 5.1).
    let talk: TalkModel
    /// The Listen buttons (ticket 5.2).
    let listen: ListenModel

    /// True on the day the server said the AI questions are used up.
    private(set) var limitReached = false
    /// The question whose answer is on its way. One at a time.
    private(set) var waitingID: UUID?

    private let answers: any AnswerService
    private let loadIndex: @Sendable (URL) async throws -> BookIndex
    private let store: ChatStore
    private let dailyLimit: DailyLimit
    private var isLoaded = false
    private var indexTask: Task<BookIndex, Error>?
    private var request: Task<Void, Never>?
    private var lastSave: Task<Void, Never>?

    private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Chat")

    init(
        book: ReaderBook,
        members: [AIMember] = AIMember.members(count: AIMember.defaultCount),
        reachedChapter: Int,
        chapterCount: Int? = nil,
        answers: any AnswerService,
        loadIndex: @escaping @Sendable (URL) async throws -> BookIndex = { try await BookIndex.load($0) },
        store: ChatStore = ChatStore(),
        dailyLimit: DailyLimit = DailyLimit(),
        voice: any VoiceService = MissingVoiceService(),
        recorder: (any VoiceRecorder)? = nil,
        player: (any VoicePlayer)? = nil,
        voiceCache: VoiceCache = VoiceCache()
    ) {
        self.book = book
        self.members = members.isEmpty ? [.margo] : members
        selected = self.members[0]
        self.reachedChapter = max(1, reachedChapter)
        self.chapterCount = chapterCount
        self.answers = answers
        self.loadIndex = loadIndex
        self.store = store
        self.dailyLimit = dailyLimit
        talk = TalkModel(recorder: recorder ?? PhoneVoiceRecorder(), voice: voice)
        listen = ListenModel(voice: voice, player: player ?? PhoneVoicePlayer(), cache: voiceCache)
        talk.onHeard = { [weak self] heard in await self?.askSpoken(heard) }
        talk.onDailyLimit = { [weak self] in self?.reachedDailyLimit() }
    }

    // MARK: What the screen shows

    /// The selected member's chat.
    var entries: [ChatEntry] { chats[selected] ?? [] }

    /// The greeting shows until the first question.
    var showsGreeting: Bool { entries.isEmpty }
    var greeting: String { selected.greeting(chapter: reachedChapter, wentBack: wentBack) }

    /// Under the member's name in the big header.
    var about: String {
        "AI member.\n\(wentBack ? "Read up to" : "On") Chapter \(reachedChapter), like you"
    }

    /// The reader is on an earlier chapter than the furthest one. The labels then say
    /// "read up to", so they don't seem to disagree with the reader's "Chapter 1 of 15".
    private var wentBack: Bool { openChapter.map { $0 < reachedChapter } ?? false }

    /// The selected member is looking for an answer, so its picture moves.
    var isThinking: Bool {
        guard let waitingID else { return false }
        return entries.contains { $0.id == waitingID }
    }

    /// An answer is being read aloud. Only the selected member's can be, so its picture moves.
    var isSpeaking: Bool { listen.isPlaying }

    /// "Looking in Chapter 1", "Looking in Chapters 1 and 2", "Looking in Chapters 1 to 12".
    var lookingText: String {
        switch reachedChapter {
        case ...1: "Looking in Chapter 1"
        case 2: "Looking in Chapters 1 and 2"
        default: "Looking in Chapters 1 to \(reachedChapter)"
        }
    }

    /// "Chapter 3 is still closed", for an answer kept back as a spoiler.
    var closedChapterText: String? {
        let next = reachedChapter + 1
        if let chapterCount, next > chapterCount { return nil }
        return "Chapter \(next) is still closed"
    }

    /// The strip where the next answer would be, if any.
    var note: ChatNote? {
        if !isOnline { return .offline }
        if limitReached { return .dailyLimit }
        guard inputMode == .talk else { return nil }
        if talk.permission == .denied { return .micOff }
        switch talk.note {
        case .heardNothing: return .heardNothing
        case .didntWork: return .talkDidntWork
        case nil: return nil
        }
    }

    /// What the talk bar shows. While recording or sending, that wins.
    var talkBar: TalkBarState {
        switch talk.phase {
        case .holding: return .holding
        case .tapped: return .tapped
        case .sending: return .sending
        case .ready: break
        }
        if !isOnline { return .offline }
        if limitReached { return .dailyLimit }
        if talk.permission == .denied { return .micOff }
        return .ready
    }

    /// A new question can go now: online, under the day's limit, and nothing on its way.
    private var canStartQuestion: Bool { isOnline && !limitReached && waitingID == nil }

    /// "Ask" is turned off while the field is empty, with no internet, at the daily limit,
    /// and while an answer is on its way. The field keeps what was typed.
    var canAsk: Bool { canStartQuestion && !draft.isBlank }

    /// Two questions to tap. Hidden while an answer is loading, when it didn't come,
    /// with no internet and at the daily limit. Before the first question, the English ones.
    var suggestions: [String] {
        guard canStartQuestion else { return [] }
        guard let last = entries.last else { return AIMember.firstSuggestions }
        return last.answer?.suggestions ?? []
    }

    /// The note strip under a question whose answer didn't come, or nil.
    func problem(for entry: ChatEntry) -> EntryProblem? {
        guard case .failed(let failure) = entry.status else { return nil }
        // Under the last question, the chat's own note already says it, in the same place.
        if entry.id == entries.last?.id, note?.stopsQuestions == true { return nil }
        switch failure {
        case .notSignedIn: return .notSignedIn
        case .badReply: return .badReply(canRetry: canStartQuestion)
        case .nothingReadYet: return .nothingReadYet(canRetry: canStartQuestion)
        default: return .didntWork(canRetry: canStartQuestion)
        }
    }

    // MARK: Typing

    /// Typing stops at the server's limit, so a question is never cut without the reader seeing it.
    func type(_ text: String) {
        draft = text.prefix(utf16: ServerLimits.question)
    }

    func select(_ member: AIMember) {
        guard members.contains(member) else { return }
        if member != selected { listen.stop() }
        selected = member
    }

    // MARK: Talking (ticket 5.1)

    /// The finger touches the talk bar. Any answer being read aloud stops.
    func talkPressed() {
        guard talkBar.isOn else { return }
        listen.stop()
        talk.press()
    }

    /// The finger lifts. `inside` is false when it slid off the bar.
    func talkReleased(inside: Bool) {
        talk.release(inside: inside)
    }

    /// A tap as VoiceOver does it: the first starts, the second sends.
    func talkTapped() {
        guard talkBar.isOn else { return }
        listen.stop()
        talk.tap()
    }

    /// The X on the talk bar.
    func cancelTalking() {
        talk.cancel()
    }

    /// The keyboard button opens the typing bar; the mic button goes back to the talk bar.
    func show(_ mode: InputMode) {
        if mode == .type { talk.cancel() }
        inputMode = mode
    }

    /// The chat closes or the app goes to the background: recording and reading aloud stop.
    func pause() {
        talk.cancel()
        listen.stop()
    }

    /// The heard question goes into the chat, like a typed one. A question asked while
    /// an answer is on its way waits for it, because answers come one at a time.
    private func askSpoken(_ heard: HeardQuestion) async {
        await request?.value
        guard canStartQuestion else { return }
        let text = heard.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(utf16: ServerLimits.question)
        start(text, line: quotedLine, spokenLanguage: heard.language)
        quotedLine = nil
    }

    private func reachedDailyLimit() {
        dailyLimit.reached()
        limitReached = true
    }

    // MARK: Listen (ticket 5.2)

    func listenState(of entry: ChatEntry) -> ListenState {
        listen.state(of: entry.id)
    }

    /// Why the voice of this answer didn't play, if it didn't.
    func voiceProblem(for entry: ChatEntry) -> VoiceProblem? {
        listen.problems[entry.id]
    }

    /// Listen or Stop under an answer. It reads the own-script copy, in the member's voice.
    func listen(to entry: ChatEntry) {
        guard let answer = entry.answer, !answer.voiceText.isBlank else { return }
        // The voice would be recorded too.
        talk.cancel()
        listen.tap(entry.id, text: answer.voiceText, language: answer.language, voice: selected.voice)
    }

    // MARK: Asking

    /// Reads the saved chats and starts reading the book's text for questions.
    /// Runs once; the chat screen calls it each time it shows.
    func load() async {
        limitReached = dailyLimit.isReached
        talk.refreshPermission()
        guard !isLoaded else { return }
        isLoaded = true
        startReadingBook()
        do {
            let saved = try await store.chats(for: book.id)
            // A question asked while this was loading stays, after the saved ones.
            chats = saved.merging(chats) { old, new in old + new }
        } catch {
            Self.log.error("Chat for \(self.book.id, privacy: .public) can't be read: \(error)")
        }
    }

    /// The "Ask" button.
    func send() {
        guard canAsk else { return }
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""
        start(question, line: quotedLine)
        quotedLine = nil
    }

    /// A tap on a suggested question asks it at once. What was typed stays.
    func ask(suggestion: String) {
        guard canStartQuestion, !suggestion.isBlank else { return }
        start(suggestion, line: nil)
    }

    /// "Try again" under a question whose answer didn't come.
    func retry(_ id: UUID) {
        guard canStartQuestion,
              let member = members.first(where: { chats[$0]?.contains { $0.id == id } == true })
        else { return }
        run(id, for: member)
    }

    /// Waits for the answer on its way and for the chat to be saved. For tests.
    func settled() async {
        await request?.value
        await lastSave?.value
    }

    private func start(_ question: String, line: BookPassage?, spokenLanguage: AILanguage? = nil) {
        let entry = ChatEntry(question: question, line: line, spokenLanguage: spokenLanguage)
        chats[selected, default: []].append(entry)
        run(entry.id, for: selected)
    }

    private func run(_ id: UUID, for member: AIMember) {
        guard let question = entry(id, of: member) else { return }
        set(.waiting, for: id, of: member)
        waitingID = id
        // Saved now too, so a question isn't lost if the app closes before the answer comes.
        save()

        let reached = reachedChapter
        let spot = reachedSpot
        let history = history(before: id, of: member)
        request = Task {
            let status: ChatEntry.Status
            do {
                let book = try await bookIndex()
                let answer = try await answers.answer(
                    ReaderQuestion(
                        text: question.question,
                        reachedChapter: reached,
                        reachedSpot: spot,
                        selectedLine: question.line,
                        history: history,
                        spokenLanguage: question.spokenLanguage,
                        wantsOverview: AIMember.firstSuggestions.contains(question.question)
                    ),
                    in: book
                )
                status = .answered(answer)
            } catch {
                let failure = ChatFailure(AppError.from(error))
                if failure == .dailyLimit {
                    reachedDailyLimit()
                }
                Self.log.error("No answer for \(self.book.id, privacy: .public): \(error)")
                status = .failed(failure)
            }
            set(status, for: id, of: member)
            waitingID = nil
            save()
        }
    }

    /// Earlier questions and answers in this member's chat, oldest first.
    /// Questions with no answer are left out.
    private func history(before id: UUID, of member: AIMember) -> [ChatTurn] {
        let earlier = (chats[member] ?? []).prefix { $0.id != id }
        return earlier.flatMap { entry -> [ChatTurn] in
            guard let answer = entry.answer else { return [] }
            return [ChatTurn(from: .reader, text: entry.question), ChatTurn(from: .member, text: answer.text)]
        }
    }

    private func entry(_ id: UUID, of member: AIMember) -> ChatEntry? {
        chats[member]?.first { $0.id == id }
    }

    private func set(_ status: ChatEntry.Status, for id: UUID, of member: AIMember) {
        guard let index = chats[member]?.firstIndex(where: { $0.id == id }) else { return }
        chats[member]?[index].status = status
    }

    // MARK: The book's text

    /// Reading and splitting the book takes a moment, so it starts when the chat opens.
    private func startReadingBook() {
        guard indexTask == nil else { return }
        let file = book.file
        let loadIndex = loadIndex
        indexTask = Task { try await loadIndex(file) }
    }

    /// The book, split into passages. If reading it failed, "Try again" reads it again.
    private func bookIndex() async throws -> BookIndex {
        startReadingBook()
        guard let task = indexTask else { throw AppError.server(status: nil) }
        do {
            return try await task.value
        } catch {
            indexTask = nil
            throw error
        }
    }

    // MARK: Saving

    /// Saves run one after another, so an older chat never overwrites a newer one.
    private func save() {
        let previous = lastSave
        let chats = chats
        let bookID = book.id
        let store = store
        lastSave = Task {
            await previous?.value
            do {
                try await store.save(chats, for: bookID)
            } catch {
                Self.log.error("Chat for \(bookID, privacy: .public) not saved: \(error)")
            }
        }
    }
}
