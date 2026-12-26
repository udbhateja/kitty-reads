import Foundation

/// Everything sign-out deletes on the phone: the saved clubs and the whole Recaps folder,
/// with its unfinished meeting recordings. It asks nothing first: a guest who signs out is gone
/// for good, so an unfinished recording could never be finished anyway.
///
/// The app has no sign-out button yet. Whatever adds one (most likely Apple sign-in, 11.7)
/// calls `run()` after `Backend.signOut()`, and nothing else. The server's recaps stay.
@MainActor
struct SignOutCleanup {
    let clubs: MyClubs
    let recaps: RecapStore

    init(clubs: MyClubs, recaps: RecapStore = RecapStore()) {
        self.clubs = clubs
        self.recaps = recaps
    }

    /// Throws only when the recordings couldn't be deleted, so the caller can say so.
    func run() async throws {
        await clubs.clear()
        try await recaps.removeAll()
    }
}
