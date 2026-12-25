import Foundation
import Supabase

/// The live profile service. Reads and changes my row in `profiles`.
/// The access rules let me see my own row and change only its name.
nonisolated final class SupabaseProfileService: ProfileService {
    private let client: SupabaseClient

    init(client: SupabaseClient) {
        self.client = client
    }

    func myName() async throws -> String {
        let me = try signedInUser()
        let row: NameRow = try await run {
            try await client.from("profiles")
                .select("name")
                .eq("id", value: me)
                .single()
                .execute()
                .value
        }
        return row.name
    }

    func changeName(to name: String) async throws -> String {
        let me = try signedInUser()
        let row: NameRow = try await run {
            // Asks for the row back, so a change the access rules stopped is an error, not a silent no.
            try await client.from("profiles")
                .update(NameRow(name: GuestName.trimmed(name)))
                .eq("id", value: me)
                .select("name")
                .single()
                .execute()
                .value
        }
        return row.name
    }

    private func signedInUser() throws -> UUID {
        guard let id = client.auth.currentUser?.id else { throw AppError.notSignedIn }
        return id
    }

    private func run<T>(_ request: () async throws -> T) async throws -> T {
        do {
            return try await request()
        } catch let error as PostgrestError {
            if error.code == "PGRST301" { throw AppError.notSignedIn }
            throw AppError.server(status: nil)
        } catch {
            throw AppError.from(error)
        }
    }
}

private nonisolated struct NameRow: Codable, Sendable {
    let name: String
}
