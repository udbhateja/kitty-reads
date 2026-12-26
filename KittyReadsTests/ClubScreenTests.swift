import Foundation
import Testing
@testable import KittyReads

private let me = UUID()
private let friend = UUID()

private func club(code: String = "KT7Q4M", gutenbergID: Int? = 2852) -> Club {
    Club(id: UUID(), name: "Sunday Kitty", inviteCode: code, bookTitle: "The Hound of the Baskervilles",
         gutenbergID: gutenbergID, createdAt: .distantPast)
}

private func member(_ id: UUID, chapter: Int = 1) -> ClubMember {
    ClubMember(userID: id, name: id == me ? "Neha" : "Asha", currentChapter: chapter,
               chapterProgress: 0, joinedAt: .distantPast)
}

private func cache() -> ClubCache {
    ClubCache(folder: URL.temporaryDirectory.appending(path: "club-screen-\(UUID().uuidString)"))
}

private struct ListShelf: BookShelf {
    var list: [ShelfBook] = []
    func books() async throws -> [ShelfBook] { list }
    func remove(_ book: ShelfBook) async throws {}
}

private func shelfBook(_ id: String, _ title: String) -> ShelfBook {
    ShelfBook(id: id, title: title, author: "An Author", file: URL.temporaryDirectory)
}

/// Gives the same place for every book.
private struct OnePlace: ReadingPlaces {
    let place: FurthestPlace?
    func furthestPlace(inBook id: String) async -> FurthestPlace? { place }
}

// MARK: Start or join

@MainActor
struct StartOrJoinTests {
    private func model(
        service: FakeClubService = FakeClubService(myUserID: me),
        books: [ShelfBook] = [shelfBook("gutenberg-2852", "The Hound")],
        network: FakeNetworkStatus = FakeNetworkStatus()
    ) -> (StartOrJoinModel, MyClubs) {
        let clubs = MyClubs(service: service, cache: cache())
        return (StartOrJoinModel(clubs: clubs, shelf: ListShelf(list: books), network: network), clubs)
    }

    @Test func onlyFreeBooksCanBePicked() async {
        let (model, _) = model(books: [
            shelfBook("gutenberg-2852", "The Hound"),
            shelfBook("my-own-file", "My notes"),
            shelfBook("gutenberg-1342", "Pride and Prejudice"),
        ])

        await model.loadBooks()

        #expect(model.books?.map(\.id) == [2852, 1342])
    }

    @Test func startNeedsANameAndAPickedBook() async throws {
        let (model, _) = model()
        await model.loadBooks()
        let hound = try #require(model.books?.first)
        #expect(!model.canStart)

        model.clubName = "   "
        model.pick(hound)
        #expect(!model.canStart) // A name of only spaces is empty.

        model.clubName = "Sunday Kitty"
        #expect(model.canStart)

        model.pick(hound) // Tapping the picked book unpicks it.
        #expect(model.pickedBookID == nil)
        #expect(!model.canStart)
    }

    @Test func startingMakesTheClubAndPutsItOnHome() async throws {
        let (model, clubs) = model()
        await model.loadBooks()
        model.clubName = "  Sunday Kitty "
        model.pick(try #require(model.books?.first))

        let started = try #require(await model.start())

        #expect(started.name == "Sunday Kitty")
        #expect(started.gutenbergID == 2852)
        #expect(started.bookTitle == "The Hound")
        #expect(clubs.clubs.first == started)
    }

    @Test func theCodeTakesOnlySixCapitalLettersAndNumbers() {
        let (model, _) = model()

        model.type(code: "kt7-q 4m9z")

        #expect(model.code == "KT7Q4M")
        #expect(model.canJoin)

        model.type(code: "KT7")
        #expect(!model.canJoin)
    }

    @Test func aWrongCodeSaysSoUntilTheCodeChanges() async {
        let (model, _) = model(service: FakeClubService(myUserID: me, clubs: [club(code: "KT7Q4M")]))
        model.type(code: "KT7Q4N")

        let joined = await model.join()

        #expect(joined == nil)
        #expect(model.problem == .wrongCode("KT7Q4N"))
        #expect(model.code == "KT7Q4N") // The field keeps the code.
        #expect(model.codeHint == "Check it with your friend. A code has 6 letters and numbers.")

        model.type(code: "KT7Q4")

        #expect(model.problem == nil)
        #expect(model.codeHint == "A code has 6 letters and numbers.")
    }

    @Test func theRightCodeJoinsTheClub() async throws {
        let sunday = club(code: "KT7Q4M")
        let (model, clubs) = model(service: FakeClubService(myUserID: me, clubs: [sunday]))
        model.type(code: "kt7q4m")

        #expect(try #require(await model.join()) == sunday)
        #expect(clubs.clubs == [sunday])
    }

    @Test func noInternetTurnsBothButtonsOffAndKeepsWhatWasTyped() async throws {
        let network = FakeNetworkStatus(isOnline: false)
        let (model, _) = model(network: network)
        await model.loadBooks()
        model.clubName = "Sunday Kitty"
        model.pick(try #require(model.books?.first))
        model.type(code: "KT7Q4M")

        #expect(model.isOffline)
        #expect(!model.canStart)
        #expect(!model.canJoin)
        #expect(model.clubName == "Sunday Kitty")

        network.isOnline = true
        #expect(!model.isOffline)
        #expect(model.canStart)
        #expect(model.canJoin)
    }

    @Test func otherProblemsSayThatDidntWork() async {
        let service = FakeClubService(myUserID: me, error: .server(status: 500))
        let (model, _) = model(service: service)
        model.type(code: "KT7Q4M")

        #expect(await model.join() == nil)
        #expect(model.problem == .didntWork(.join))

        // A request that finds no internet shows the no-internet strip.
        await service.setError(.noInternet)
        #expect(await model.join() == nil)
        #expect(model.problem == .offline)
        #expect(model.isOffline)
        #expect(model.canJoin) // Tapping again tries again.
    }

    @Test func clubNamesStopAtTheServersLimit() {
        let (model, _) = model()

        model.clubName = String(repeating: "a", count: 80)

        #expect(model.clubName.count == StartOrJoinModel.nameLimit)
    }
}

// MARK: Club screen

@MainActor
struct ClubScreenTests {
    private func screen(
        _ service: FakeClubService,
        club: Club = club(),
        onPhone: Set<Int> = [],
        place: FurthestPlace? = nil,
        network: FakeNetworkStatus = FakeNetworkStatus(),
        members: [AIMember] = AIMember.allCases,
        answers: any AnswerService = FakeAnswerService()
    ) -> ClubScreenModel {
        let model = ClubScreenModel(
            room: ClubRoom(club: club, myUserID: me, service: service, cache: cache()),
            downloads: BookDownloads(downloader: FakeBookDownloader(onPhone: onPhone)),
            places: OnePlace(place: place),
            network: network,
            members: members,
            answers: answers,
            loadIndex: { _ in FakeAnswerService.sampleBook },
            dailyLimit: DailyLimit(defaults: UserDefaults(suiteName: "club-ask-\(UUID().uuidString)")!),
            voice: FakeVoiceService()
        )
        if let book = model.book { model.downloads.check([book]) }
        return model
    }

    /// Opens the screen, waits until the fake has delivered everything
    /// (and until `done` is true, or 2 seconds), then closes it.
    private func openAndClose(
        _ model: ClubScreenModel,
        _ service: FakeClubService,
        until done: () async -> Bool = { true }
    ) async throws {
        let task = Task { await model.open() }
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(2)
        while clock.now < deadline {
            let delivered = await service.didDeliver
            if delivered, await done() { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        task.cancel()
        await task.value
    }

    @Test func sendNeedsWordsAndTheInternet() {
        let network = FakeNetworkStatus()
        let model = screen(FakeClubService(myUserID: me), network: network)
        #expect(!model.canSend)

        model.draft = "  "
        #expect(!model.canSend)

        model.draft = "Kya chapter tha!"
        #expect(model.canSend)

        network.isOnline = false
        #expect(!model.canSend)
        #expect(model.draft == "Kya chapter tha!") // The field keeps it.
    }

    // MARK: Ask AI (ticket 6.5)

    @Test func askAINeedsWordsTheBookAndTheInternet() {
        let network = FakeNetworkStatus()
        let withBook = screen(FakeClubService(myUserID: me), onPhone: [2852], network: network)
        #expect(!withBook.canAskAI)
        withBook.draft = "Who is Barrymore?"
        #expect(withBook.canAskAI)
        network.isOnline = false
        #expect(!withBook.canAskAI)

        let noBook = screen(FakeClubService(myUserID: me))
        noBook.draft = "Who is Barrymore?"
        #expect(!noBook.canAskAI)
        #expect(noBook.canSend) // "Send" still works.
        #expect(noBook.showsGetBookHint)
    }

    @Test func withOneMemberAskAIPostsTheQuestionAndAsksHerForThisClubAtMyChapter() async throws {
        let service = FakeClubService(myUserID: me, members: [member(me, chapter: 3)], echoesSends: true)
        let answers = AskLog()
        let model = screen(service, onPhone: [2852], members: [.margo], answers: answers)
        try await openAndClose(model, service) { model.room.myChapter == 3 }
        model.draft = "Who is Barrymore?"

        await model.askAI()

        #expect(!model.showsAskSheet)
        #expect(model.draft.isEmpty)
        #expect(model.room.messages.map(\.body) == ["Who is Barrymore?"])
        let asked = try #require(await answers.questions.first)
        #expect(asked.text == "Who is Barrymore?")
        #expect(asked.reachedChapter == 3)
        #expect(asked.club == ClubAskTarget(clubId: model.club.id, aiMember: 1))
        #expect(model.answering == nil)
        #expect(model.askFailure == nil)
    }

    @Test func withThreeMembersTheAskSheetOpensAndKeepsTheWordsUntilOneIsPicked() async throws {
        let service = FakeClubService(myUserID: me, echoesSends: true)
        let answers = AskLog()
        let model = screen(service, onPhone: [2852], answers: answers)
        model.draft = "Who is Barrymore?"

        await model.askAI()

        #expect(model.showsAskSheet)
        #expect(model.draft == "Who is Barrymore?")
        #expect(model.room.messages.isEmpty)
        #expect(model.askSheetText == "Your club will see the question and the answer.")

        await model.ask(.paige)

        #expect(!model.showsAskSheet)
        #expect(model.draft.isEmpty)
        #expect(await answers.questions.map(\.club?.aiMember) == [3])
    }

    @Test func theAskSheetSaysWhenFriendsSeeItWhileOneIsBehind() async throws {
        let service = FakeClubService(myUserID: me, members: [member(me, chapter: 9), member(friend, chapter: 2)])
        let model = screen(service, onPhone: [2852])
        try await openAndClose(model, service) { model.room.myChapter == 9 }

        #expect(model.askSheetText == "Friends see the question and the answer when they reach Chapter 9.")
    }

    @Test func aQuestionThatDidntSendAsksNothing() async {
        let answers = AskLog()
        let model = screen(FakeClubService(myUserID: me), onPhone: [2852], members: [.margo], answers: answers)
        model.draft = "Who is Barrymore?"

        await model.askAI()

        #expect(model.sendFailed)
        #expect(model.draft == "Who is Barrymore?")
        #expect(await answers.questions.isEmpty)
    }

    @Test func theDailyLimitTurnsOffAskAIButNotSend() async {
        let service = FakeClubService(myUserID: me, echoesSends: true)
        let model = screen(service, onPhone: [2852], members: [.margo], answers: AskLog(results: [.failure(.server(status: 429))]))
        model.draft = "Who is Barrymore?"

        await model.askAI()

        #expect(model.askFailure == .dailyLimit)
        #expect(model.isAtDailyLimit)
        model.draft = "Anyone there?"
        #expect(!model.canAskAI)
        #expect(model.canSend)
    }

    @Test func tryAgainAsksOnlyForTheAnswer() async {
        let service = FakeClubService(myUserID: me, echoesSends: true)
        let answers = AskLog(results: [.failure(.server(status: 500))])
        let model = screen(service, onPhone: [2852], members: [.quill], answers: answers)
        model.draft = "Who is Barrymore?"

        await model.askAI()
        #expect(model.askFailure == .didntWork)

        await model.retryAsk()

        #expect(model.askFailure == nil)
        #expect(model.room.messages.count == 1) // The question was sent once.
        #expect(await answers.questions.map(\.text) == ["Who is Barrymore?", "Who is Barrymore?"])
        #expect(await answers.questions.map(\.club?.aiMember) == [2, 2])
    }

    @Test func anAnswerToMyQuestionShowsEvenFromALaterChapterAndSaysWhoItAnswers() async throws {
        let answer = ClubMessage(id: 5, clubID: UUID(), senderID: nil, aiMember: 1, body: "Barrymore is the butler.",
                                 chapter: 6, forEveryone: false, createdAt: .now, askedBy: me,
                                 quoteText: "Barrymore the butler.", quoteChapter: 6, voiceText: "Barrymore is the butler.",
                                 voiceLanguage: .english)
        let theirs = ClubMessage(id: 6, clubID: UUID(), senderID: nil, aiMember: 2, body: "Hugo.",
                                 chapter: 1, forEveryone: false, createdAt: .now, askedBy: friend)
        let service = FakeClubService(myUserID: me, members: [member(me, chapter: 2), member(friend, chapter: 2)],
                                      messages: [answer, theirs])
        let model = screen(service, onPhone: [2852])
        try await openAndClose(model, service) { model.room.messages.count == 2 }

        #expect(model.room.visibleMessages.map(\.id) == [5, 6])
        #expect(model.answeringText(of: answer) == "Answering you")
        #expect(model.answeringText(of: theirs) == "Answering Asha")
        #expect(answer.quote == AskReply.Quote(chapter: 6, text: "Barrymore the butler."))
        #expect(theirs.quote == nil)
        #expect(ClubScreenModel.voiceID(of: answer) != ClubScreenModel.voiceID(of: theirs))
    }

    @Test func lookingTextNamesTheChaptersRead() async throws {
        let service = FakeClubService(myUserID: me, members: [member(me, chapter: 12)])
        let model = screen(service)
        #expect(model.lookingText == "Looking in Chapter 1")
        try await openAndClose(model, service) { model.room.myChapter == 12 }
        #expect(model.lookingText == "Looking in Chapters 1 to 12")
    }

    @Test func aMessageFromTheServerReadsTheAIFieldsAndAnOldSavedOneStillReads() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let row = """
        {"id":7,"club_id":"4dcff5be-10d7-46a7-aea4-f9947e719079","sender_id":null,"ai_member":3,"body":"Hugo.",
         "chapter":2,"for_everyone":false,"created_at":"2026-12-26T10:00:00Z","asked_by":"\(me.uuidString.lowercased())",
         "quote_text":"Hugo held the Manor.","quote_chapter":1,"voice_text":"ह्यूगो।","voice_language":"hi-IN"}
        """
        let message = try decoder.decode(ClubMessage.self, from: Data(row.utf8))
        #expect(message.askedBy == me)
        #expect(message.voiceLanguage == .hindi)
        #expect(message.quote?.chapter == 1)

        let old = """
        {"id":8,"club_id":"4dcff5be-10d7-46a7-aea4-f9947e719079","sender_id":"\(me.uuidString)","ai_member":null,
         "body":"Hi","chapter":1,"for_everyone":true,"created_at":"2026-12-26T10:00:00Z"}
        """
        let plain = try decoder.decode(ClubMessage.self, from: Data(old.utf8))
        #expect(plain.askedBy == nil)
        #expect(plain.voiceText == nil)
    }

    @Test func aSentMessageEmptiesTheFieldAndGoesBackToMyChapter() async {
        let service = FakeClubService(myUserID: me)
        let reply = ClubMessage(id: 1, clubID: UUID(), senderID: me, aiMember: nil, body: "Hello",
                                chapter: 1, forEveryone: true, createdAt: .now)
        await service.set(sendReply: reply)
        let model = screen(service)
        model.room.sendTo = .everyone
        model.draft = "Hello"

        await model.send()

        #expect(model.draft.isEmpty)
        #expect(!model.sendFailed)
        #expect(model.room.sendTo == .myChapter)
        #expect(model.room.messages == [reply])
    }

    @Test func aMessageThatDidntSendStaysInTheField() async {
        let service = FakeClubService(myUserID: me) // No reply set: sending fails.
        let model = screen(service)
        model.draft = "Hello"

        await model.send()

        #expect(model.sendFailed)
        #expect(model.draft == "Hello")

        model.draft = "Hello again"
        #expect(!model.sendFailed) // The note goes when the words change.
    }

    @Test func withoutTheBookTheChatSaysToGetIt() async throws {
        let service = FakeClubService(myUserID: me, members: [member(me)])
        let model = screen(service)

        try await openAndClose(model, service)

        #expect(model.showsBookBlock)
        #expect(model.bookState == .notOnPhone)
        #expect(!model.showsGetBookHint)
        model.draft = "Chapter 3 kab?"
        #expect(model.showsGetBookHint)
        #expect(model.canSend) // "Send" still works without the book.
    }

    @Test func theBookBlockStaysAfterTheBookArrives() async throws {
        let service = FakeClubService(myUserID: me, members: [member(me)])
        let model = screen(service)
        try await openAndClose(model, service)

        model.getBook()
        while case .downloading = model.bookState {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(model.bookState == .onPhone)
        #expect(model.showsBookBlock)
        #expect(model.readerBook?.id == "gutenberg-2852")
        model.draft = "Chapter 3 kab?"
        #expect(!model.showsGetBookHint)
    }

    @Test func withTheBookOnThePhoneThereIsNoBookBlock() async throws {
        let service = FakeClubService(myUserID: me, members: [member(me)])
        let model = screen(service, onPhone: [2852])

        try await openAndClose(model, service)

        #expect(!model.showsBookBlock)
        #expect(model.isBookOnPhone)
    }

    @Test func noInternetTurnsOffGetTheBook() {
        let model = screen(FakeClubService(myUserID: me), network: FakeNetworkStatus(isOnline: false))

        #expect(!model.canGetBook)
    }

    @Test func theInviteShowsOnlyUntilTheFirstFriendJoins() async throws {
        let service = FakeClubService(myUserID: me, members: [member(me)])
        let model = screen(service)
        #expect(!model.showsInvite) // Not before the members have loaded.

        try await openAndClose(model, service)
        #expect(model.showsInvite)

        let withFriend = FakeClubService(myUserID: me, members: [member(me), member(friend)])
        let again = screen(withFriend)
        try await openAndClose(again, withFriend)
        #expect(!again.showsInvite)
    }

    @Test func openingSendsTheFurthestChapterIReachedInTheBook() async throws {
        let service = FakeClubService(myUserID: me, members: [member(me), member(friend, chapter: 1)])
        let model = screen(service, onPhone: [2852], place: FurthestPlace(chapter: 3, progress: 0.5))

        try await openAndClose(model, service) { await service.savedChapters == [3] }

        #expect(await service.savedChapters == [3])
        #expect(model.room.myChapter == 3)
        #expect(model.room.showsSendTo) // Asha is behind me now.
    }

    @Test func aPlaceSentOfflineIsNotUndoneByTheSavedCopy() async throws {
        let sunday = club()
        let saved = cache()
        try await saved.saveChat(ClubCache.Chat(members: [member(me, chapter: 1)], messages: [], hiddenMessages: []),
                                 for: sunday.id)
        let service = FakeClubService(myUserID: me, error: .noInternet)
        let room = ClubRoom(club: sunday, myUserID: me, service: service, cache: saved)

        await room.setMyPlace(chapter: 3, progress: 0)
        let task = Task { await room.open() }
        while room.members.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        task.cancel()
        await task.value

        #expect(room.myChapter == 3)
    }

    @Test func longMessagesStopAtTheServersLimit() {
        let model = screen(FakeClubService(myUserID: me))

        model.draft = String(repeating: "a", count: 2100)

        #expect(model.draft.count == ClubScreenModel.messageLimit)
    }

    @Test func theReaderKnowsWhenABookIsAClubBook() async {
        let clubs = MyClubs(service: FakeClubService(myUserID: me, clubs: [club(gutenbergID: 2852)]), cache: cache())
        await clubs.load()

        #expect(clubs.hasClub(readingBook: "gutenberg-2852"))
        #expect(!clubs.hasClub(readingBook: "gutenberg-1342"))
    }

    @Test func aHiddenMessageShowsAfterMyChapterGoesUp() async throws {
        let later = ClubMessage(id: 2, clubID: UUID(), senderID: friend, aiMember: nil, body: "Chapter 9 words",
                                chapter: 9, forEveryone: false, createdAt: .now)
        let before = FakeClubService(myUserID: me, members: [member(me, chapter: 2), member(friend, chapter: 9)],
                                     gated: [later])
        let onTwo = screen(before)
        try await openAndClose(onTwo, before)

        #expect(onTwo.room.chatItems.map(\.id) == [2])
        guard case .hidden(let placeholder) = onTwo.room.chatItems.first else {
            Issue.record("Chapter 9 should be hidden on Chapter 2")
            return
        }
        #expect(placeholder.chapter == 9)

        // I read on to Chapter 9 and come back to the club.
        let after = FakeClubService(myUserID: me, members: [member(me, chapter: 2), member(friend, chapter: 9)],
                                    gated: [later])
        let onNine = screen(after, onPhone: [2852], place: FurthestPlace(chapter: 9, progress: 0))
        try await openAndClose(onNine, after) {
            if case .message = onNine.room.chatItems.first { true } else { false }
        }

        #expect(onNine.room.chatItems == [.message(later)])
    }

    @Test func aBookNeverOpenedSendsNothing() async throws {
        let service = FakeClubService(myUserID: me, members: [member(me)])
        let model = screen(service, place: nil)

        try await openAndClose(model, service)

        #expect(await service.savedChapters.isEmpty)
    }
}

// MARK: Pieces

struct ClubPiecesTests {
    @Test func aTileShowsTheFirstLetterInCapitals() {
        #expect(LetterTile.letter(of: "asha") == "A")
        #expect(LetterTile.letter(of: "  ritu") == "R")
        #expect(LetterTile.letter(of: "") == "?")
    }

    @Test func aFriendAlwaysGetsTheSameTileColor() throws {
        let id = try #require(UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF"))
        let first = LetterTile.colorIndex(for: id)
        #expect(LetterTile.colorIndex(for: id) == first)
        #expect((0..<4).contains(first))
    }

    @Test func voiceOverReadsTheCodeLetterByLetter() {
        #expect(CodeTiles.spokenCode("KT7Q4M") == "Invite code K T 7 Q 4 M")
    }

    @Test func theInviteHasTheCode() {
        #expect(ClubInvite.message(for: club(code: "KT7Q4M")).contains("KT7Q4M"))
    }
}


/// Answers like the server, and keeps every question it was asked.
private actor AskLogState {
    var questions: [ReaderQuestion] = []
    var results: [Result<MemberAnswer, AppError>]

    init(results: [Result<MemberAnswer, AppError>]) { self.results = results }

    func next(_ question: ReaderQuestion) -> Result<MemberAnswer, AppError> {
        questions.append(question)
        return results.isEmpty ? .success(FakeAnswerService.sampleAnswer) : results.removeFirst()
    }
}

private struct AskLog: AnswerService {
    private let state: AskLogState

    init(results: [Result<MemberAnswer, AppError>] = []) {
        state = AskLogState(results: results)
    }

    var questions: [ReaderQuestion] {
        get async { await state.questions }
    }

    func answer(_ question: ReaderQuestion, in book: BookIndex) async throws -> MemberAnswer {
        try await state.next(question).get()
    }
}
