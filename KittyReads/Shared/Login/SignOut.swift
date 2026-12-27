import Foundation

/// "Sign out" in Settings (ticket 11.7.1). Signs out, then clears what this user left on the phone.
/// An Apple user gets their clubs back from the server when they sign in again (ticket 11.7).
/// Login then shows by itself, as on a fresh install: `LoginGate` follows the user.
///
/// The order matters. Supabase forgets the session on the phone first, then tells the server.
/// So with no internet it still signs out on the phone, then throws. That counts as signed out.
/// Only if the phone still has the user afterwards did it fail, and then nothing is deleted.
///
/// Never deletes anything on the server. The guest's rows stay there.
@MainActor
struct SignOut {
    let auth: any AuthService
    let cleanup: SignOutCleanup

    /// - Returns: false when the phone still has the user. Then nothing was deleted.
    func run() async -> Bool {
        do {
            try await auth.signOut()
        } catch {
            // Checked below: with no internet the phone is signed out anyway.
        }
        guard await auth.currentUserID() == nil else { return false }

        do {
            try await cleanup.run()
        } catch {
            // Very rare: the clubs are gone, but the chats or the recordings folder couldn't be
            // deleted. Login already shows, so there is no one to tell. The recordings' clubs
            // belong to the old guest, whom no new guest can reach, so they can't show again.
        }
        return true
    }

    /// Ticket 11.7: a guest's Apple Account already has its own user. Signs in to that user,
    /// which drops the guest for good, then clears the guest's clubs, chats and recordings
    /// on the phone, and loads the Apple user's clubs from the server.
    /// - Throws: when the Apple sign-in failed. Then the guest is still signed in and nothing was deleted.
    func switchToApple(_ credential: AppleCredential) async throws {
        _ = try await auth.signInWithApple(credential)
        do {
            try await cleanup.run()
        } catch {
            // As in `run()`: the clubs are gone, and the old guest can't be reached again.
        }
        await cleanup.clubs.load()
    }
}

/// The sign-out the app uses.
enum AppSignOut {
    /// - Parameter clubs: Home's clubs, so the list on screen empties too.
    static func make(clubs: MyClubs) -> SignOut {
        SignOut(auth: auth, cleanup: SignOutCleanup(clubs: clubs))
    }

    private static var auth: any AuthService {
        #if DEBUG
        // The Home demo has no Login and no server, so it never signs out on the server.
        if HomeDemo.skipsLogin { return FakeBackend() }
        #endif
        return SupabaseBackend.app
    }
}
