import Foundation
import Supabase
import Testing
@testable import KittyReads

private let clubID = UUID()
private let me = UUID()
private let friend = UUID()

private let club = Club(id: clubID, name: "Test club", inviteCode: "ABC234", bookTitle: "A book",
                        gutenbergID: 1, createdAt: .distantPast)

private func member(_ id: UUID, chapter: Int) -> ClubMember {
    ClubMember(userID: id, name: id == me ? "Me" : "Asha", currentChapter: chapter,
               chapterProgress: 0, joinedAt: .distantPast)
}

private func message(_ id: Int64, chapter: Int, from sender: UUID = friend,
                     forEveryone: Bool = false) -> ClubMessage {
    ClubMessage(id: id, clubID: clubID, senderID: sender, aiMember: nil, body: "Message \(id)",
                chapter: chapter, forEveryone: forEveryone, createdAt: .distantPast)
}

private func hidden(_ id: Int64, chapter: Int) -> HiddenMessage {
    HiddenMessage(id: id, clubID: clubID, senderID: friend, aiMember: nil, chapter: chapter,
                  createdAt: .distantPast)
}

/// A folder with a space in its name, like Application Support.
private func spacedFolder() -> URL {
    URL.temporaryDirectory.appending(path: "Club tests \(UUID().uuidString)", directoryHint: .isDirectory)
}

@MainActor
private func makeRoom(_ service: FakeClubService) -> ClubRoom {
    ClubRoom(club: club, myUserID: me, service: service, cache: ClubCache(folder: spacedFolder()))
}

/// Opens the chat, waits until the fake has delivered everything, then closes it.
@MainActor
private func openAndClose(_ room: ClubRoom, _ service: FakeClubService) async throws {
    let task = Task { await room.open() }
    while await !service.didDeliver {
        try await Task.sleep(for: .milliseconds(10))
    }
    task.cancel()
    await task.value
}

@MainActor
struct ClubTests {
    @Test func savedCopyLoadsFromAFolderWithASpace() async throws {
        let cache = ClubCache(folder: spacedFolder())
        try await cache.saveClubs([club])
        #expect(try await cache.clubs() == [club])

        try await cache.removeAll()
        #expect(try await cache.clubs() == nil)
    }

    @Test func onlyAChannelThatWasSubscribedCanClose() {
        var watcher = ChannelStatusWatcher()
        let statuses: [RealtimeChannelStatus] = [.unsubscribed, .subscribing, .subscribed, .unsubscribed]

        #expect(statuses.map { watcher.action(for: $0) } == [.ignore, .ignore, .connected, .closed])
    }

    @Test func laterChaptersShowOnlyAsPlaceholders() async throws {
        let service = FakeClubService(myUserID: me)
        await service.set(
            members: [member(me, chapter: 2), member(friend, chapter: 5)],
            messages: [message(1, chapter: 2), message(2, chapter: 3),
                       message(3, chapter: 4, from: me), message(4, chapter: 5, forEveryone: true)],
            hidden: [hidden(1, chapter: 2), hidden(5, chapter: 3)]
        )
        let room = makeRoom(service)
        try await openAndClose(room, service)

        #expect(room.visibleMessages.map(\.id) == [1, 3, 4])
        #expect(room.chatItems == [
            .message(message(1, chapter: 2)),
            .message(message(3, chapter: 4, from: me)),
            .message(message(4, chapter: 5, forEveryone: true)),
            .hidden(hidden(5, chapter: 3)),
        ])
    }

    @Test func aMessageIsAddedOnceAndInOrder() async throws {
        let service = FakeClubService(myUserID: me)
        await service.set(
            members: [member(me, chapter: 3)],
            changes: [.message(message(2, chapter: 1)), .message(message(1, chapter: 1)),
                      .message(message(2, chapter: 1))],
            sendReply: message(2, chapter: 1)
        )
        let room = makeRoom(service)
        try await openAndClose(room, service)
        #expect(await room.send("Hello"))

        #expect(room.messages.map(\.id) == [1, 2])
    }

    @Test func aLoadThatStartedEarlierKeepsMyNewPlace() async throws {
        let service = FakeClubService(myUserID: me)
        await service.set(members: [member(me, chapter: 1)])
        let room = makeRoom(service)
        await service.setWhileLoadingMembers { await room.setMyPlace(chapter: 4, progress: 0) }
        try await openAndClose(room, service)

        #expect(room.myChapter == 4)
        #expect(room.sortedMembers.first?.currentChapter == 4)
    }

    @Test func aPlaceSetOfflineIsSentLater() async throws {
        let service = FakeClubService(myUserID: me)
        await service.set(members: [member(me, chapter: 1)])
        await service.setError(.noInternet)
        let room = makeRoom(service)
        await room.setMyPlace(chapter: 3, progress: 0)
        #expect(await service.savedChapters.isEmpty)

        await service.setError(nil)
        try await openAndClose(room, service)

        #expect(await service.savedChapters.first == 3)
        #expect(room.myChapter == 3)
    }
}
