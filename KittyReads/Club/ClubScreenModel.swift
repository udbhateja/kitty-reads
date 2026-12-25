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

    /// "Ask AI" stays turned off: the server can't post an AI member's answer
    /// in a club yet (messages from an AI member can't be inserted by the app,
    /// and no server function writes them).
    let canAskAI = false

    private let places: any ReadingPlaces
    private let network: any NetworkStatus

    init(room: ClubRoom, downloads: BookDownloads, places: any ReadingPlaces, network: any NetworkStatus,
         recaps: RecapsModel? = nil) {
        self.room = room
        self.recaps = recaps ?? AppRecaps.model(room: room, network: network)
        self.downloads = downloads
        self.places = places
        self.network = network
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

    /// The reader's ID for a free book, such as "gutenberg-2852".
    static func readerID(of gutenbergID: Int) -> String {
        "gutenberg-\(gutenbergID)"
    }

    private var trimmedDraft: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
