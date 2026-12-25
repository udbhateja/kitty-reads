import Foundation

/// The Recaps tab the app uses.
enum AppRecaps {
    /// One per club screen. The live service uses the app's one connection, so it has the login's session.
    @MainActor
    static func model(room: ClubRoom, network: any NetworkStatus) -> RecapsModel {
        RecapsModel(
            room: room,
            service: service(),
            store: RecapStore(),
            recorder: PhoneMeetingRecorder(),
            player: PhoneClipPlayer(),
            limit: RecapLimit(userID: room.myUserID),
            network: network
        )
    }

    private static func service() -> any RecapService {
        #if DEBUG
        if let demo = RecapDemo.service { return demo }
        #endif
        return SupabaseRecapService(client: SupabaseBackend.app.client)
    }
}

#if DEBUG
/// For checking the recap screens in the simulator with no server calls and no Sarvam credits.
/// Recording uses the simulator's microphone; the server's part is a fake.
///
///   -recapDemo ok        three recaps, and a new recording gives three voices and a recap
///   -recapDemo empty     no recaps yet
///   -recapDemo error     sending the recording doesn't work
///   -recapDemo limit     the server says today's recap is used
///   -recapDemo failed    Sarvam can't hear it
///
/// Use it with -homeClubs demo (or ahead), so the club and its friends are made up too.
enum RecapDemo {
    static var service: (any RecapService)? {
        let delay = Duration.seconds(2)
        let kind = UserDefaults.standard.string(forKey: "recapDemo")
        let recaps = kind == "empty" ? [] : samples
        return switch kind {
        case "ok", "empty":
            FakeRecapService(recaps: recaps, states: [.success(.hearing), .success(.heard(FakeRecapService.heard))], delay: delay)
        case "error":
            FakeRecapService(recaps: recaps, start: .failure(RecapServerError(status: 503, code: "ai_busy")), delay: delay)
        case "limit":
            FakeRecapService(recaps: recaps, start: .failure(RecapServerError(status: 429, code: "user_limit")), delay: delay)
        case "failed":
            FakeRecapService(recaps: recaps, states: [.success(.hearing), .success(.failed)], delay: delay)
        default:
            nil
        }
    }

    /// For the first demo club, "Sunday Kitty".
    static let samples: [MeetingRecap] = {
        let club = HomeDemo.sampleClubs[0].id
        let day: TimeInterval = 24 * 60 * 60
        let now = Date.now
        return [
            MeetingRecap(id: 3, clubID: club, chapter: 9, summary: FakeRecapService.made.summary,
                         people: FakeRecapService.made.people, createdAt: now.addingTimeInterval(-6 * day), seconds: 48 * 60),
            MeetingRecap(id: 2, clubID: club, chapter: 6, summary: "Sabne Sir Henry ke naye joote ki baat ki. Mortimer ka darr sabko ajeeb laga.",
                         people: [RecapPerson(name: "Asha", points: ["Joote wala raaz ajeeb hai."]),
                                  RecapPerson(name: "Guest", points: ["Mortimer kuch chhupa raha hai."])],
                         createdAt: now.addingTimeInterval(-13 * day)),
            MeetingRecap(id: 1, clubID: club, chapter: 2, summary: "Pehli meeting mein sabne curse wali kahani padhi. Sabko woh darawni lagi.",
                         people: [RecapPerson(name: "Sunita", points: ["Curse wali kahani darawni thi."]),
                                  RecapPerson(name: "Neha", points: ["Raat ko mat padhna!"])],
                         createdAt: now.addingTimeInterval(-20 * day), seconds: 37 * 60),
        ]
    }()
}
#endif
