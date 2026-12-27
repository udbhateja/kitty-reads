import Foundation
import Observation

/// One club's chat and members, kept live.
///
/// Start it from the club screen, and it stops when the screen goes away:
///
///   .task { await room.open() }
///
/// With no internet it shows what was saved on the phone, and `isLive` is false.
@MainActor
@Observable
final class ClubRoom {
    let club: Club
    let myUserID: UUID

    private(set) var members: [ClubMember] = []
    /// Every message I may read, oldest first.
    private(set) var messages: [ClubMessage] = []
    /// Messages from chapters I haven't reached: who wrote them and the chapter only.
    private(set) var hiddenMessages: [HiddenMessage] = []
    /// The chapter I am on in this club's book.
    private(set) var myChapter = 1
    /// How far into that chapter: 0 is the start, 1 is the end.
    private(set) var myProgress = 0.0
    /// True while new messages come in live.
    private(set) var isLive = false
    private(set) var isSending = false
    /// The short sentence for a note strip, or nil.
    private(set) var errorMessage: String?

    /// The "Send to" row. Goes back to my chapter after every message.
    var sendTo: SendTo = .myChapter

    private let service: any ClubService
    private let cache: ClubCache
    /// Where I am, if the server doesn't have it yet: still saving, or saved
    /// while offline. Sent again on the next reload.
    private var unsavedPlace: Place?
    /// The progress the server last got, so small moves aren't sent.
    private var sentProgress = 0.0
    /// Counts my changes, so a reload that started before one
    /// doesn't put the old place back.
    private var placeEdits = 0
    /// Friends see every change live, so progress is sent only in steps this big.
    private let progressStep = 0.1

    private struct Place: Equatable {
        let chapter: Int
        let progress: Double
    }

    init(club: Club, myUserID: UUID, service: any ClubService, cache: ClubCache) {
        self.club = club
        self.myUserID = myUserID
        self.service = service
        self.cache = cache
    }

    // MARK: What the screen shows

    /// Messages to show. The server already hides later chapters; this also
    /// covers saved messages if my chapter went back.
    var visibleMessages: [ClubMessage] {
        messages.filter {
            $0.senderID == myUserID || $0.askedBy == myUserID || $0.forEveryone || $0.chapter <= myChapter
        }
    }

    /// The chat in order: messages I can read, and a placeholder line for each
    /// hidden one ("Asha wrote about Chapter 9"). A placeholder never has words.
    var chatItems: [ChatItem] {
        let readable = visibleMessages
        let readableIDs = Set(readable.map(\.id))
        let hidden = hiddenMessages.filter { $0.chapter > myChapter && !readableIDs.contains($0.id) }
        return (readable.map(ChatItem.message) + hidden.map(ChatItem.hidden)).sorted { $0.id < $1.id }
    }

    /// Me first, then the friend who is furthest.
    var sortedMembers: [ClubMember] {
        members.sorted { a, b in
            if a.userID == myUserID { return true }
            if b.userID == myUserID { return false }
            if a.currentChapter != b.currentChapter { return a.currentChapter > b.currentChapter }
            if a.chapterProgress != b.chapterProgress { return a.chapterProgress > b.chapterProgress }
            return a.joinedAt < b.joinedAt
        }
    }

    /// The "Send to" row shows only while a friend is behind me.
    var showsSendTo: Bool {
        members.contains { $0.userID != myUserID && $0.currentChapter < myChapter }
    }

    /// No friends yet, so the chat shows the invite code at the top.
    var isWaitingForFriends: Bool {
        !members.contains { $0.userID != myUserID }
    }

    /// The friend's name for a message, or nil for an AI member's answer.
    /// A friend who deleted their account shows as "Neha (Deleted)".
    func senderName(of message: ClubMessage) -> String? {
        name(of: message.senderID, deletedName: message.deletedSenderName)
    }

    /// The friend's name for a hidden message, or nil for an AI member's answer.
    func senderName(of hidden: HiddenMessage) -> String? {
        name(of: hidden.senderID, deletedName: hidden.deletedSenderName)
    }

    private func name(of senderID: UUID?, deletedName: String?) -> String? {
        if let deletedName { return SettingsWords.deletedName(deletedName) }
        guard let senderID else { return nil }
        return members.first { $0.userID == senderID }?.name ?? "Reader"
    }

    // MARK: Actions

    /// Shows the saved chat, loads the latest, then stays live until cancelled.
    /// If the connection drops, it tries again every few seconds.
    func open() async {
        await showSaved()
        await reload()
        while !Task.isCancelled {
            do {
                try await service.watch(club.id) { change in
                    await self.apply(change)
                }
            } catch {
                // No internet, or the server is away. The saved chat stays on screen.
            }
            isLive = false
            do {
                try await Task.sleep(for: .seconds(5))
            } catch {
                return // The screen went away.
            }
        }
    }

    /// Sends to the readers picked in "Send to". Returns true when it was sent,
    /// so the screen can clear the text field.
    func send(_ text: String) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isSending else { return false }
        isSending = true
        defer { isSending = false }
        do {
            let message = try await service.send(text, in: club.id, chapter: myChapter,
                                                 forEveryone: sendTo == .everyone)
            add(message)
            sendTo = .myChapter
            errorMessage = nil
            await save()
            return true
        } catch {
            errorMessage = message(for: error)
            return false
        }
    }

    /// The Reader calls this as I read the club's book. It is fine to call it often:
    /// the server gets a new chapter at once, and progress only in steps of 0.1.
    /// Messages from a new chapter show up at once.
    func setMyPlace(chapter: Int, progress: Double) async {
        guard chapter >= 1 else { return }
        let progress = min(max(progress, 0), 1)
        let newChapter = chapter != myChapter
        let movedOn = chapter > myChapter
        myChapter = chapter
        myProgress = progress
        updateMyRow()
        guard newChapter || abs(progress - sentProgress) >= progressStep else { return }

        placeEdits += 1
        let place = Place(chapter: chapter, progress: progress)
        unsavedPlace = place
        do {
            try await service.setMyPlace(chapter: chapter, progress: progress, in: club.id)
            sentProgress = progress
            if unsavedPlace == place { unsavedPlace = nil }
            if movedOn { await reloadMessages() }
        } catch {
            // Stays in `unsavedPlace`, and is sent on the next reload.
        }
    }

    // MARK: Loading

    private func apply(_ change: ClubChange) async {
        switch change {
        case .connected:
            isLive = true
            await reload()
        case .message(let message):
            add(message)
            await save()
        case .hiddenMessage(let hidden):
            guard !hiddenMessages.contains(where: { $0.id == hidden.id }) else { return }
            hiddenMessages.append(hidden)
            hiddenMessages.sort { $0.id < $1.id }
            await save()
        case .progress(let userID, let chapter, let progress):
            if userID == myUserID {
                // My own change coming back, or a move from another phone.
                guard unsavedPlace == nil, chapter != myChapter || progress != myProgress else { return }
                let movedOn = chapter > myChapter
                myChapter = chapter
                myProgress = progress
                sentProgress = progress
                updateMyRow()
                if movedOn { await reloadMessages() }
                return
            }
            guard let index = members.firstIndex(where: { $0.userID == userID }) else {
                await reloadMembers()
                return
            }
            members[index].currentChapter = chapter
            members[index].chapterProgress = progress
        case .memberJoined:
            await reloadMembers()
        }
    }

    private func reload() async {
        if let place = unsavedPlace {
            do {
                try await service.setMyPlace(chapter: place.chapter, progress: place.progress, in: club.id)
                sentProgress = place.progress
                if unsavedPlace == place { unsavedPlace = nil }
            } catch {
                errorMessage = message(for: error)
                return // Still offline.
            }
        }
        await reloadMembers()
        await reloadMessages()
    }

    private func reloadMembers() async {
        let editsBefore = placeEdits
        do {
            members = try await service.members(of: club.id)
            if let me = members.first(where: { $0.userID == myUserID }),
               unsavedPlace == nil, placeEdits == editsBefore {
                myChapter = me.currentChapter
                myProgress = me.chapterProgress
                sentProgress = me.chapterProgress
            }
            updateMyRow()
            errorMessage = nil
            await save()
        } catch {
            errorMessage = message(for: error)
        }
    }

    /// Loads both lists. After I move on, hidden ones I can now read come back
    /// as real messages, and their placeholders go away.
    /// The club screen calls it after an AI member answered, in case live chat missed the answer.
    func reloadMessages() async {
        do {
            async let readable = service.messages(in: club.id)
            async let hidden = service.hiddenMessages(in: club.id)
            (messages, hiddenMessages) = try await (readable, hidden)
            errorMessage = nil
            await save()
        } catch {
            errorMessage = message(for: error)
        }
    }

    // MARK: Helpers

    /// Adds a message once, in order. My own message comes back live too.
    private func add(_ message: ClubMessage) {
        guard !messages.contains(where: { $0.id == message.id }) else { return }
        if let last = messages.last, last.id > message.id {
            messages.append(message)
            messages.sort { $0.id < $1.id }
        } else {
            messages.append(message)
        }
    }

    /// Keeps my own row in Members in step with `myChapter`.
    private func updateMyRow() {
        guard let index = members.firstIndex(where: { $0.userID == myUserID }) else { return }
        members[index].currentChapter = myChapter
        members[index].chapterProgress = myProgress
    }

    private func showSaved() async {
        do {
            guard let saved = try await cache.chat(for: club.id) else { return }
            members = saved.members
            messages = saved.messages
            hiddenMessages = saved.hiddenMessages
            // A place set since the screen opened is newer than the saved copy.
            if placeEdits == 0, let me = saved.members.first(where: { $0.userID == myUserID }) {
                myChapter = me.currentChapter
                myProgress = me.chapterProgress
                sentProgress = me.chapterProgress
            }
        } catch {
            // A broken saved copy: just wait for the server.
        }
    }

    private func save() async {
        do {
            try await cache.saveChat(ClubCache.Chat(members: members, messages: messages, hiddenMessages: hiddenMessages), for: club.id)
        } catch {
            // The saved copy is only for offline. The screen is still right.
        }
    }

    private func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? AppError.from(error).errorDescription ?? ""
    }
}
