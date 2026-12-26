import Foundation
import Testing
@testable import KittyReads

/// Ticket 7.2.2: sign-out leaves no clubs and no meeting recordings on the phone.
@MainActor
struct SignOutTests {
    private func folder(_ name: String) -> URL {
        URL.temporaryDirectory.appending(path: "Sign out \(name) \(UUID().uuidString)", directoryHint: .isDirectory)
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    @Test func cleanupDeletesClubsAndTheRecapsFolder() async throws {
        let me = UUID()
        let club = Club(id: UUID(), name: "Sunday Kitty", inviteCode: "KT7Q4M",
                        bookTitle: "The Hound of the Baskervilles", gutenbergID: 2852, createdAt: .distantPast)

        let clubsFolder = folder("clubs")
        let cache = ClubCache(folder: clubsFolder)
        let clubs = MyClubs(service: FakeClubService(myUserID: me, clubs: [club]), cache: cache)
        await clubs.load()
        #expect(clubs.clubs == [club])
        #expect(try await cache.clubs() == [club])

        // An unfinished recording, its info, and a saved recap.
        let recapsFolder = folder("recaps")
        let store = RecapStore(folder: recapsFolder)
        let meeting = PendingMeeting(id: UUID(), clubID: club.id, recordedAt: .now, seconds: 20,
                                     loudest: -20, stoppedAtLimit: false)
        try await store.save(meeting)
        try Data("audio".utf8).write(to: store.audioFile(for: meeting.id))
        try await store.saveRecaps([], in: club.id)
        #expect(await store.pending(in: club.id) == [meeting])

        // The guest's name that Settings saved.
        let defaults = UserDefaults(suiteName: "SignOutTests-\(UUID().uuidString)") ?? .standard
        defaults.set("Neha", forKey: SettingsModel.nameKey)

        try await SignOutCleanup(clubs: clubs, recaps: store, defaults: defaults).run()

        #expect(defaults.string(forKey: SettingsModel.nameKey) == nil)
        #expect(!exists(recapsFolder))
        #expect(!exists(clubsFolder))
        #expect(clubs.clubs.isEmpty)
        #expect(await store.pending(in: club.id).isEmpty)
    }

    @Test func cleanupWorksWhenNothingWasSaved() async throws {
        let clubs = MyClubs(service: FakeClubService(myUserID: UUID()), cache: ClubCache(folder: folder("clubs")))
        let recapsFolder = folder("recaps")
        let defaults = UserDefaults(suiteName: "SignOutTests-\(UUID().uuidString)") ?? .standard
        try await SignOutCleanup(clubs: clubs, recaps: RecapStore(folder: recapsFolder), defaults: defaults).run()
        #expect(!exists(recapsFolder))
    }
}

/// Ticket 11.7.1: "Sign out" in Settings, for a guest.
@MainActor
struct SignOutButtonTests {
    /// What the phone holds for one guest: a saved club, an unfinished recording and the name.
    private struct Phone {
        let clubsFolder: URL
        let recapsFolder: URL
        let clubs: MyClubs
        let store: RecapStore
        let defaults: UserDefaults

        var hasClubs: Bool { !clubs.clubs.isEmpty && exists(clubsFolder) }
        var hasRecordings: Bool { exists(recapsFolder) }
        var hasName: Bool { defaults.string(forKey: SettingsModel.nameKey) != nil }
    }

    private func phone() async throws -> Phone {
        let base = URL.temporaryDirectory.appending(path: "Sign-out button \(UUID().uuidString)", directoryHint: .isDirectory)
        let club = Club(id: UUID(), name: "Sunday Kitty", inviteCode: "KT7Q4M",
                        bookTitle: "The Hound of the Baskervilles", gutenbergID: 2852, createdAt: .distantPast)
        let clubsFolder = base.appending(path: "Clubs", directoryHint: .isDirectory)
        let clubs = MyClubs(service: FakeClubService(myUserID: UUID(), clubs: [club]), cache: ClubCache(folder: clubsFolder))
        await clubs.load()

        let recapsFolder = base.appending(path: "Recaps", directoryHint: .isDirectory)
        let store = RecapStore(folder: recapsFolder)
        try await store.save(PendingMeeting(id: UUID(), clubID: club.id, recordedAt: .now, seconds: 20,
                                            loudest: -20, stoppedAtLimit: false))

        let defaults = UserDefaults(suiteName: "SignOutTests-\(UUID().uuidString)") ?? .standard
        defaults.set("Neha", forKey: SettingsModel.nameKey)

        let phone = Phone(clubsFolder: clubsFolder, recapsFolder: recapsFolder, clubs: clubs, store: store, defaults: defaults)
        try #require(phone.hasClubs && phone.hasRecordings && phone.hasName)
        return phone
    }

    private func settings(_ phone: Phone, auth: any AuthService, online: Bool = true) -> SettingsModel {
        SettingsModel(
            membership: Membership(store: FakeMembershipStore(), defaults: phone.defaults),
            profile: FakeProfileService(),
            network: FakeNetworkStatus(isOnline: online),
            signOut: SignOut(auth: auth, cleanup: SignOutCleanup(
                clubs: phone.clubs, recaps: phone.store, defaults: phone.defaults)),
            defaults: phone.defaults
        )
    }

    /// Login, following the same user as the app does.
    private func login(_ auth: any AuthService) async throws -> (LoginModel, Task<Void, Never>) {
        let login = LoginModel(auth: auth, network: FakeNetworkStatus(isOnline: true))
        let following = Task { await login.followUser() }
        try await waitUntil { login.phase == .signedIn }
        return (login, following)
    }

    @Test func signOutSignsOutThenClearsThePhoneAndLoginShows() async throws {
        let phone = try await phone()
        let auth = SignOutAuth(recapsFolder: phone.recapsFolder)
        let (login, following) = try await login(auth)
        defer { following.cancel() }
        let model = settings(phone, auth: auth)

        model.askToSignOut()
        #expect(model.asksToSignOut)
        await model.confirmSignOut()

        #expect(!model.asksToSignOut)
        #expect(await auth.signOuts == 1)
        // The server was asked first, while everything was still on the phone.
        #expect(await auth.recordingsWereThereAtSignOut == true)
        #expect(!phone.hasClubs && phone.clubs.clubs.isEmpty)
        #expect(!phone.hasRecordings)
        #expect(!phone.hasName)
        #expect(model.note == nil)
        try await waitUntil { login.phase == .typing }
        #expect(login.name.isEmpty)
    }

    @Test func cancelChangesNothing() async throws {
        let phone = try await phone()
        let auth = SignOutAuth(recapsFolder: phone.recapsFolder)
        let model = settings(phone, auth: auth)

        model.askToSignOut()
        model.cancelSignOut()

        #expect(!model.asksToSignOut)
        #expect(await auth.signOuts == 0)
        #expect(await auth.currentUserID() != nil)
        #expect(phone.hasClubs && phone.hasRecordings && phone.hasName)
        #expect(model.note == nil)
    }

    @Test func aFailedSignOutSaysSoAndKeepsEverything() async throws {
        let phone = try await phone()
        let auth = SignOutAuth(recapsFolder: phone.recapsFolder, failure: .staysSignedIn)
        let (login, following) = try await login(auth)
        defer { following.cancel() }
        let model = settings(phone, auth: auth)

        model.askToSignOut()
        await model.confirmSignOut()

        #expect(model.note == .signOutFailed)
        #expect(!model.isSigningOut)
        #expect(await auth.currentUserID() != nil)
        #expect(phone.hasClubs && phone.hasRecordings && phone.hasName)
        #expect(login.phase == .signedIn)

        // "Try again" once the server answers.
        auth.setFailure(nil)
        await model.confirmSignOut()
        #expect(model.note == nil)
        #expect(!phone.hasClubs && !phone.hasRecordings)
        try await waitUntil { login.phase == .typing }
    }

    @Test func withNoInternetItStillSignsOutOnThePhone() async throws {
        let phone = try await phone()
        let auth = SignOutAuth(recapsFolder: phone.recapsFolder, failure: .signsOutOnPhoneThenThrows)
        let (login, following) = try await login(auth)
        defer { following.cancel() }
        let model = settings(phone, auth: auth, online: false)
        #expect(model.canSignOut)

        model.askToSignOut()
        await model.confirmSignOut()

        #expect(model.note == .offline)
        #expect(!phone.hasClubs && !phone.hasRecordings && !phone.hasName)
        try await waitUntil { login.phase == .typing }
    }

    @Test func signOutWaitsWhileRestoring() async throws {
        let phone = try await phone()
        let auth = SignOutAuth(recapsFolder: phone.recapsFolder)
        let store = FakeMembershipStore(restoreDelay: .milliseconds(200))
        let model = SettingsModel(
            membership: Membership(store: store, defaults: phone.defaults),
            profile: FakeProfileService(),
            network: FakeNetworkStatus(isOnline: true),
            signOut: SignOut(auth: auth, cleanup: SignOutCleanup(
                clubs: phone.clubs, recaps: phone.store, defaults: phone.defaults)),
            defaults: phone.defaults
        )
        let restoring = Task { await model.restore() }
        try await waitUntil { model.isRestoring }

        #expect(!model.canSignOut)
        model.askToSignOut()
        #expect(!model.asksToSignOut)
        await restoring.value
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(condition())
    }
}

/// A guest's sign-in that can fail the way Supabase does.
@MainActor
private final class SignOutAuth: AuthService {
    enum Failure {
        /// The server said no, and the phone still has the user.
        case staysSignedIn
        /// No internet: Supabase forgets the session on the phone, then throws.
        case signsOutOnPhoneThenThrows
    }

    private var userID: UUID? = UUID() {
        didSet { for watcher in watchers { watcher.yield(userID) } }
    }
    private var watchers: [AsyncStream<UUID?>.Continuation] = []
    private var failure: Failure?
    private let recapsFolder: URL
    private(set) var signOuts = 0
    private(set) var recordingsWereThereAtSignOut: Bool?

    init(recapsFolder: URL, failure: Failure? = nil) {
        self.recapsFolder = recapsFolder
        self.failure = failure
    }

    func setFailure(_ failure: Failure?) { self.failure = failure }

    func currentUserID() async -> UUID? { userID }

    func userChanges() async -> AsyncStream<UUID?> {
        let (users, continuation) = AsyncStream.makeStream(of: UUID?.self)
        continuation.yield(userID)
        watchers.append(continuation)
        return users
    }

    func signInAsGuest(name: String) async throws -> UUID {
        let id = UUID()
        userID = id
        return id
    }

    func signOut() async throws {
        signOuts += 1
        recordingsWereThereAtSignOut = FileManager.default.fileExists(atPath: recapsFolder.path(percentEncoded: false))
        switch failure {
        case .staysSignedIn:
            throw AppError.server(status: 500)
        case .signsOutOnPhoneThenThrows:
            userID = nil
            throw AppError.noInternet
        case nil:
            userID = nil
        }
    }
}

private func exists(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
}
