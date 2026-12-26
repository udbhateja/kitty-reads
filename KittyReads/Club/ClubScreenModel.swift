import Foundation
import Observation

/// What the club screen shows around `ClubRoom`: the tabs, the typed message,
/// the club's book, and where I am in it.
///
///   .task { await model.open() }
@MainActor
@Observable
final class ClubScreenModel {
    enum Tab: Hashable { case chat, members, recaps }

    /// The club opens on "Chat".
    var tab: Tab = .chat
    /// The club typing bar. It keeps what was typed when sending fails or there is no internet.
    var draft = "" {
        didSet {
            if draft.count > Self.messageLimit { draft = String(draft.prefix(Self.messageLimit)) }
            if draft != oldValue { sendFailed = false }
        }
    }
    /// The server takes messages up to 2,000 letters.
    static let messageLimit = 2000
    let room: ClubRoom
    /// The third tab: the club's meeting recaps (ticket 7.2).
    let recaps: RecapsModel
    /// The same downloads as Find a book, so Home sees a book that finished here.
    let downloads: BookDownloads
    /// The book block at the top of the chat. It shows when the club opens without
    /// its book on the phone, and stays until I leave the club.
    private(set) var showsBookBlock = false
    /// "That didn't send." with "Try again", under the last message.
    private(set) var sendFailed = false

    // MARK: Ask AI (ticket 6.5)

    /// The AI members, Margo first. With one, "Ask AI" asks her at once; with more, the Ask sheet opens.
    let members: [AIMember]
    /// The Ask sheet: one "Ask Margo" button for each AI member.
    var showsAskSheet = false
    /// The member answering right now. The chat shows their band and "Looking in…".
    private(set) var answering: AIMember?
    /// Why the last Ask AI got no answer, as a note strip under the last message.
    private(set) var askFailure: ChatFailure?
    /// Reads AI members' answers aloud, one at a time.
    let listen: ListenModel

    private let places: any ReadingPlaces
    private let network: any NetworkStatus
    private let answers: any AnswerService
    private let loadIndex: @Sendable (URL) async throws -> BookIndex
    private let dailyLimit: DailyLimit
    /// The book, split into passages, once it was read for a question.
    private var index: BookIndex?
    /// The last question that got no answer, for "Try again". It is already in the chat.
    private var unanswered: (text: String, member: AIMember)?

    init(room: ClubRoom, downloads: BookDownloads, places: any ReadingPlaces, network: any NetworkStatus,
         recaps: RecapsModel? = nil,
         members: [AIMember] = AIMember.members(count: AIMember.defaultCount),
         answers: (any AnswerService)? = nil,
         loadIndex: @escaping @Sendable (URL) async throws -> BookIndex = { try await BookIndex.load($0) },
         dailyLimit: DailyLimit = DailyLimit(),
         voice: (any VoiceService)? = nil,
         player: (any VoicePlayer)? = nil,
         voiceCache: VoiceCache = VoiceCache()) {
        self.room = room
        self.recaps = recaps ?? AppRecaps.model(room: room, network: network)
        self.downloads = downloads
        self.places = places
        self.network = network
        self.members = members.isEmpty ? [.margo] : members
        self.answers = answers ?? AppAnswerService.make()
        self.loadIndex = loadIndex
        self.dailyLimit = dailyLimit
        listen = ListenModel(voice: voice ?? AppVoice.makeService(), player: player ?? PhoneVoicePlayer(), cache: voiceCache)
    }

    // MARK: What the screen shows

    var club: Club { room.club }

    /// The club's free book. nil for a club made from an own file, which clubs don't use for now.
    var book: GutenbergBook? {
        club.gutenbergID.map { GutenbergBook(id: $0, title: club.bookTitle, author: nil) }
    }

    var bookState: BookDownloads.State {
        book.map(downloads.state(of:)) ?? .notOnPhone
    }

    var isBookOnPhone: Bool { bookState == .onPhone }

    /// For "Read" in the book block. nil until the book is on the phone.
    var readerBook: ReaderBook? {
        guard let book, let file = downloads.fileURL(for: book) else { return nil }
        return ReaderBook(id: Self.readerID(of: book.id), title: club.bookTitle, file: file)
    }

    var isOffline: Bool { !network.isOnline }

    /// "Send" works without the book, but needs words and the internet.
    var canSend: Bool {
        !trimmedDraft.isEmpty && !isOffline && !room.isSending
    }

    /// "Ask AI" needs words, the internet, the club's book on the phone, and questions left today.
    /// One question at a time.
    var canAskAI: Bool {
        canSend && readerBook != nil && answering == nil && !isAtDailyLimit
    }

    /// The server said today's AI questions are used up. "Send" still works.
    var isAtDailyLimit: Bool { askFailure == .dailyLimit || dailyLimit.isReached }

    /// "Looking in Chapter 1", "Looking in Chapters 1 and 2", "Looking in Chapters 1 to 12".
    var lookingText: String {
        switch room.myChapter {
        case ...1: "Looking in Chapter 1"
        case 2: "Looking in Chapters 1 and 2"
        default: "Looking in Chapters 1 to \(room.myChapter)"
        }
    }

    /// "Friends see the question and the answer when they reach Chapter 9." while a friend is behind me.
    var askSheetText: String {
        room.showsSendTo
            ? "Friends see the question and the answer when they reach Chapter \(room.myChapter)."
            : "Your club will see the question and the answer."
    }

    /// "Answering you", or "Answering Asha", next to an AI member's name band.
    func answeringText(of message: ClubMessage) -> String? {
        guard let asker = message.askedBy else { return nil }
        if asker == room.myUserID { return "Answering you" }
        return "Answering \(room.members.first { $0.userID == asker }?.name ?? "Reader")"
    }

    /// The Listen button of an AI member's answer.
    func listenState(of message: ClubMessage) -> ListenState {
        listen.state(of: Self.voiceID(of: message))
    }

    func voiceProblem(of message: ClubMessage) -> VoiceProblem? {
        listen.problems[Self.voiceID(of: message)]
    }

    /// "Get the book to ask AI.", while something is typed and the book isn't here.
    var showsGetBookHint: Bool {
        !trimmedDraft.isEmpty && !isBookOnPhone
    }

    /// "Get the book" is turned off until the internet is back.
    var canGetBook: Bool { !isOffline }

    /// The invite block at the top of a new club's chat, until the first friend joins.
    /// It waits for the member list, so an old club never flashes it.
    var showsInvite: Bool {
        room.members.contains { $0.userID == room.myUserID } && room.isWaitingForFriends
    }

    /// My own messages show as a strip from the right, with no name.
    func isMine(_ message: ClubMessage) -> Bool {
        message.senderID == room.myUserID
    }

    // MARK: Actions

    /// Shows the chat, sends where I am in the book, then stays live until the screen goes away.
    /// It runs again when the screen comes back, for example after reading.
    func open() async {
        if let book {
            downloads.check([book])
            if bookState == .notOnPhone || bookState == .failed { showsBookBlock = true }
        }
        async let live: Void = room.open()
        await sendMyPlace()
        await live
    }

    /// Sends the message to the readers picked in "Send to". The field empties when it was sent.
    func send() async {
        guard canSend else { return }
        let text = draft
        if await room.send(text) {
            if draft == text { draft = "" }
        } else {
            sendFailed = true
        }
    }

    /// "Ask AI": asks the only member at once, or opens the Ask sheet.
    func askAI() async {
        guard canAskAI else { return }
        if members.count == 1 {
            await ask(members[0])
        } else {
            showsAskSheet = true
        }
    }

    /// "Ask Margo" in the Ask sheet. The question goes to the club like any message,
    /// then the member's answer comes into the chat. The words stay in the field if sending fails.
    func ask(_ member: AIMember) async {
        showsAskSheet = false
        guard canAskAI else { return }
        let text = draft
        guard await room.send(text) else {
            sendFailed = true
            return
        }
        if draft == text { draft = "" }
        await answer(text.trimmingCharacters(in: .whitespacesAndNewlines), by: member)
    }

    /// "Try again" after an answer didn't come. The question is already in the chat, so only the answer is asked again.
    func retryAsk() async {
        guard let unanswered, answering == nil, !isOffline else { return }
        await answer(unanswered.text, by: unanswered.member)
    }

    /// Listen or Stop on an AI member's answer.
    func listen(to message: ClubMessage) {
        guard let member = message.aiMember.flatMap(AIMember.init(rawValue:)),
              let text = message.voiceText, let language = message.voiceLanguage
        else { return }
        listen.tap(Self.voiceID(of: message), text: text, language: language, voice: member.voice)
    }

    /// "Get the book", and "Try again" after a failed download.
    func getBook() {
        guard let book, canGetBook else { return }
        downloads.start(book)
    }

    /// Tells the club the furthest chapter I reached in its book on this phone.
    func sendMyPlace() async {
        guard let id = club.gutenbergID,
              let place = await places.furthestPlace(inBook: Self.readerID(of: id))
        else { return }
        await room.setMyPlace(chapter: place.chapter, progress: place.progress)
    }

    // MARK: Helpers

    /// Asks the server, which posts the answer in the club chat with my chapter,
    /// so friends who haven't reached it can't read it.
    private func answer(_ text: String, by member: AIMember) async {
        guard let file = readerBook?.file else { return }
        answering = member
        askFailure = nil
        unanswered = (text, member)
        defer { answering = nil }
        do {
            let book: BookIndex
            if let index {
                book = index
            } else {
                book = try await loadIndex(file)
                index = book
            }
            let question = ReaderQuestion(
                text: text,
                reachedChapter: room.myChapter,
                club: ClubAskTarget(clubId: club.id, aiMember: member.rawValue)
            )
            _ = try await answers.answer(question, in: book)
            unanswered = nil
            // Live chat brings the answer too. This catches it if live chat is away.
            await room.reloadMessages()
        } catch is CancellationError {
            askFailure = nil
        } catch {
            let failure = ChatFailure(AppError.from(error))
            if failure == .dailyLimit { dailyLimit.reached() }
            askFailure = failure
        }
    }

    /// The Listen model keys answers by UUID; a club message has a number.
    static func voiceID(of message: ClubMessage) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012llx", message.id)) ?? UUID()
    }

    /// The reader's ID for a free book, such as "gutenberg-2852".
    static func readerID(of gutenbergID: Int) -> String {
        "gutenberg-\(gutenbergID)"
    }

    private var trimmedDraft: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
