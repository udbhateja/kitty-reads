import Foundation
import Supabase

/// The live backend. This is the only file that imports Supabase for login
/// and Edge Functions. Club chat (tables and Realtime) uses `client` too.
final class SupabaseBackend: Backend {
    let client: SupabaseClient

    /// `urlSession` is for tests, which answer in place of the server.
    init(config: AppConfig, urlSession: URLSession = .shared) {
        client = SupabaseClient(
            supabaseURL: config.supabaseURL,
            supabaseKey: config.supabasePublishableKey,
            options: SupabaseClientOptions(
                // Use the saved session at launch. Also stops an SDK warning.
                auth: .init(emitLocalSessionAsInitialSession: true),
                global: .init(session: urlSession)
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

    func userChanges() async -> AsyncStream<UUID?> {
        let changes = client.auth.authStateChanges
        let (users, continuation) = AsyncStream.makeStream(of: UUID?.self)
        let task = Task {
            for await change in changes {
                continuation.yield(change.session?.user.id)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return users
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

    func signInWithApple(_ credential: AppleCredential) async throws -> UUID {
        do {
            let session = try await client.auth.signInWithIdToken(credentials: Self.openID(credential))
            return session.user.id
        } catch {
            throw AppError.from(error)
        }
    }

    func linkApple(_ credential: AppleCredential) async throws {
        do {
            // Needs "Allow manual linking" on in the Supabase dashboard.
            try await client.auth.linkIdentityWithIdToken(credentials: Self.openID(credential))
        } catch let error as AuthError where error.errorCode == .identityAlreadyExists {
            throw AppleSignInError.accountTaken
        } catch {
            throw AppError.from(error)
        }
    }

    func signInKind() async -> SignInKind? {
        guard let user = client.auth.currentUser else { return nil }
        // Apple is the only way in that isn't a guest.
        return user.isAnonymous ? .guest : .apple
    }

    /// Supabase checks the token with Apple, and the nonce against the one hashed into it.
    nonisolated static func openID(_ credential: AppleCredential) -> OpenIDConnectCredentials {
        OpenIDConnectCredentials(provider: .apple, idToken: credential.idToken, nonce: credential.rawNonce)
    }

    func signOut() async throws {
        do {
            try await client.auth.signOut()
        } catch {
            throw AppError.from(error)
        }
    }

    func deleteAccount(appleCode: String?) async throws {
        _ = try await call("delete-account", body: DeleteAccountRequest(appleCode: appleCode), as: DeleteAccountReply.self)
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
                do {
                    return try await functions.invoke(function, options: FunctionInvokeOptions(body: body))
                } catch let FunctionsError.httpError(code, data) {
                    // Read the server's answer here: fetchChecked turns every other error into "That didn't work."
                    throw Self.error(status: code, body: data)
                }
            }
        } catch AppError.notSignedIn {
            await checkSession()
            throw AppError.notSignedIn
        } catch {
            throw AppError.from(error)
        }
    }

    /// The server refused the session. A refresh finds out if it has really ended: then the library
    /// removes it and Login comes back. A session that still works is only refreshed.
    private func checkSession() async {
        // Nothing to show here: the reader already gets "Please sign in again." for the refused call.
        _ = try? await client.auth.refreshSession()
    }

    /// Our functions answer an error with `{ "error": code }`.
    /// "bad_reply" means the AI's reply was bad twice, so the server gave up.
    nonisolated static func error(status: Int, body: Data) -> AppError {
        struct ServerError: Decodable { let error: String }
        if status == 401 { return .notSignedIn }
        // A body that doesn't decode is still a server error, so nothing is lost here.
        let code = try? JSONDecoder().decode(ServerError.self, from: body).error
        return code == "bad_reply" ? .badReply : .server(status: status)
    }
}
