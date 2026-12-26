import Foundation

/// Everything sign-out deletes on the phone: the saved clubs, the whole Recaps folder,
/// with its unfinished meeting recordings, and the guest's name that Settings saved. It asks nothing first: a guest who signs out is gone
/// for good, so an unfinished recording could never be finished anyway.
///
/// `SignOut` (Settings' "Sign out", 11.7.1) calls `run()` after `Backend.signOut()`.
/// Nothing else does. The server's recaps stay.
@MainActor
struct SignOutCleanup {
    let clubs: MyClubs
    let recaps: RecapStore
    let defaults: UserDefaults

    init(clubs: MyClubs, recaps: RecapStore = RecapStore(), defaults: UserDefaults = .standard) {
        self.clubs = clubs
        self.recaps = recaps
        self.defaults = defaults
    }

    /// Throws only when the recordings couldn't be deleted, so the caller can say so.
    func run() async throws {
        defaults.removeObject(forKey: SettingsModel.nameKey)
        await clubs.clear()
        try await recaps.removeAll()
    }
}
