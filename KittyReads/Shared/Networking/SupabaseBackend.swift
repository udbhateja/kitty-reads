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

    /// The app's one connection to our server, so login, chat and clubs share one session.
    static let app: SupabaseBackend = {
        do {
            return SupabaseBackend(config: try AppConfig.load())
        } catch {
            // Only a broken build gets here. AppSetupTests checks the settings.
            fatalError(error.localizedDescription)
        }
    }()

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
        } catch let FunctionsError.httpError(code, data) {
            throw Self.error(status: code, body: data)
        } catch {
            throw AppError.from(error)
        }
    }

    /// Our functions answer an error with `{ "error": code }`.
    /// "bad_reply" means the AI's reply was bad twice, so the server gave up.
    static func error(status: Int, body: Data) -> AppError {
        struct ServerError: Decodable { let error: String }
        if status == 401 { return .notSignedIn }
        // A body that doesn't decode is still a server error, so nothing is lost here.
        let code = try? JSONDecoder().decode(ServerError.self, from: body).error
        return code == "bad_reply" ? .badReply : .server(status: status)
    }
}
