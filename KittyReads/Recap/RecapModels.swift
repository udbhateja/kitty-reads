import Foundation

// The meeting recap data, as our server sends it.
// Field names match `supabase/functions/hear-meeting/index.ts`, `make-recap/index.ts`
// and the `public.recaps` table. Don't change one side without the other.

/// The rules for a recording (DESIGN.md, Meeting recap; ticket 7.2.1).
nonisolated enum RecapRules {
    /// 10 minutes. The server turns away anything longer (Uday's call for 7.2.1).
    static let longest: TimeInterval = 10 * 60
    /// The server turns away anything shorter.
    static let shortest: TimeInterval = 5
    /// The server takes up to 6 MB. 10 minutes at 32 kbps is about 2.4 MB.
    static let biggest = 6_000_000
    /// A recording that never got louder than this has nobody talking in it.
    /// The same line as a spoken question (`TalkModel.quietest`).
    static let quietest: Float = -45
    /// How often the app asks how hearing is going. The server asks Sarvam at most every 8 s.
    static let checkEvery: Duration = .seconds(10)
    /// The longest name make-recap takes.
    static let longestName = 40
    /// Listen in Names plays about this much of a voice.
    static let listenFor: TimeInterval = 5
}

/// One stretch of talk by one voice. `start` and `end` are seconds into the recording.
nonisolated struct MeetingLine: Codable, Sendable, Hashable {
    /// Sarvam's label for the voice: "0", "1", ...
    let speaker: String
    /// In English letters.
    let text: String
    let start: Double
    let end: Double
}

/// What Sarvam heard: the voices, in the order they first spoke, and their lines.
nonisolated struct HeardMeeting: Codable, Sendable, Hashable {
    /// Sarvam's guess, such as "hi-IN". May be nil.
    let language: String?
    let speakers: [String]
    let lines: [MeetingLine]

    /// The bit of a voice that Listen plays: its longest line, or nil when it has none.
    func listenClip(for speaker: String) -> (start: Double, length: Double)? {
        guard let line = lines.filter({ $0.speaker == speaker }).max(by: { ($0.end - $0.start) < ($1.end - $1.start) })
        else { return nil }
        let length = min(max(line.end - line.start, 1.5), RecapRules.listenFor)
        return (max(0, line.start), length)
    }
}

/// One person in a recap and their main points.
nonisolated struct RecapPerson: Codable, Sendable, Hashable {
    let name: String
    let points: [String]
}

/// A finished recap, as the whole club reads it from `public.recaps`.
nonisolated struct MeetingRecap: Codable, Sendable, Hashable, Identifiable {
    let id: Int64
    let clubID: UUID
    /// The furthest chapter of the friends who spoke.
    let chapter: Int
    let summary: String
    let people: [RecapPerson]
    let createdAt: Date
    /// How long the recording was. Only the phone that recorded it knows,
    /// because the server doesn't keep it with the recap.
    var seconds: Int?

    enum CodingKeys: String, CodingKey {
        case id, chapter, summary, seconds
        case clubID = "club_id"
        case people = "speaker_lines"
        case createdAt = "created_at"
    }
}

/// What hear-meeting answers to the first call, with the recording.
nonisolated struct StartedMeeting: Decodable, Sendable, Equatable {
    let meetingId: String
    let seconds: Int
}

/// What make-recap answers. The same object comes back in hear-meeting's "done".
nonisolated struct MadeRecap: Codable, Sendable, Equatable {
    let recapId: Int64
    let language: String?
    let summary: String
    let people: [RecapPerson]

    /// The recap is usable: a summary and at least one person with points.
    var isUsable: Bool {
        !summary.isBlank && !people.isEmpty && people.allSatisfy { !$0.name.isBlank && !$0.points.isEmpty }
    }
}

/// How a meeting is going on the server.
nonisolated enum MeetingState: Sendable, Equatable {
    case hearing
    case heard(HeardMeeting)
    /// make-recap already ran.
    case done(MadeRecap)
    /// Sarvam couldn't hear it. The day's recap is given back.
    case failed
}

nonisolated extension MeetingState: Decodable {
    private enum CodingKeys: String, CodingKey {
        case state, language, speakers, lines, recap
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .state) {
        case "hearing":
            self = .hearing
        case "heard":
            let lines = try container.decode([MeetingLine].self, forKey: .lines)
            var speakers = try container.decodeIfPresent([String].self, forKey: .speakers) ?? []
            // Every voice that has a line, in the order it first spoke.
            for line in lines where !speakers.contains(line.speaker) { speakers.append(line.speaker) }
            speakers = speakers.filter { speaker in lines.contains { $0.speaker == speaker } }
            self = .heard(HeardMeeting(
                language: try container.decodeIfPresent(String.self, forKey: .language),
                speakers: speakers,
                lines: lines
            ))
        case "done":
            self = .done(try container.decode(MadeRecap.self, forKey: .recap))
        case "failed":
            self = .failed
        default:
            throw DecodingError.dataCorruptedError(forKey: .state, in: container, debugDescription: "unknown state")
        }
    }
}

/// The server said no: the HTTP code and our `{ "error": code }`.
nonisolated struct RecapServerError: Error, Equatable {
    let status: Int
    let code: String?

    /// 429 `user_limit` or `app_limit`: no more recaps today.
    var isDailyLimit: Bool { status == 429 }
    /// 404 `no_meeting`: older than 2 days, or not mine. It has to be sent again.
    var isGone: Bool { status == 404 }
    /// make-recap failed for good. The day's recap was given back.
    var meetingFailed: Bool { code == "meeting_failed" }
    /// 422 `nothing_heard`: Sarvam heard no words.
    var nothingHeard: Bool { code == "nothing_heard" }
}
