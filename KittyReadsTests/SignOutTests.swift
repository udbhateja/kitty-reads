import Foundation
import Testing
@testable import KittyReads

/// Ticket 7.2.2: sign-out leaves no clubs and no meeting recordings on the phone.
@MainActor
struct SignOutTests {
    private func folder(_ name: String) -> URL {
        URL.temporaryDirectory.appending(path: "Sign out \(name) \(UUID().uuidString)", directoryHint: .isDirectory)
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    @Test func cleanupDeletesClubsAndTheRecapsFolder() async throws {
        let me = UUID()
        let club = Club(id: UUID(), name: "Sunday Kitty", inviteCode: "KT7Q4M",
                        bookTitle: "The Hound of the Baskervilles", gutenbergID: 2852, createdAt: .distantPast)

        let clubsFolder = folder("clubs")
        let cache = ClubCache(folder: clubsFolder)
        let clubs = MyClubs(service: FakeClubService(myUserID: me, clubs: [club]), cache: cache)
        await clubs.load()
        #expect(clubs.clubs == [club])
        #expect(try await cache.clubs() == [club])

        // An unfinished recording, its info, and a saved recap.
        let recapsFolder = folder("recaps")
        let store = RecapStore(folder: recapsFolder)
        let meeting = PendingMeeting(id: UUID(), clubID: club.id, recordedAt: .now, seconds: 20,
                                     loudest: -20, stoppedAtLimit: false)
        try await store.save(meeting)
        try Data("audio".utf8).write(to: store.audioFile(for: meeting.id))
        try await store.saveRecaps([], in: club.id)
        #expect(await store.pending(in: club.id) == [meeting])

        try await SignOutCleanup(clubs: clubs, recaps: store).run()

        #expect(!exists(recapsFolder))
        #expect(!exists(clubsFolder))
        #expect(clubs.clubs.isEmpty)
        #expect(await store.pending(in: club.id).isEmpty)
    }

    @Test func cleanupWorksWhenNothingWasSaved() async throws {
        let clubs = MyClubs(service: FakeClubService(myUserID: UUID()), cache: ClubCache(folder: folder("clubs")))
        let recapsFolder = folder("recaps")
        try await SignOutCleanup(clubs: clubs, recaps: RecapStore(folder: recapsFolder)).run()
        #expect(!exists(recapsFolder))
    }
}
