import Foundation

/// The Home the app uses.
enum AppHome {
    static func make() -> HomeModel {
        HomeModel(shelf: PhoneBookShelf(), clubs: makeClubs(), network: makeNetwork())
    }

    private static func makeClubs() -> MyClubs {
        #if DEBUG
        if let demo = HomeDemo.clubs { return demo }
        #endif
        let service = SupabaseClubService(client: SupabaseBackend.app.client)
        return MyClubs(service: service, cache: ClubCache())
    }

    private static func makeNetwork() -> any NetworkStatus {
        #if DEBUG
        if HomeDemo.isOffline { return FakeNetworkStatus(isOnline: false) }
        #endif
        return NetworkMonitor()
    }
}

#if DEBUG
/// For checking Home in the simulator with no server.
///
///   -homeClubs demo    two made-up clubs, not the server's
///   -homeOffline YES   Home acts as if there is no internet
///
/// With both, the clubs come from the copy the last demo run saved on the phone.
enum HomeDemo {
    static var isOffline: Bool { UserDefaults.standard.bool(forKey: "homeOffline") }

    static var clubs: MyClubs? {
        guard UserDefaults.standard.string(forKey: "homeClubs") == "demo" else { return nil }
        let service = FakeClubService(
            myUserID: UUID(),
            clubs: sampleClubs,
            members: sampleMembers,
            error: isOffline ? .noInternet : nil
        )
        let folder = URL.cachesDirectory.appending(path: "HomeDemo", directoryHint: .isDirectory)
        return MyClubs(service: service, cache: ClubCache(folder: folder))
    }

    static let sampleClubs = [
        club("Sunday Kitty", book: "The Hound of the Baskervilles", id: 1, gutenbergID: 2852),
        club("Office Readers", book: "Pride and Prejudice", id: 2, gutenbergID: 1342),
    ]

    static let sampleMembers = ["Asha", "Ravi", "Meera", "Kabir", "Neha"].map { name in
        ClubMember(userID: UUID(), name: name, currentChapter: 1, chapterProgress: 0, joinedAt: .now)
    }

    private static func club(_ name: String, book: String, id: Int, gutenbergID: Int) -> Club {
        Club(
            id: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(id)") ?? UUID(),
            name: name,
            inviteCode: "KT7Q4M",
            bookTitle: book,
            gutenbergID: gutenbergID,
            createdAt: .now
        )
    }
}
#endif
