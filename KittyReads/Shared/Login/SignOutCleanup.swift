import Foundation

/// Everything sign-out deletes on the phone: the saved clubs, the whole Recaps folder,
/// with its unfinished meeting recordings, the AI member chats with the language of the last one,
/// and the guest's name that Settings saved. It asks nothing first: a guest who signs out is gone
/// for good, so an unfinished recording could never be finished anyway.
///
/// `SignOut` (Settings' "Sign out", 11.7.1) calls `run()` after `Backend.signOut()`.
/// Nothing else does. The server's recaps stay. Books and their reading place stay.
@MainActor
struct SignOutCleanup {
    let clubs: MyClubs
    let recaps: RecapStore
    let chats: ChatStore
    let defaults: UserDefaults

    init(
        clubs: MyClubs,
        recaps: RecapStore = RecapStore(),
        chats: ChatStore = ChatStore(),
        defaults: UserDefaults = .standard
    ) {
        self.clubs = clubs
        self.recaps = recaps
        self.chats = chats
        self.defaults = defaults
    }

    /// Throws only when the chats or the recordings couldn't be deleted, so the caller can say so.
    func run() async throws {
        defaults.removeObject(forKey: SettingsModel.nameKey)
        defaults.removeObject(forKey: LastChatLanguage.key)
        await clubs.clear()
        // Both are tried, even when the first can't be deleted.
        var failure: (any Error)?
        do { try await chats.removeAll() } catch { failure = error }
        do { try await recaps.removeAll() } catch { failure = failure ?? error }
        if let failure { throw failure }
    }
}
