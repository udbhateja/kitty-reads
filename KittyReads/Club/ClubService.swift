import Foundation

/// Everything the club screens need from our server.
/// The live one is SupabaseClubService.
///
/// The server hides messages from chapters I haven't reached, so every
/// message this returns is one I may read.
///
/// Errors are `AppError` (for example `.noInternet`), or `ClubError`.
nonisolated protocol ClubService: Sendable {
    /// The signed-in reader, or nil when nobody is signed in.
    var currentUserID: UUID? { get }

    /// The clubs I am in, newest first.
    func myClubs() async throws -> [Club]

    /// Makes a club with a new invite code. I am its first member, on Chapter 1.
    func createClub(name: String, bookTitle: String, gutenbergID: Int?) async throws -> Club

    /// Joins the club with this code. Throws `ClubError.noClubWithCode` for a wrong code.
    /// Joining a club I am already in just returns it.
    func joinClub(code: String) async throws -> Club

    /// Everyone in the club, with their names and chapters.
    func members(of clubID: UUID) async throws -> [ClubMember]

    /// The latest messages I may read, oldest first.
    func messages(in clubID: UUID) async throws -> [ClubMessage]

    /// The latest messages from chapters I haven't reached, without their words,
    /// oldest first. Never my own, and never one I can read.
    func hiddenMessages(in clubID: UUID) async throws -> [HiddenMessage]

    /// Posts a message. `chapter` can't be later than mine: the server says no.
    /// With `forEveryone`, the whole club can read it.
    func send(_ text: String, in clubID: UUID, chapter: Int, forEveryone: Bool) async throws -> ClubMessage

    /// Saves where I am in this club's book. Friends see it live,
    /// so don't call it for every page turn.
    func setMyPlace(chapter: Int, progress: Double, in clubID: UUID) async throws

    /// Watches the club live until the task is cancelled.
    /// `onChange` runs on the caller's actor, one change at a time,
    /// so a view model can set its state and load data in it.
    /// Throws when it can't connect, for example with no internet.
    nonisolated(nonsending)
    func watch(_ clubID: UUID, onChange: (ClubChange) async -> Void) async throws
}
