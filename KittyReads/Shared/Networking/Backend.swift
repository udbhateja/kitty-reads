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
    /// Sign in with Apple (ticket 11.7). The first time makes a new user, after that it is
    /// the same user as before, so the name and clubs come back. The database makes the profile.
    func signInWithApple(_ credential: AppleCredential) async throws -> UUID
    /// Links Apple to the signed-in guest. The user stays the same, so the name, clubs and chats stay.
    /// Throws `AppleSignInError.accountTaken` when this Apple Account already has its own user.
    func linkApple(_ credential: AppleCredential) async throws
    /// How the signed-in user signed in, or nil when there is none.
    func signInKind() async -> SignInKind?
    func signOut() async throws
    /// "Delete my account" (ticket 11.8): our server deletes this user and their login.
    /// Their messages stay in their clubs as "Neha (Deleted)". The phone is still signed in after it:
    /// `DeleteAccount` signs out and clears the phone next.
    /// - Parameter appleCode: for an Apple user, Apple's one-time code from just now, so the server can revoke
    ///   the Apple token. Nil for a guest.
    func deleteAccount(appleCode: String?) async throws
}

/// What "Delete my account" sends. Field names match `supabase/functions/delete-account`.
nonisolated struct DeleteAccountRequest: Encodable, Equatable, Sendable {
    let appleCode: String?
}

/// The server's `{ "deleted": true }`.
nonisolated struct DeleteAccountReply: CheckedReply {
    let deleted: Bool

    func check() throws {
        guard deleted else { throw ReplyCheckError(reason: "not deleted") }
    }
}

/// A guest can never sign back in. An Apple user can, on any phone.
nonisolated enum SignInKind: Sendable, Equatable {
    case guest
    case apple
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
