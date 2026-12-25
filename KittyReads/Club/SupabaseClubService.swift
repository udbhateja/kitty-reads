import Foundation
import Supabase

/// The live club service: Supabase tables, the two club functions, and Realtime.
/// Build it with the client that SupabaseBackend already has:
///
///   let clubs = SupabaseClubService(client: backend.client)
nonisolated final class SupabaseClubService: ClubService {
    private let client: SupabaseClient
    /// How many messages to load when a chat opens.
    private let messageLimit = 200

    init(client: SupabaseClient) {
        self.client = client
    }

    var currentUserID: UUID? {
        client.auth.currentUser?.id
    }

    func myClubs() async throws -> [Club] {
        try await run {
            // The access rules return only my clubs.
            try await client.from("clubs")
                .select()
                .order("created_at", ascending: false)
                .execute()
                .value
        }
    }

    func createClub(name: String, bookTitle: String, gutenbergID: Int?) async throws -> Club {
        try await run {
            try await client
                .rpc("create_club", params: NewClub(clubName: name, bookTitle: bookTitle, gutenbergID: gutenbergID))
                .execute()
                .value
        }
    }

    func joinClub(code: String) async throws -> Club {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        do {
            return try await run {
                try await client.rpc("join_club", params: ["code": code]).execute().value
            }
        } catch let error as PostgrestError where error.message.contains("club_not_found") {
            throw ClubError.noClubWithCode(code)
        }
    }

    func members(of clubID: UUID) async throws -> [ClubMember] {
        let rows: [MemberRow] = try await run {
            try await client.from("members")
                .select("user_id, current_chapter, chapter_progress, joined_at, profiles(name)")
                .eq("club_id", value: clubID)
                .execute()
                .value
        }
        return rows.map(\.member)
    }

    func messages(in clubID: UUID) async throws -> [ClubMessage] {
        // The access rules leave out messages from chapters I haven't reached.
        let newestFirst: [ClubMessage] = try await run {
            try await client.from("messages")
                .select()
                .eq("club_id", value: clubID)
                .order("id", ascending: false)
                .limit(messageLimit)
                .execute()
                .value
        }
        return newestFirst.reversed()
    }

    func hiddenMessages(in clubID: UUID) async throws -> [HiddenMessage] {
        // The access rules return only rows for chapters I haven't reached.
        let newestFirst: [HiddenMessage] = try await run {
            try await client.from("hidden_messages")
                .select()
                .eq("club_id", value: clubID)
                .order("id", ascending: false)
                .limit(messageLimit)
                .execute()
                .value
        }
        return newestFirst.reversed()
    }

    func send(_ text: String, in clubID: UUID, chapter: Int, forEveryone: Bool) async throws -> ClubMessage {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let new = NewMessage(clubID: clubID, body: body, chapter: chapter, forEveryone: forEveryone)
        return try await run {
            try await client.from("messages")
                .insert(new, returning: .representation)
                .select()
                .single()
                .execute()
                .value
        }
    }

    func setMyPlace(chapter: Int, progress: Double, in clubID: UUID) async throws {
        guard let me = client.auth.currentUser?.id else { throw AppError.notSignedIn }
        // Both together: the server doesn't reset the progress when the chapter changes.
        let place = Place(currentChapter: chapter, chapterProgress: min(max(progress, 0), 1))
        try await run {
            try await client.from("members")
                .update(place)
                .eq("club_id", value: clubID)
                .eq("user_id", value: me)
                .execute()
        }
    }

    nonisolated(nonsending)
    func watch(_ clubID: UUID, onChange: (ClubChange) async -> Void) async throws {
        // A new name each time: the SDK reuses a channel with the same name, so a second
        // screen on the same club would share it, and closing one would stop both.
        let channel = client.channel("club-\(clubID.uuidString.lowercased())-\(UUID().uuidString.lowercased())")
        let inClub = RealtimePostgresFilter.eq("club_id", value: clubID)

        // Register every stream before subscribing.
        // The server checks the access rules for each row. A new message comes from
        // "messages" if I can read it, or from "hidden_messages" (no words) if I can't.
        let newMessages = channel.postgresChange(InsertAction.self, table: "messages", filter: inClub)
        let newHidden = channel.postgresChange(InsertAction.self, table: "hidden_messages", filter: inClub)
        let chapterMoves = channel.postgresChange(UpdateAction.self, table: "members", filter: inClub)
        let newMembers = channel.postgresChange(InsertAction.self, table: "members", filter: inClub)
        let statuses = channel.statusChange

        do {
            try await channel.subscribeWithError()
        } catch {
            await client.removeChannel(channel)
            throw AppError.from(error)
        }

        // The streams go into one, so `onChange` runs here, on the caller's actor.
        let (changes, sink) = AsyncStream<ClubChange>.makeStream()
        await withDiscardingTaskGroup { group in
            group.addTask {
                for await action in newMessages {
                    do {
                        sink.yield(.message(try action.decodeRecord(as: ClubMessage.self, decoder: AnyJSON.decoder)))
                    } catch {
                        // A message we can't read: load the chat again instead.
                        sink.yield(.connected)
                    }
                }
            }
            group.addTask {
                for await action in newHidden {
                    do {
                        sink.yield(.hiddenMessage(try action.decodeRecord(as: HiddenMessage.self, decoder: AnyJSON.decoder)))
                    } catch {
                        sink.yield(.connected)
                    }
                }
            }
            group.addTask {
                for await action in chapterMoves {
                    do {
                        let row = try action.decodeRecord(as: PlaceRow.self, decoder: AnyJSON.decoder)
                        sink.yield(.progress(userID: row.userID, chapter: row.currentChapter,
                                             chapterProgress: row.chapterProgress))
                    } catch {
                        sink.yield(.memberJoined) // loads the members again
                    }
                }
            }
            group.addTask {
                for await _ in newMembers { sink.yield(.memberJoined) }
            }
            group.addTask {
                // The streams above never end by themselves. So when the channel is
                // closed, end `changes`, and the caller starts a new one.
                var watcher = ChannelStatusWatcher()
                for await status in statuses {
                    switch watcher.action(for: status) {
                    case .connected: sink.yield(.connected)
                    case .closed: sink.finish()
                    case .ignore: break
                    }
                }
            }
            // This loop ends when the channel closes or the caller's task is cancelled.
            for await change in changes {
                await onChange(change)
            }
            group.cancelAll()
        }
        await client.removeChannel(channel)
    }

    // MARK: Helpers

    /// Runs a request and turns its error into one the user can read.
    @discardableResult
    private func run<T>(_ request: () async throws -> T) async throws -> T {
        do {
            return try await request()
        } catch let error as PostgrestError {
            if error.message.contains("club_not_found") { throw error }
            if error.code == "PGRST301" || error.message.contains("not_signed_in") {
                throw AppError.notSignedIn
            }
            throw AppError.server(status: nil)
        } catch {
            throw AppError.from(error)
        }
    }
}

// MARK: Channel status

/// Says what a channel status means for the chat. A new channel reports
/// "unsubscribed" first, so that only means closed after it was subscribed.
nonisolated struct ChannelStatusWatcher {
    enum Action: Equatable {
        case connected, closed, ignore
    }

    private var wasSubscribed = false

    mutating func action(for status: RealtimeChannelStatus) -> Action {
        switch status {
        case .subscribed:
            wasSubscribed = true
            return .connected
        case .unsubscribed:
            return wasSubscribed ? .closed : .ignore
        default:
            return .ignore
        }
    }
}

// MARK: What we send and get

private nonisolated struct NewClub: Encodable, Sendable {
    let clubName: String
    let bookTitle: String
    let gutenbergID: Int?

    enum CodingKeys: String, CodingKey {
        case clubName = "club_name"
        case bookTitle = "book_title"
        case gutenbergID = "gutenberg_id"
    }
}

/// Only these columns may be set. The server fills in the sender.
private nonisolated struct NewMessage: Encodable, Sendable {
    let clubID: UUID
    let body: String
    let chapter: Int
    let forEveryone: Bool

    enum CodingKeys: String, CodingKey {
        case body, chapter
        case clubID = "club_id"
        case forEveryone = "for_everyone"
    }
}

/// My own row in members. Only these two columns may be changed.
private nonisolated struct Place: Encodable, Sendable {
    let currentChapter: Int
    let chapterProgress: Double

    enum CodingKeys: String, CodingKey {
        case currentChapter = "current_chapter"
        case chapterProgress = "chapter_progress"
    }
}

private nonisolated struct MemberRow: Decodable, Sendable {
    struct Profile: Decodable, Sendable {
        let name: String
    }

    let userID: UUID
    let currentChapter: Int
    let chapterProgress: Double
    let joinedAt: Date
    let profiles: Profile?

    enum CodingKeys: String, CodingKey {
        case profiles
        case userID = "user_id"
        case currentChapter = "current_chapter"
        case chapterProgress = "chapter_progress"
        case joinedAt = "joined_at"
    }

    var member: ClubMember {
        // The server always makes a profile. "Reader" is its own default name too.
        ClubMember(userID: userID, name: profiles?.name ?? "Reader", currentChapter: currentChapter,
                   chapterProgress: chapterProgress, joinedAt: joinedAt)
    }
}

private nonisolated struct PlaceRow: Decodable, Sendable {
    let userID: UUID
    let currentChapter: Int
    let chapterProgress: Double

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case currentChapter = "current_chapter"
        case chapterProgress = "chapter_progress"
    }
}
