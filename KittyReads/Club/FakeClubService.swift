import Foundation

/// For tests and previews. Set what the "server" holds, then use it like the live one.
actor FakeClubService: ClubService {
    /// Whose row `setMyPlace` changes.
    private let myUserID: UUID
    var clubs: [Club] = []
    var membersList: [ClubMember] = []
    var messageList: [ClubMessage] = []
    var hiddenList: [HiddenMessage] = []
    /// What `watch` delivers, once.
    var changes: [ClubChange] = []
    /// What `send` gives back.
    var sendReply: ClubMessage?
    /// For the simulator demo: `send` adds the message to the chat, like the server.
    var echoesSends = false
    /// Messages the fake hides like the server's access rule: each one is in `messages`
    /// once my chapter reaches it (or it is for everyone), and in `hiddenMessages` until then.
    var gatedMessages: [ClubMessage] = []
    /// Thrown by every request while set, like a phone with no internet.
    var error: AppError?
    /// Runs once, after `members` has read its list and before it returns it,
    /// to test a change made while a load is on its way.
    var whileLoadingMembers: (@Sendable () async -> Void)?
    /// The chapters the server was told, in order.
    private(set) var savedChapters: [Int] = []
    /// True when `watch` has delivered everything.
    private(set) var didDeliver = false

    init(
        myUserID: UUID,
        clubs: [Club] = [],
        members: [ClubMember] = [],
        messages: [ClubMessage] = [],
        hidden: [HiddenMessage] = [],
        gated: [ClubMessage] = [],
        echoesSends: Bool = false,
        error: AppError? = nil
    ) {
        self.myUserID = myUserID
        self.clubs = clubs
        membersList = members
        messageList = messages
        hiddenList = hidden
        gatedMessages = gated
        self.echoesSends = echoesSends
        self.error = error
    }

    func set(
        clubs: [Club] = [],
        members: [ClubMember] = [],
        messages: [ClubMessage] = [],
        hidden: [HiddenMessage] = [],
        changes: [ClubChange] = [],
        sendReply: ClubMessage? = nil
    ) {
        self.clubs = clubs
        membersList = members
        messageList = messages
        hiddenList = hidden
        self.changes = changes
        self.sendReply = sendReply
    }

    func setError(_ error: AppError?) { self.error = error }

    nonisolated var currentUserID: UUID? { myUserID }

    func setWhileLoadingMembers(_ action: (@Sendable () async -> Void)?) {
        whileLoadingMembers = action
    }

    func myClubs() async throws -> [Club] {
        try check()
        return clubs
    }

    func createClub(name: String, bookTitle: String, gutenbergID: Int?) async throws -> Club {
        try check()
        let club = Club(id: UUID(), name: name, inviteCode: "ABC234", bookTitle: bookTitle,
                        gutenbergID: gutenbergID, createdAt: .now)
        clubs.insert(club, at: 0)
        return club
    }

    func joinClub(code: String) async throws -> Club {
        try check()
        guard let club = clubs.first(where: { $0.inviteCode == code }) else {
            throw ClubError.noClubWithCode(code)
        }
        return club
    }

    func members(of clubID: UUID) async throws -> [ClubMember] {
        try check()
        let list = membersList
        if let action = whileLoadingMembers {
            whileLoadingMembers = nil
            await action()
        }
        return list
    }

    func messages(in clubID: UUID) async throws -> [ClubMessage] {
        try check()
        let open = gatedMessages.filter { $0.forEveryone || $0.chapter <= myChapter }
        return (messageList + open).sorted { $0.id < $1.id }
    }

    func hiddenMessages(in clubID: UUID) async throws -> [HiddenMessage] {
        try check()
        let closed = gatedMessages.filter { !$0.forEveryone && $0.chapter > myChapter }.map { message in
            HiddenMessage(id: message.id, clubID: message.clubID, senderID: message.senderID,
                          aiMember: message.aiMember, chapter: message.chapter, createdAt: message.createdAt)
        }
        return (hiddenList + closed).sorted { $0.id < $1.id }
    }

    /// My chapter, as the server has it.
    private var myChapter: Int {
        membersList.first { $0.userID == myUserID }?.currentChapter ?? 1
    }

    func send(_ text: String, in clubID: UUID, chapter: Int, forEveryone: Bool) async throws -> ClubMessage {
        try check()
        if echoesSends {
            let id = (messageList.map(\.id) + hiddenList.map(\.id) + gatedMessages.map(\.id)).max().map { $0 + 1 } ?? 1
            let message = ClubMessage(id: id, clubID: clubID, senderID: myUserID, aiMember: nil, body: text,
                                      chapter: chapter, forEveryone: forEveryone, createdAt: .now)
            messageList.append(message)
            return message
        }
        guard let sendReply else { throw AppError.server(status: nil) }
        return sendReply
    }

    func setMyPlace(chapter: Int, progress: Double, in clubID: UUID) async throws {
        try check()
        savedChapters.append(chapter)
        if let index = membersList.firstIndex(where: { $0.userID == myUserID }) {
            membersList[index].currentChapter = chapter
            membersList[index].chapterProgress = progress
        }
    }

    nonisolated(nonsending)
    func watch(_ clubID: UUID, onChange: (ClubChange) async -> Void) async throws {
        try await check()
        for change in await takeChanges() {
            await onChange(change)
        }
        await delivered()
    }

    private func check() throws {
        if let error { throw error }
    }

    private func takeChanges() -> [ClubChange] {
        defer { changes = [] }
        return changes
    }

    private func delivered() { didDeliver = true }
}
