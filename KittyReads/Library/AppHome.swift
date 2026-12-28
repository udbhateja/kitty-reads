import Foundation

/// The Home the app uses.
enum AppHome {
    static func make() -> HomeModel {
        HomeModel(shelf: PhoneBookShelf(finder: ChapterFinder(server: SupabaseBackend.app)),
                  clubs: makeClubs(), network: makeNetwork())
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
/// For checking Home and the club screens in the simulator with no server.
///
///   -homeClubs demo    two made-up clubs with friends, messages and hidden messages
///   -homeClubs new     a new club with only me, so its chat shows the invite code
///   -homeClubs ahead   I am on Chapter 9 and friends are behind me ("Send to")
///   -homeOffline YES   Home and the clubs act as if there is no internet
///
/// With -homeOffline, the clubs come from the copy the last demo run saved on the phone.
enum HomeDemo {
    static var isOffline: Bool { UserDefaults.standard.bool(forKey: "homeOffline") }

    /// The demo clubs need no server, so the app opens on Home without Login
    /// and makes no guest on the server.
    static var skipsLogin: Bool { kind != nil }

    private static var kind: String? {
        guard let kind = UserDefaults.standard.string(forKey: "homeClubs"),
              ["demo", "new", "ahead"].contains(kind)
        else { return nil }
        return kind
    }

    static var clubs: MyClubs? {
        guard let kind else { return nil }
        let myChapter = kind == "ahead" ? 9 : 2
        let service = FakeClubService(
            myUserID: me,
            clubs: sampleClubs,
            members: kind == "new" ? [member(me, "Neha", chapter: 1, progress: 0)] : sampleMembers(myChapter: myChapter),
            messages: kind == "new" ? [] : sampleMessages,
            gated: kind == "demo" ? sampleGated : [],
            echoesSends: true,
            error: isOffline ? .noInternet : nil
        )
        let folder = URL.cachesDirectory.appending(path: "HomeDemo", directoryHint: .isDirectory)
        return MyClubs(service: service, cache: ClubCache(folder: folder))
    }

    static let sampleClubs = [
        club("Sunday Kitty", book: "The Hound of the Baskervilles", id: 1, gutenbergID: 2852),
        club("Office Readers", book: "Pride and Prejudice", id: 2, gutenbergID: 1342),
    ]

    static let me = demoID(10)
    static let asha = demoID(11)
    static let ritu = demoID(12)
    static let meenu = demoID(13)
    static let sunita = demoID(14)

    static func sampleMembers(myChapter: Int) -> [ClubMember] {
        [
            member(me, "Neha", chapter: myChapter, progress: 0.15),
            member(ritu, "Ritu", chapter: 9, progress: 0.55),
            member(meenu, "Meenu", chapter: 4, progress: 0.2),
            member(asha, "Asha", chapter: 2, progress: 0.1),
            member(sunita, "Sunita", chapter: 2, progress: 0.05),
        ]
    }

    static let sampleMessages = [
        message(1, from: asha, "Curse wali kahani darawni thi!", chapter: 2),
        message(2, from: me, "Haan! Raat ko mat padhna.", chapter: 2),
        message(4, from: asha, "Ritu toh bahut aage nikal gayi!", chapter: 2),
        message(6, from: sunita, "Main bhi Chapter 2 par aa gayi!", chapter: 2),
    ]

    /// Sent to Chapter 9 readers: someone before Chapter 9 sees only who wrote it,
    /// and the words show once they reach it.
    static let sampleGated = [
        message(3, from: ritu, "Baskerville Hall ka raaz ab samajh aaya!", chapter: 9),
        ClubMessage(id: 5, clubID: sampleClubs[0].id, senderID: nil, aiMember: 3,
                    body: "Ritu, Chapter 9 mein Sir Henry ko pehli baar dar lagta hai.",
                    chapter: 9, forEveryone: false, createdAt: .now),
    ]

    private static func demoID(_ number: Int) -> UUID {
        UUID(uuidString: "00000000-0000-0000-0000-0000000000\(number)") ?? UUID()
    }

    private static func member(_ id: UUID, _ name: String, chapter: Int, progress: Double) -> ClubMember {
        ClubMember(userID: id, name: name, currentChapter: chapter, chapterProgress: progress, joinedAt: .now)
    }

    private static func message(_ id: Int64, from sender: UUID, _ text: String, chapter: Int) -> ClubMessage {
        ClubMessage(id: id, clubID: sampleClubs[0].id, senderID: sender, aiMember: nil, body: text,
                    chapter: chapter, forEveryone: false, createdAt: .now)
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
