import Foundation
import Supabase

/// The live backend. This is the only file that imports Supabase for login
/// and Edge Functions. Club chat (tables and Realtime) uses `client` too.
final class SupabaseBackend: Backend {
    let client: SupabaseClient

    init(config: AppConfig) {
        client = SupabaseClient(
            supabaseURL: config.supabaseURL,
            supabaseKey: config.supabasePublishableKey,
            options: SupabaseClientOptions(
                // Use the saved session at launch. Also stops an SDK warning.
                auth: .init(emitLocalSessionAsInitialSession: true)
            )
        )
    }

    // MARK: AuthService

    func currentUserID() async -> UUID? {
        client.auth.currentUser?.id
    }

    func signInAsGuest(name: String) async throws -> UUID {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let session = try await client.auth.signInAnonymously(data: ["name": .string(trimmed)])
            return session.user.id
        } catch {
            throw AppError.from(error)
        }
    }

    func signOut() async throws {
        do {
            try await client.auth.signOut()
        } catch {
            throw AppError.from(error)
        }
    }

    // MARK: EdgeFunctionService

    func call<Body: Encodable & Sendable, Reply: CheckedReply>(
        _ function: String,
        body: Body,
        as reply: Reply.Type
    ) async throws -> Reply {
        guard client.auth.currentUser != nil else { throw AppError.notSignedIn }
        let functions = client.functions
        do {
            return try await fetchChecked(Reply.self, attempts: 1) {
                try await functions.invoke(function, options: FunctionInvokeOptions(body: body))
            }
        } catch let FunctionsError.httpError(code, _) {
            throw code == 401 ? AppError.notSignedIn : AppError.server(status: code)
        } catch {
            throw AppError.from(error)
        }
    }
}
