import Foundation

// The app talks to our server only through these protocols,
// so tests and previews can use FakeBackend.
// The live one is SupabaseBackend. The app never calls Sarvam directly.

protocol AuthService: Sendable {
    /// The signed-in user, or nil.
    func currentUserID() async -> UUID?
    /// The signed-in user now, and again each time it changes.
    /// Nil when there is none, also after the server ends the session.
    func userChanges() async -> AsyncStream<UUID?>
    /// Guest login: Supabase makes a user with no email or password.
    /// The database makes the profile from `name`.
    func signInAsGuest(name: String) async throws -> UUID
    func signOut() async throws
}

protocol EdgeFunctionService: Sendable {
    /// Calls a Supabase Edge Function with a JSON body and checks the reply.
    /// No retry here: the server already retries a bad reply once,
    /// and every call uses one of the reader's daily AI questions.
    func call<Body: Encodable & Sendable, Reply: CheckedReply>(
        _ function: String,
        body: Body,
        as reply: Reply.Type
    ) async throws -> Reply
}

typealias Backend = AuthService & EdgeFunctionService
