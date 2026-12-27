import AuthenticationServices
import Foundation
import Synchronization
import Testing
@testable import KittyReads

/// Ticket 11.8: "Delete my account" in Settings, for guests and Apple users.
@MainActor
struct DeleteAccountTests {
    private struct Phone {
        let clubs: MyClubs
        let clubsFolder: URL
        let chatsFolder: URL
        let defaults: UserDefaults
        let cleanup: SignOutCleanup

        var isCleared: Bool {
            clubs.clubs.isEmpty
                && defaults.string(forKey: SettingsModel.nameKey) == nil
                && !FileManager.default.fileExists(atPath: chatsFolder.path(percentEncoded: false))
        }

        var isUntouched: Bool {
            !clubs.clubs.isEmpty
                && defaults.string(forKey: SettingsModel.nameKey) == "Neha"
                && FileManager.default.fileExists(atPath: chatsFolder.path(percentEncoded: false))
        }
    }

    private let club = Club(id: UUID(), name: "Sunday Kitty", inviteCode: "KT7Q4M",
                            bookTitle: "The Hound of the Baskervilles", gutenbergID: 2852, createdAt: .distantPast)
    private static let deleted = Data(#"{"deleted":true}"#.utf8)

    private func phone() async throws -> Phone {
        let base = URL.temporaryDirectory.appending(path: "Delete \(UUID().uuidString)", directoryHint: .isDirectory)
        let clubsFolder = base.appending(path: "Clubs", directoryHint: .isDirectory)
        let clubs = MyClubs(service: FakeClubService(myUserID: UUID(), clubs: [club]), cache: ClubCache(folder: clubsFolder))
        await clubs.load()
        let chatsFolder = base.appending(path: "Chats", directoryHint: .isDirectory)
        let chats = ChatStore(folder: chatsFolder)
        try await chats.save([.margo: [ChatEntry(question: "Kya hua?", status: .answered(FakeAnswerService.sampleAnswer))]],
                             for: FakeBookOpener.sampleBook.id)
        let defaults = UserDefaults(suiteName: "DeleteAccountTests-\(UUID().uuidString)") ?? .standard
        defaults.set("Neha", forKey: SettingsModel.nameKey)
        let cleanup = SignOutCleanup(clubs: clubs, recaps: RecapStore(folder: base.appending(path: "Recaps")),
                                     chats: chats, defaults: defaults)
        let phone = Phone(clubs: clubs, clubsFolder: clubsFolder, chatsFolder: chatsFolder, defaults: defaults, cleanup: cleanup)
        try #require(phone.isUntouched)
        return phone
    }

    private func settings(_ phone: Phone, auth: FakeBackend, apple: FakeAppleConfirm = FakeAppleConfirm(),
                          online: Bool = true) async -> SettingsModel {
        let model = SettingsModel(
            membership: Membership(store: FakeMembershipStore(), defaults: phone.defaults),
            profile: FakeProfileService(),
            network: FakeNetworkStatus(isOnline: online),
            signOut: SignOut(auth: auth, cleanup: phone.cleanup),
            apple: apple,
            defaults: phone.defaults
        )
        await model.loadSignInKind()
        return model
    }

    // MARK: Guests

    @Test func aGuestIsDeletedWithoutAppleAndThePhoneIsCleared() async throws {
        let phone = try await phone()
        let auth = FakeBackend(kind: .guest)
        await auth.setReply(for: "delete-account", data: Self.deleted)
        let apple = FakeAppleConfirm()
        let model = await settings(phone, auth: auth, apple: apple)

        #expect(model.canDelete)
        model.askToDelete()
        #expect(model.asksToDelete)
        await model.confirmDelete()

        #expect(!model.asksToDelete)
        #expect(apple.asks == 0)
        #expect(await auth.deleteRequests == [DeleteAccountRequest(appleCode: nil)])
        #expect(await auth.currentUserID() == nil)
        #expect(phone.isCleared)
        #expect(model.note == nil)
        #expect(!model.isDeleting)
    }

    @Test func aGuestSendsNoAppleCodeToTheServer() throws {
        let body = try JSONEncoder().encode(DeleteAccountRequest(appleCode: nil))
        #expect(String(decoding: body, as: UTF8.self) == "{}")
        let apple = try JSONEncoder().encode(DeleteAccountRequest(appleCode: "c1"))
        #expect(String(decoding: apple, as: UTF8.self) == #"{"appleCode":"c1"}"#)
    }

    @Test func theGuestWordsNameTheDeletedFriendAndSayItCantBeUndone() async throws {
        let model = await settings(try await phone(), auth: FakeBackend(kind: .guest))
        #expect(model.deleteText == """
            This deletes your account for good. Your messages stay in your clubs as “Neha (Deleted)”. \
            A club where you're the only member is deleted. You can't undo this.
            """)
        #expect(!model.deleteText.contains("Apple"))
    }

    // MARK: Apple users

    @Test func anAppleUserConfirmsWithAppleAndTheCodeGoesToTheServer() async throws {
        let phone = try await phone()
        let auth = FakeBackend(kind: .apple)
        await auth.setReply(for: "delete-account", data: Self.deleted)
        let apple = FakeAppleConfirm(.code("one-time-code"))
        let model = await settings(phone, auth: auth, apple: apple)

        model.askToDelete()
        await model.confirmDelete()

        #expect(apple.asks == 1)
        #expect(await auth.deleteRequests == [DeleteAccountRequest(appleCode: "one-time-code")])
        #expect(await auth.currentUserID() == nil)
        #expect(phone.isCleared)
        #expect(model.note == nil)
    }

    @Test func theAppleWordsSayAppleAsksAndANewAccountStartsEmpty() async throws {
        let model = await settings(try await phone(), auth: FakeBackend(kind: .apple))
        #expect(model.deleteText.hasPrefix("This deletes your account for good."))
        #expect(model.deleteText.hasSuffix(
            " Apple will ask you to confirm. If you sign in again, you start a new, empty account."))
    }

    @Test func closingApplesSheetChangesNothing() async throws {
        let phone = try await phone()
        let auth = FakeBackend(kind: .apple)
        await auth.setReply(for: "delete-account", data: Self.deleted)
        let model = await settings(phone, auth: auth, apple: FakeAppleConfirm(.cancelled))

        model.askToDelete()
        await model.confirmDelete()

        #expect(await auth.deleteRequests.isEmpty)
        #expect(await auth.currentUserID() != nil)
        #expect(phone.isUntouched)
        #expect(model.note == nil)
    }

    @Test func appleSayingNoShowsThatDidntWorkAndDeletesNothing() async throws {
        let phone = try await phone()
        let auth = FakeBackend(kind: .apple)
        await auth.setReply(for: "delete-account", data: Self.deleted)
        let model = await settings(phone, auth: auth, apple: FakeAppleConfirm(.failed))

        model.askToDelete()
        await model.confirmDelete()

        #expect(await auth.deleteRequests.isEmpty)
        #expect(phone.isUntouched)
        #expect(model.note == .deleteFailed)
    }

    // MARK: When it fails

    @Test func aServerErrorKeepsEverythingAndTryAgainWorks() async throws {
        let phone = try await phone()
        let auth = FakeBackend(kind: .guest)
        await auth.setReplies(for: "delete-account", [.failure(AppError.server(status: 500)), .success(Self.deleted)])
        let model = await settings(phone, auth: auth)

        model.askToDelete()
        await model.confirmDelete()

        #expect(model.note == .deleteFailed)
        #expect(await auth.currentUserID() != nil)
        #expect(phone.isUntouched)
        #expect(model.canDelete)

        // "Try again" on the strip.
        await model.confirmDelete()
        #expect(model.note == nil)
        #expect(await auth.currentUserID() == nil)
        #expect(phone.isCleared)
    }

    @Test func aReplyThatDoesntSayDeletedCountsAsFailed() async throws {
        let phone = try await phone()
        let auth = FakeBackend(kind: .guest)
        await auth.setReply(for: "delete-account", data: Data(#"{"deleted":false}"#.utf8))
        let model = await settings(phone, auth: auth)

        model.askToDelete()
        await model.confirmDelete()

        #expect(model.note == .deleteFailed)
        #expect(phone.isUntouched)
    }

    @Test func noInternetTurnsDeleteOff() async throws {
        let model = await settings(try await phone(), auth: FakeBackend(kind: .guest), online: false)
        #expect(!model.canDelete)
        model.askToDelete()
        #expect(!model.asksToDelete)
    }

    @Test func cancelClosesTheMessageAndChangesNothing() async throws {
        let phone = try await phone()
        let auth = FakeBackend(kind: .guest)
        let model = await settings(phone, auth: auth)

        model.askToDelete()
        model.cancelDelete()

        #expect(!model.asksToDelete)
        #expect(await auth.deleteRequests.isEmpty)
        #expect(phone.isUntouched)
    }

    @Test func nothingElseCanStartWhileDeleting() async throws {
        let phone = try await phone()
        let auth = FakeBackend(kind: .apple)
        await auth.setReply(for: "delete-account", data: Self.deleted)
        let apple = FakeAppleConfirm(.code("c"), holds: true)
        let model = await settings(phone, auth: auth, apple: apple)

        model.askToDelete()
        let deleting = Task { await model.confirmDelete() }
        try await waitUntil { apple.isHolding }

        #expect(model.isDeleting)
        #expect(!model.canDelete && !model.canSignOut && !model.canRestore && !model.canChange)
        model.askToSignOut()
        #expect(!model.asksToSignOut)

        apple.finish()
        await deleting.value
        #expect(!model.isDeleting)
        #expect(phone.isCleared)
    }

    // MARK: Apple's sheet

    @Test func aClosedAppleSheetIsCancelledAndOtherErrorsFail() {
        let closed = ASAuthorizationError(.canceled)
        #expect(AppleConfirmResult.from(.failure(closed)) == .cancelled)
        #expect(AppleConfirmResult.from(.failure(ASAuthorizationError(.failed))) == .failed)
        #expect(AppleConfirmResult.from(.failure(AppError.noInternet)) == .failed)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(condition())
    }
}

/// Ticket 11.8: a deleted friend's messages in the club chat.
@MainActor
struct DeletedFriendInChatTests {
    private let club = Club(id: UUID(), name: "Sunday Kitty", inviteCode: "KT7Q4M",
                            bookTitle: "The Hound of the Baskervilles", gutenbergID: 2852, createdAt: .distantPast)

    private func room() -> ClubRoom {
        let folder = URL.temporaryDirectory.appending(path: "Deleted \(UUID().uuidString)", directoryHint: .isDirectory)
        let me = UUID()
        return ClubRoom(club: club, myUserID: me, service: FakeClubService(myUserID: me), cache: ClubCache(folder: folder))
    }

    @Test func theServersMessageOfADeletedFriendShowsTheirNameWithDeleted() throws {
        let json = """
            {"id":7,"club_id":"\(club.id.uuidString)","sender_id":null,"ai_member":null,"body":"Loved it",
             "chapter":2,"for_everyone":false,"created_at":"2026-12-28T10:00:00Z","deleted_sender_name":"Neha"}
            """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let message = try decoder.decode(ClubMessage.self, from: Data(json.utf8))
        #expect(message.deletedSenderName == "Neha")
        #expect(room().senderName(of: message) == "Neha (Deleted)")
    }

    @Test func aHiddenMessageOfADeletedFriendShowsTheNameToo() {
        let hidden = HiddenMessage(id: 8, clubID: club.id, senderID: nil, aiMember: nil, chapter: 9,
                                   createdAt: .distantPast, deletedSenderName: "Asha")
        #expect(room().senderName(of: hidden) == "Asha (Deleted)")
    }

    @Test func oldMessagesWithoutTheFieldStillRead() throws {
        let json = """
            {"id":7,"club_id":"\(club.id.uuidString)","sender_id":null,"ai_member":2,"body":"Hi",
             "chapter":1,"for_everyone":false,"created_at":"2026-12-28T10:00:00Z"}
            """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let message = try decoder.decode(ClubMessage.self, from: Data(json.utf8))
        #expect(message.deletedSenderName == nil)
        // An AI member's answer has no friend's name.
        #expect(room().senderName(of: message) == nil)
    }
}

/// Ticket 11.8: the real SupabaseBackend, with a stand-in for Supabase.
@MainActor
struct SupabaseDeleteAccountTests {
    private func server(deleteStatus: Int = 200) throws -> (SupabaseBackend, String) {
        let host = "\(UUID().uuidString).test"
        DeleteStandIn.deleteStatus.withLock { $0[host] = deleteStatus }
        let setup = URLSessionConfiguration.ephemeral
        setup.protocolClasses = [DeleteStandIn.self]
        let address = try #require(URL(string: "https://\(host)"))
        let backend = SupabaseBackend(
            config: AppConfig(supabaseURL: address, supabasePublishableKey: "test"),
            urlSession: URLSession(configuration: setup)
        )
        return (backend, host)
    }

    @Test(.timeLimit(.minutes(1)))
    func itCallsDeleteAccountWithTheAppleCode() async throws {
        let (backend, host) = try server()
        _ = try await backend.signInAsGuest(name: "Neha")

        try await backend.deleteAccount(appleCode: "one-time-code")

        let sent = try #require(DeleteStandIn.lastDeleteBody(for: host))
        #expect(sent == ["appleCode": "one-time-code"])
    }

    @Test(.timeLimit(.minutes(1)))
    func aServerErrorThrows() async throws {
        let (backend, _) = try server(deleteStatus: 502)
        _ = try await backend.signInAsGuest(name: "Neha")

        await #expect(throws: AppError.server(status: 502)) {
            try await backend.deleteAccount(appleCode: nil)
        }
        #expect(await backend.currentUserID() != nil)
    }

    /// After the delete, the server no longer knows the user, so its sign-out fails.
    /// The phone must still sign out, or Login would never come back.
    @Test(.timeLimit(.minutes(1)))
    func afterTheDeleteThePhoneStillSignsOut() async throws {
        let (backend, _) = try server()
        _ = try await backend.signInAsGuest(name: "Neha")
        let folder = URL.temporaryDirectory.appending(path: "DeleteSupabase \(UUID().uuidString)", directoryHint: .isDirectory)
        let clubs = MyClubs(service: FakeClubService(myUserID: UUID()), cache: ClubCache(folder: folder))
        let signOut = SignOut(auth: backend, cleanup: SignOutCleanup(
            clubs: clubs, recaps: RecapStore(folder: folder.appending(path: "Recaps")),
            chats: ChatStore(folder: folder.appending(path: "Chats")),
            defaults: UserDefaults(suiteName: "DeleteSupabase-\(UUID().uuidString)") ?? .standard))

        let outcome = await DeleteAccount(signOut: signOut, apple: FakeAppleConfirm()).run(kind: .guest)

        #expect(outcome == .deleted)
        #expect(await backend.currentUserID() == nil)
    }
}

/// Answers Apple's confirm sheet in tests. Can hold its answer until `finish()`.
@MainActor
private final class FakeAppleConfirm: AppleConfirming {
    private let result: AppleConfirmResult
    private let holds: Bool
    private var held: CheckedContinuation<Void, Never>?
    private(set) var asks = 0

    var isHolding: Bool { held != nil }

    init(_ result: AppleConfirmResult = .code("code"), holds: Bool = false) {
        self.result = result
        self.holds = holds
    }

    func confirm() async -> AppleConfirmResult {
        asks += 1
        if holds { await withCheckedContinuation { held = $0 } }
        return result
    }

    func finish() {
        held?.resume()
        held = nil
    }
}

/// Answers like Supabase: a guest from /signup, our delete-account function, and a sign-out
/// that fails the way it does once the user is gone.
private nonisolated final class DeleteStandIn: URLProtocol {
    static let deleteStatus = Mutex<[String: Int]>([:])
    private static let deleteBodies = Mutex<[String: Data]>([:])
    static let guest = UUID(uuidString: "44444444-4444-4444-4444-444444444444") ?? UUID()

    static func lastDeleteBody(for host: String) -> [String: String]? {
        guard let data = deleteBodies.withLock({ $0[host] }) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: String]
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let host = url.host() else { return }
        let status: Int
        let body: String
        if url.path().hasSuffix("/signup") {
            (status, body) = (200, Self.session(user: Self.guest))
        } else if url.path().hasSuffix("/functions/v1/delete-account") {
            Self.deleteBodies.withLock { $0[host] = Self.body(of: request) }
            let code = Self.deleteStatus.withLock { $0[host] } ?? 200
            (status, body) = code == 200 ? (200, #"{"deleted":true}"#) : (code, #"{"error":"apple_failed"}"#)
        } else if url.path().hasSuffix("/logout") {
            // The user is gone, so the server can't find the session.
            (status, body) = (403, #"{"code":"session_not_found","msg":"Session from session_id claim in JWT does not exist"}"#)
        } else {
            (status, body) = (404, #"{"error":"not_found"}"#)
        }
        let headers = ["Content-Type": "application/json", "X-Supabase-Api-Version": "2024-01-01"]
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    /// URLSession hands a stand-in the body as a stream.
    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }

    private static func session(user: UUID) -> String {
        """
        {"access_token":"a","token_type":"bearer","expires_in":3600,"expires_at":4102444800,"refresh_token":"r",
         "user":{"id":"\(user.uuidString)","aud":"authenticated","app_metadata":{},"is_anonymous":true,
         "user_metadata":{},"created_at":"2026-12-28T00:00:00Z","updated_at":"2026-12-28T00:00:00Z"}}
        """
    }
}
