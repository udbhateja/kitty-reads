import Foundation
import Supabase

/// Everything the recap screens need from our server. The app never calls Sarvam directly.
/// The live one is SupabaseRecapService; FakeRecapService in tests and the simulator demo.
///
/// Errors are `AppError` (`.noInternet`, `.notSignedIn`, `.badReply`) or `RecapServerError`.
nonisolated protocol RecapService: Sendable {
    /// The club's recaps, newest first. Club members can read them.
    func recaps(in clubID: UUID) async throws -> [MeetingRecap]
    /// hear-meeting with the M4A file. This counts the day's recap.
    func startMeeting(audio: Data) async throws -> StartedMeeting
    /// hear-meeting with `{ meetingId }`: how hearing is going.
    func checkMeeting(_ meetingID: String) async throws -> MeetingState
    /// make-recap. `names` has one name for each voice label.
    func makeRecap(meetingID: String, clubID: UUID, chapter: Int, names: [String: String]) async throws -> MadeRecap
}

/// The live recap service: the `recaps` table, hear-meeting and make-recap.
nonisolated final class SupabaseRecapService: RecapService {
    private let client: SupabaseClient
    /// How many recaps the tab loads.
    private let recapLimit = 100

    init(client: SupabaseClient) {
        self.client = client
    }

    func recaps(in clubID: UUID) async throws -> [MeetingRecap] {
        do {
            // The access rules return only my clubs' recaps.
            return try await client.from("recaps")
                .select("id, club_id, chapter, summary, speaker_lines, created_at")
                .eq("club_id", value: clubID)
                .order("created_at", ascending: false)
                .limit(recapLimit)
                .execute()
                .value
        } catch let error as PostgrestError {
            if error.code == "PGRST301" { throw AppError.notSignedIn }
            throw AppError.server(status: nil)
        } catch {
            throw AppError.from(error)
        }
    }

    func startMeeting(audio: Data) async throws -> StartedMeeting {
        guard !audio.isEmpty, audio.count <= RecapRules.biggest else {
            throw RecapServerError(status: 413, code: "too_long")
        }
        // The file itself, not base64 and not JSON. A 10 minute file takes a while on a slow line.
        let options = FunctionInvokeOptions(
            headers: ["Content-Type": "audio/mp4"],
            body: audio,
            timeoutInterval: 180
        )
        return try decode(await invoke("hear-meeting", options: options))
    }

    func checkMeeting(_ meetingID: String) async throws -> MeetingState {
        try decode(await invoke("hear-meeting", options: FunctionInvokeOptions(body: ["meetingId": meetingID])))
    }

    func makeRecap(meetingID: String, clubID: UUID, chapter: Int, names: [String: String]) async throws -> MadeRecap {
        let body = RecapRequest(meetingId: meetingID, clubId: clubID.uuidString.lowercased(), chapter: chapter, names: names)
        let made: MadeRecap = try decode(await invoke("make-recap", options: FunctionInvokeOptions(body: body, timeoutInterval: 90)))
        guard made.isUsable else { throw AppError.badReply }
        return made
    }

    // MARK: Helpers

    /// Calls a function and reads its `{ "error": code }` when it says no.
    private func invoke(_ function: String, options: FunctionInvokeOptions) async throws -> Data {
        guard client.auth.currentUser != nil else { throw AppError.notSignedIn }
        do {
            return try await client.functions.invoke(function, options: options) { data, _ in data }
        } catch let FunctionsError.httpError(status, data) {
            if status == 401 {
                // A refresh finds out if the session really ended. Then Login comes back.
                _ = try? await client.auth.refreshSession()
                throw AppError.notSignedIn
            }
            throw RecapServerError(status: status, code: try? JSONDecoder().decode(ServerErrorBody.self, from: data).error)
        } catch {
            throw AppError.from(error)
        }
    }

    private func decode<Reply: Decodable>(_ data: Data) throws -> Reply {
        do {
            return try JSONDecoder().decode(Reply.self, from: data)
        } catch {
            throw AppError.badReply
        }
    }
}

/// Our functions answer an error with `{ "error": code }`.
private nonisolated struct ServerErrorBody: Decodable, Sendable {
    let error: String
}

/// Field names match `supabase/functions/make-recap/index.ts`.
private nonisolated struct RecapRequest: Encodable, Sendable {
    let meetingId: String
    let clubId: String
    let chapter: Int
    let names: [String: String]
}
