import Foundation

/// "Delete my account" in Settings (ticket 11.8, App Store rule 5.1.1(v)).
///
/// An Apple user first confirms with Apple, which gives a fresh one-time code, so our server can
/// revoke the Apple token. A guest goes straight on. Then our server deletes the account
/// (`supabase/functions/delete-account`): the login, name, club memberships, progress and AI counts,
/// and every club where they are the only member. Their messages stay in their clubs as "Neha (Deleted)".
/// Last, the phone is cleared as Sign out does, and Login shows by itself.
/// Signing in again with the same Apple ID starts a new, empty account.
@MainActor
struct DeleteAccount {
    enum Outcome: Equatable {
        /// The account is gone and the phone is signed out.
        case deleted
        /// Apple's sheet was closed. Nothing changed, and nothing shows.
        case cancelled
        /// Nothing was deleted, or the server can't say. The person can try again.
        case failed
    }

    let signOut: SignOut
    let apple: any AppleConfirming

    func run(kind: SignInKind) async -> Outcome {
        var appleCode: String?
        if kind == .apple {
            switch await apple.confirm() {
            case .code(let code): appleCode = code
            case .cancelled: return .cancelled
            case .failed: return .failed
            }
        }
        do {
            try await signOut.auth.deleteAccount(appleCode: appleCode)
        } catch {
            return .failed
        }
        // The account is gone on the server. Supabase forgets the session on the phone even when
        // the server can't sign out a user who no longer exists, so Login comes back.
        _ = await signOut.run()
        return .deleted
    }
}
