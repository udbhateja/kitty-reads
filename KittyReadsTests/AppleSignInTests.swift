import AuthenticationServices
import Foundation
import Synchronization
import Testing
@testable import KittyReads

/// Ticket 11.7: what the app takes from Apple's sheet.
struct AppleCredentialTests {
    private let token = Data("header.payload.signature".utf8)

    private func name(given: String? = nil, family: String? = nil) -> PersonNameComponents {
        var name = PersonNameComponents()
        name.givenName = given
        name.familyName = family
        return name
    }

    @Test func theNonceIsRandomAndHashedTheWayAppleExpects() {
        let first = AppleNonce.make()
        #expect(first.count == 32)
        #expect(first != AppleNonce.make())
        // SHA-256 of "abc", in small hex letters.
        #expect(AppleNonce.hashed("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func noTokenMeansNoCredential() {
        #expect(AppleCredential.make(idToken: nil, rawNonce: "n", name: nil) == nil)
        #expect(AppleCredential.make(idToken: Data(), rawNonce: "n", name: nil) == nil)
    }

    @Test func theFirstNameIsTakenWithoutSpaces() throws {
        let credential = try #require(AppleCredential.make(idToken: token, rawNonce: "n", name: name(given: "  Asha ", family: "Rao")))
        #expect(credential.idToken == "header.payload.signature")
        #expect(credential.rawNonce == "n")
        #expect(credential.givenName == "Asha")
    }

    @Test func onlyAFamilyNameIsUsedToo() {
        #expect(AppleCredential.make(idToken: token, rawNonce: "n", name: name(family: "Rao"))?.givenName == "Rao")
    }

    @Test(arguments: [nil, "", "   "])
    func noNameMeansTheNameStepAsks(given: String?) {
        let credential = AppleCredential.make(idToken: token, rawNonce: "n", name: given.map { name(given: $0) })
        #expect(credential != nil)
        #expect(credential?.givenName == nil)
    }

    @Test func aLongNameStopsAtWhatTheDatabaseKeeps() {
        let long = String(repeating: "a", count: 50)
        #expect(AppleCredential.make(idToken: token, rawNonce: "n", name: name(given: long))?.givenName?.count == GuestName.limit)
    }

    @Test func aClosedSheetIsNotAnError() {
        #expect(AppleSheetResult.from(.failure(ASAuthorizationError(.canceled)), rawNonce: "n") == .cancelled)
        #expect(AppleSheetResult.from(.failure(ASAuthorizationError(.failed)), rawNonce: "n") == .failed)
        #expect(AppleSheetResult.from(.failure(URLError(.notConnectedToInternet)), rawNonce: "n") == .failed)
    }
}

/// Ticket 11.7: Login's two choices, and the name for an Apple account.
@MainActor
struct LoginAppleTests {
    private let backend = FakeBackend(signedIn: false)
    private let network = FakeNetworkStatus()

    private func login(profile: FakeProfileService) -> LoginModel {
        let model = LoginModel(auth: backend, profile: profile, network: network)
        model.userChanged(to: nil)
        return model
    }

    private func apple(_ givenName: String? = nil, token: String = "apple-token") -> AppleSheetResult {
        .credential(AppleCredential(idToken: token, rawNonce: "raw-nonce", givenName: givenName))
    }

    @Test func loginStartsWithTwoChoicesAndAGuestCanGoBack() {
        let model = login(profile: FakeProfileService())
        #expect(model.phase == .choosing)
        #expect(model.showsChoices)
        #expect(model.canSignInWithApple)

        model.chooseGuest()
        #expect(model.phase == .typing)
        #expect(model.nameStep == .guest)
        #expect(model.showsBack)

        model.name = "Neha"
        model.goBack()
        #expect(model.phase == .choosing)
        #expect(model.name == "Neha")
    }

    @Test func aReturningAppleAccountGoesStraightInWithItsName() async {
        let profile = FakeProfileService(name: "Neha")
        let model = login(profile: profile)

        await model.appleSheetEnded(apple("Asha"))

        #expect(model.phase == .signedIn)
        #expect(await backend.appleCredentials.map(\.rawNonce) == ["raw-nonce"])
        // Apple's name never replaces the one the club already knows.
        #expect(await profile.savedNames.isEmpty)
        #expect(await backend.guestName == nil)
    }

    @Test func aNewAppleAccountTakesTheNameAppleGave() async {
        let profile = FakeProfileService(name: GuestName.serverDefault)
        let model = login(profile: profile)

        await model.appleSheetEnded(apple("Asha"))

        #expect(model.phase == .signedIn)
        #expect(await profile.savedNames == ["Asha"])
    }

    @Test func aNewAppleAccountWithNoNameAsksForOne() async {
        let profile = FakeProfileService(name: GuestName.serverDefault)
        let model = login(profile: profile)

        await model.appleSheetEnded(apple(nil))

        #expect(model.phase == .typing)
        #expect(model.nameStep == .apple)
        #expect(!model.showsBack)
        #expect(model.name.isEmpty)

        model.name = " Ravi "
        await model.submit()
        #expect(model.phase == .signedIn)
        #expect(await profile.savedNames == ["Ravi"])
        // No guest was made on the way.
        #expect(await backend.guestName == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func theNewUserOnTheStreamDoesntSkipTheNameStep() async throws {
        let model = LoginModel(auth: backend, profile: FakeProfileService(name: GuestName.serverDefault), network: network)
        let following = Task { await model.followUser() }
        defer { following.cancel() }
        while model.phase != .choosing { try await Task.sleep(for: .milliseconds(10)) }

        await model.appleSheetEnded(apple(nil))
        // Give the stream time to hand over the new user.
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.phase == .typing)
        #expect(model.nameStep == .apple)
    }

    @Test func whenTheNameCantBeReadTheAccountStillGetsIn() async {
        let profile = FakeProfileService(name: GuestName.serverDefault, error: .noInternet)
        let model = login(profile: profile)

        await model.appleSheetEnded(apple("Asha"))
        // The account is there either way, so the app shows. Settings can change the name.
        #expect(model.phase == .signedIn)
        #expect(await profile.savedNames.isEmpty)
    }

    @Test func aNameThatDidntSaveKeepsItsWordsForTryAgain() async {
        let profile = SaveFailsOnceProfile()
        let model = LoginModel(auth: backend, profile: profile, network: network)
        model.userChanged(to: nil)

        await model.appleSheetEnded(apple("Asha"))
        #expect(model.phase == .failed)
        #expect(model.nameStep == .apple)
        #expect(model.name == "Asha")
        #expect(!model.showsBack)

        await model.submit()
        #expect(model.phase == .signedIn)
        #expect(await profile.saved == ["Asha"])
    }

    @Test func aFailedAppleSignInSaysSoOnTheChoices() async {
        let model = login(profile: FakeProfileService())
        await backend.setSignInError(.server(status: 400))

        await model.appleSheetEnded(apple("Asha"))
        #expect(model.phase == .choosing)
        #expect(model.appleFailed)

        model.clearFailure()
        #expect(!model.appleFailed)
    }

    @Test func aClosedSheetChangesNothingAndAppleSayingNoIsShown() async {
        let model = login(profile: FakeProfileService())
        await model.appleSheetEnded(.cancelled)
        #expect(model.phase == .choosing)
        #expect(!model.appleFailed)

        await model.appleSheetEnded(.failed)
        #expect(model.phase == .choosing)
        #expect(model.appleFailed)
        #expect(await backend.appleCredentials.isEmpty)
    }

    @Test func noInternetTurnsAppleOff() async {
        let model = login(profile: FakeProfileService())
        network.isOnline = false
        #expect(!model.canSignInWithApple)

        await model.appleSheetEnded(apple("Asha"))
        #expect(model.phase == .choosing)
        #expect(await backend.appleCredentials.isEmpty)
    }

    @Test func signingOutAfterAppleShowsTheChoicesAgain() async {
        let model = login(profile: FakeProfileService(name: "Neha"))
        await model.appleSheetEnded(apple("Asha"))
        #expect(model.phase == .signedIn)

        model.userChanged(to: nil)
        #expect(model.phase == .choosing)
        #expect(model.nameStep == .guest)
        #expect(model.name.isEmpty)
    }
}

/// The name check finds a new account, and the first save fails.
private actor SaveFailsOnceProfile: ProfileService {
    private(set) var saved: [String] = []
    private var failed = false

    func myName() async throws -> String { GuestName.serverDefault }

    func changeName(to name: String) async throws -> String {
        if !failed {
            failed = true
            throw AppError.server(status: 500)
        }
        saved.append(name)
        return name
    }
}

/// Ticket 11.7: Settings' "Account", linking a guest, and the sign-out words.
@MainActor
struct SettingsAccountTests {
    private struct Phone {
        let clubs: MyClubs
        let clubsFolder: URL
        let chatsFolder: URL
        let defaults: UserDefaults
        let cleanup: SignOutCleanup
    }

    private let club = Club(id: UUID(), name: "Sunday Kitty", inviteCode: "KT7Q4M",
                            bookTitle: "The Hound of the Baskervilles", gutenbergID: 2852, createdAt: .distantPast)

    private func phone(serverClubs: [Club]? = nil) async throws -> Phone {
        let base = URL.temporaryDirectory.appending(path: "Account \(UUID().uuidString)", directoryHint: .isDirectory)
        let clubsFolder = base.appending(path: "Clubs", directoryHint: .isDirectory)
        let service = FakeClubService(myUserID: UUID(), clubs: serverClubs ?? [club])
        let clubs = MyClubs(service: service, cache: ClubCache(folder: clubsFolder))
        await clubs.load()
        let chatsFolder = base.appending(path: "Chats", directoryHint: .isDirectory)
        let chats = ChatStore(folder: chatsFolder)
        try await chats.save([.margo: [ChatEntry(question: "Kya hua?", status: .answered(FakeAnswerService.sampleAnswer))]],
                             for: FakeBookOpener.sampleBook.id)
        let defaults = UserDefaults(suiteName: "SettingsAccountTests-\(UUID().uuidString)") ?? .standard
        defaults.set("Neha", forKey: SettingsModel.nameKey)
        let cleanup = SignOutCleanup(clubs: clubs, recaps: RecapStore(folder: base.appending(path: "Recaps")),
                                     chats: chats, defaults: defaults)
        return Phone(clubs: clubs, clubsFolder: clubsFolder, chatsFolder: chatsFolder, defaults: defaults, cleanup: cleanup)
    }

    private func settings(_ phone: Phone, auth: FakeBackend, profile: FakeProfileService = FakeProfileService(),
                          online: Bool = true) async -> SettingsModel {
        let model = SettingsModel(
            membership: Membership(store: FakeMembershipStore(), defaults: phone.defaults),
            profile: profile,
            network: FakeNetworkStatus(isOnline: online),
            signOut: SignOut(auth: auth, cleanup: phone.cleanup),
            defaults: phone.defaults
        )
        await model.loadSignInKind()
        return model
    }

    private let credential = AppleCredential(idToken: "apple-token", rawNonce: "raw-nonce", givenName: "Asha")

    @Test func aGuestSeesAppleAndTheGuestSignOutWords() async throws {
        let model = await settings(try await phone(), auth: FakeBackend(kind: .guest))
        #expect(model.signInKind == .guest)
        #expect(model.isGuest)
        #expect(model.canLinkApple)
        #expect(model.signOutText == SettingsWords.signOutTextGuest)
        #expect(model.signOutText.contains("rejoin a club with its invite code"))
    }

    @Test func anAppleUserSeesNoButtonAndWordsThatSayTheClubsStay() async throws {
        let model = await settings(try await phone(), auth: FakeBackend(kind: .apple))
        #expect(model.signInKind == .apple)
        #expect(!model.isGuest)
        #expect(!model.canLinkApple)
        #expect(model.signOutText == SettingsWords.signOutTextApple)
        #expect(model.signOutText.contains("stay saved"))
    }

    @Test func linkingKeepsTheSameUserNameAndClubs() async throws {
        let phone = try await phone()
        let auth = FakeBackend(kind: .guest)
        let guest = await auth.currentUserID()
        let profile = FakeProfileService(name: "Neha")
        let model = await settings(phone, auth: auth, profile: profile)

        await model.appleSheetEnded(.credential(credential))

        #expect(model.signInKind == .apple)
        #expect(!model.isLinking)
        #expect(model.note == nil)
        #expect(await auth.currentUserID() == guest)
        #expect(await auth.signInKind() == .apple)
        // Apple's name doesn't replace the guest's.
        #expect(await profile.savedNames.isEmpty)
        #expect(phone.clubs.clubs == [club])
        #expect(phone.defaults.string(forKey: SettingsModel.nameKey) == "Neha")
    }

    @Test func noInternetTurnsAppleOff() async throws {
        let auth = FakeBackend(kind: .guest)
        let model = await settings(try await phone(), auth: auth, online: false)
        #expect(!model.canLinkApple)

        await model.appleSheetEnded(.credential(credential))
        #expect(model.signInKind == .guest)
        #expect(await auth.appleCredentials.isEmpty)
    }

    @Test func aFailedLinkSaysSoAndStaysAGuest() async throws {
        let auth = FakeBackend(kind: .guest)
        let model = await settings(try await phone(), auth: auth)
        await auth.setSignInError(.server(status: 422))

        await model.appleSheetEnded(.credential(credential))
        #expect(model.note == .appleFailed)
        #expect(model.signInKind == .guest)

        await model.appleSheetEnded(.cancelled)
        #expect(model.note == nil)
        await model.appleSheetEnded(.failed)
        #expect(model.note == .appleFailed)
    }

    @Test func anAppleAccountThatIsTakenAsksBeforeSwitching() async throws {
        let phone = try await phone()
        let auth = FakeBackend(kind: .guest)
        let guest = await auth.currentUserID()
        await auth.addAppleUser(token: "apple-token")
        let model = await settings(phone, auth: auth)

        await model.appleSheetEnded(.credential(credential))
        #expect(model.asksToSwitch)

        // "Cancel" keeps the guest and everything on the phone.
        model.cancelSwitch()
        #expect(!model.asksToSwitch)
        #expect(model.signInKind == .guest)
        #expect(await auth.currentUserID() == guest)
        #expect(phone.clubs.clubs == [club])
        #expect(FileManager.default.fileExists(atPath: phone.chatsFolder.path(percentEncoded: false)))
    }

    @Test func switchingDropsTheGuestAndLoadsTheAppleUsersClubs() async throws {
        let phone = try await phone()
        let auth = FakeBackend(kind: .guest)
        let appleUser = UUID()
        await auth.addAppleUser(token: "apple-token", id: appleUser)
        let profile = FakeProfileService(name: "Asha R")
        let model = await settings(phone, auth: auth, profile: profile)

        await model.appleSheetEnded(.credential(credential))
        await model.confirmSwitch()

        #expect(!model.asksToSwitch)
        #expect(model.note == nil)
        #expect(model.signInKind == .apple)
        #expect(await auth.currentUserID() == appleUser)
        // The guest's chats and saved name are gone from the phone. The clubs list came again from the server.
        #expect(!FileManager.default.fileExists(atPath: phone.chatsFolder.path(percentEncoded: false)))
        #expect(phone.clubs.clubs == [club])
        #expect(!phone.clubs.isFromPhone)
        #expect(model.name == "Asha R")
    }

    @Test func aFailedSwitchKeepsTheGuestAndItsPhone() async throws {
        let phone = try await phone()
        let auth = FakeBackend(kind: .guest)
        let guest = await auth.currentUserID()
        await auth.addAppleUser(token: "apple-token")
        let model = await settings(phone, auth: auth)

        await model.appleSheetEnded(.credential(credential))
        await auth.setSignInError(.noInternet)
        await model.confirmSwitch()

        #expect(model.note == .appleFailed)
        #expect(model.signInKind == .guest)
        #expect(await auth.currentUserID() == guest)
        #expect(FileManager.default.fileExists(atPath: phone.chatsFolder.path(percentEncoded: false)))
        #expect(phone.defaults.string(forKey: SettingsModel.nameKey) == "Neha")
    }
}

/// Ticket 11.7: the real SupabaseBackend, with a stand-in for Supabase's token endpoint.
@MainActor
struct SupabaseAppleTests {
    private func server(_ answers: AppleStandIn.Answers) throws -> (SupabaseBackend, String) {
        let host = "\(UUID().uuidString).test"
        AppleStandIn.answers.withLock { $0[host] = answers }
        let setup = URLSessionConfiguration.ephemeral
        setup.protocolClasses = [AppleStandIn.self]
        let address = try #require(URL(string: "https://\(host)"))
        let backend = SupabaseBackend(
            config: AppConfig(supabaseURL: address, supabasePublishableKey: "test"),
            urlSession: URLSession(configuration: setup)
        )
        return (backend, host)
    }

    private let credential = AppleCredential(idToken: "apple-token", rawNonce: "raw-nonce", givenName: nil)

    @Test(.timeLimit(.minutes(1)))
    func aGuestLinksAppleAndStaysTheSameUser() async throws {
        let (backend, host) = try server(.link)
        let guest = try await backend.signInAsGuest(name: "Neha")
        #expect(await backend.signInKind() == .guest)

        try await backend.linkApple(credential)

        #expect(await backend.currentUserID() == guest)
        #expect(await backend.signInKind() == .apple)
        let sent = try #require(AppleStandIn.lastTokenBody(for: host))
        #expect(sent["provider"] as? String == "apple")
        #expect(sent["id_token"] as? String == "apple-token")
        #expect(sent["nonce"] as? String == "raw-nonce")
        #expect(sent["link_identity"] as? Bool == true)
    }

    @Test(.timeLimit(.minutes(1)))
    func anAppleAccountThatHasItsOwnUserCantBeLinked() async throws {
        let (backend, _) = try server(.taken)
        let guest = try await backend.signInAsGuest(name: "Neha")

        await #expect(throws: AppleSignInError.accountTaken) {
            try await backend.linkApple(credential)
        }
        #expect(await backend.currentUserID() == guest)
        #expect(await backend.signInKind() == .guest)
    }

    @Test(.timeLimit(.minutes(1)))
    func signingInWithAppleSendsTheTokenAndNonce() async throws {
        let (backend, host) = try server(.signIn)

        let user = try await backend.signInWithApple(credential)

        #expect(user == AppleStandIn.appleUser)
        #expect(await backend.signInKind() == .apple)
        let sent = try #require(AppleStandIn.lastTokenBody(for: host))
        #expect(sent["id_token"] as? String == "apple-token")
        #expect(sent["nonce"] as? String == "raw-nonce")
        #expect(sent["link_identity"] as? Bool != true)
    }
}

/// Answers like Supabase Auth: a guest from /signup, and Apple from /token?grant_type=id_token.
private nonisolated final class AppleStandIn: URLProtocol {
    enum Answers: Sendable {
        /// Linking works.
        case link
        /// The Apple Account already has a user.
        case taken
        /// A sign-in with Apple.
        case signIn
    }

    static let answers = Mutex<[String: Answers]>([:])
    private static let tokenBodies = Mutex<[String: Data]>([:])
    static let guest = UUID(uuidString: "22222222-2222-2222-2222-222222222222") ?? UUID()
    static let appleUser = UUID(uuidString: "33333333-3333-3333-3333-333333333333") ?? UUID()

    static func lastTokenBody(for host: String) -> [String: Any]? {
        guard let data = tokenBodies.withLock({ $0[host] }) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let host = url.host() else { return }
        let answers = Self.answers.withLock { $0[host] } ?? .signIn
        let status: Int
        let body: String
        if url.path().hasSuffix("/signup") {
            (status, body) = (200, Self.session(user: Self.guest, anonymous: true))
        } else if url.path().hasSuffix("/token") {
            Self.tokenBodies.withLock { $0[host] = Self.body(of: request) }
            switch answers {
            case .link:
                (status, body) = (200, Self.session(user: Self.guest, anonymous: false))
            case .taken:
                // The shape Supabase Auth answers in when the app sends its API version, as supabase-swift does.
                (status, body) = (422, #"{"code":"identity_already_exists","msg":"Identity is already linked to another user"}"#)
            case .signIn:
                (status, body) = (200, Self.session(user: Self.appleUser, anonymous: false))
            }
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

    private static func session(user: UUID, anonymous: Bool) -> String {
        """
        {"access_token":"a","token_type":"bearer","expires_in":3600,"expires_at":4102444800,"refresh_token":"r",
         "user":{"id":"\(user.uuidString)","aud":"authenticated","app_metadata":{},"is_anonymous":\(anonymous),
         "user_metadata":{},"created_at":"2026-12-27T00:00:00Z","updated_at":"2026-12-27T00:00:00Z"}}
        """
    }
}
