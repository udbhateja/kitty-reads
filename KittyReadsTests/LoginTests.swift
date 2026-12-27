import Foundation
import Supabase
import Testing
@testable import KittyReads

@MainActor
struct LoginTests {
    private let backend = FakeBackend(signedIn: false)
    private let network = FakeNetworkStatus()

    /// Login's guest name step, after it has found no user on the phone.
    private func login() async -> LoginModel {
        let model = LoginModel(auth: backend, profile: FakeProfileService(), network: network)
        model.userChanged(to: nil)
        model.chooseGuest()
        return model
    }

    /// The user arrives on a stream, so give it a moment.
    /// Sleep throws when the test's time limit cancels it, so a failure can't spin for ever.
    private func wait(for phase: LoginModel.Phase, in model: LoginModel) async throws {
        while model.phase != phase { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test(.timeLimit(.minutes(1)))
    func aPhoneWithAUserGoesStraightIn() async throws {
        let model = LoginModel(auth: FakeBackend(signedIn: true), profile: FakeProfileService(), network: network)
        let following = Task { await model.followUser() }
        defer { following.cancel() }
        try await wait(for: .signedIn, in: model)
    }

    @Test(.timeLimit(.minutes(1)))
    func aPhoneWithNoUserShowsLogin() async throws {
        let model = LoginModel(auth: backend, profile: FakeProfileService(), network: network)
        let following = Task { await model.followUser() }
        defer { following.cancel() }
        try await wait(for: .choosing, in: model)
    }

    @Test(.timeLimit(.minutes(1)))
    func aSessionThatEndsBringsLoginBack() async throws {
        let server = FakeBackend(signedIn: true)
        let model = LoginModel(auth: server, profile: FakeProfileService(), network: network)
        let following = Task { await model.followUser() }
        defer { following.cancel() }
        try await wait(for: .signedIn, in: model)

        try await server.signOut()
        try await wait(for: .choosing, in: model)

        model.chooseGuest()
        model.name = "Neha"
        await model.submit()
        #expect(model.phase == .signedIn)
    }

    @Test(.timeLimit(.minutes(1)))
    func theServersErrorCodeReachesTheApp() async throws {
        let server = try standInServer()
        _ = try await server.signInAsGuest(name: "Neha")

        await #expect(throws: AppError.server(status: 429)) {
            _ = try await server.call("limit", body: ["a": "b"], as: NoReply.self)
        }
        #expect(await server.currentUserID() != nil)
    }

    /// The real SupabaseBackend, talking to `EndedSessionServer` in place of our server.
    private func standInServer() throws -> SupabaseBackend {
        let setup = URLSessionConfiguration.ephemeral
        setup.protocolClasses = [EndedSessionServer.self]
        // A new address each run, so no saved session is left over from the last one.
        let address = try #require(URL(string: "https://\(UUID().uuidString).test"))
        return SupabaseBackend(
            config: AppConfig(supabaseURL: address, supabasePublishableKey: "test"),
            urlSession: URLSession(configuration: setup)
        )
    }

    /// The real SupabaseBackend, with a stand-in for the server that has ended the session.
    @Test(.timeLimit(.minutes(1)))
    func aCallRefusedForAnEndedSessionBringsLoginBack() async throws {
        let server = try standInServer()
        let model = LoginModel(auth: server, profile: FakeProfileService(), network: network)
        let following = Task { await model.followUser() }
        defer { following.cancel() }
        try await wait(for: .choosing, in: model)
        model.chooseGuest()
        model.name = "Neha"
        await model.submit()
        #expect(model.phase == .signedIn)

        await #expect(throws: AppError.notSignedIn) {
            _ = try await server.call("any", body: ["a": "b"], as: NoReply.self)
        }
        try await wait(for: .choosing, in: model)
        #expect(await server.currentUserID() == nil)
    }

    @Test(arguments: ["", "   ", " \n "])
    func continueIsOffWithoutAName(name: String) async {
        let model = await login()
        model.name = name
        #expect(!model.canContinue)

        await model.submit()
        #expect(model.phase == .typing)
        #expect(await backend.guestName == nil)
    }

    @Test func aNameGetsYouIn() async {
        let model = await login()
        model.name = "  Neha "
        #expect(model.canContinue)

        await model.submit()
        #expect(model.phase == .signedIn)
        #expect(await backend.guestName == "Neha")
    }

    @Test func noInternetTurnsContinueOffAndKeepsTheName() async {
        let model = await login()
        model.name = "Neha"
        network.isOnline = false
        #expect(model.isOffline)
        #expect(!model.canContinue)

        await model.submit()
        #expect(model.phase == .typing)
        #expect(model.name == "Neha")
        #expect(await backend.guestName == nil)

        network.isOnline = true
        #expect(model.canContinue)
    }

    @Test(arguments: [AppError.server(status: 500), .noInternet])
    func aFailedLoginCanBeTriedAgain(error: AppError) async {
        let model = await login()
        model.name = "Neha"
        await backend.setSignInError(error)

        await model.submit()
        #expect(model.phase == .failed)
        #expect(model.canContinue)

        await backend.setSignInError(nil)
        await model.submit()
        #expect(model.phase == .signedIn)
    }

    @Test func theFailureCanBeCleared() async {
        let model = await login()
        model.name = "Neha"
        await backend.setSignInError(.server(status: 500))
        await model.submit()

        model.clearFailure()
        #expect(model.phase == .typing)
    }

    @Test func aSecondTapWhileSavingDoesNothing() async {
        let auth = HeldAuth()
        let model = LoginModel(auth: auth, profile: FakeProfileService(), network: network)
        model.userChanged(to: nil)
        model.chooseGuest()
        model.name = "Neha"

        let first = Task { await model.submit() }
        while auth.signIns == 0 { await Task.yield() }
        #expect(model.phase == .saving)
        #expect(!model.canContinue)

        await model.submit()
        #expect(auth.signIns == 1)

        auth.finish()
        await first.value
        #expect(model.phase == .signedIn)
    }

    @Test func namesStopAtWhatTheDatabaseKeeps() async {
        let model = await login()
        model.name = String(repeating: "a", count: 45)
        model.limitName()
        #expect(model.name.count == LoginModel.nameLimit)

        // "क्षि" looks like one letter but the database counts four. It is never cut in half.
        model.name = String(repeating: "क्षि", count: 11)
        model.limitName()
        #expect(model.name == String(repeating: "क्षि", count: 10))
    }
}

/// A guest login that doesn't finish until `finish()`.
private final class HeldAuth: AuthService {
    private(set) var signIns = 0
    private var held: CheckedContinuation<Void, Never>?

    func currentUserID() async -> UUID? { nil }

    func userChanges() async -> AsyncStream<UUID?> {
        AsyncStream { $0.finish() }
    }

    func signInAsGuest(name: String) async throws -> UUID {
        signIns += 1
        await withCheckedContinuation { held = $0 }
        return UUID()
    }

    func signInWithApple(_ credential: AppleCredential) async throws -> UUID { UUID() }
    func linkApple(_ credential: AppleCredential) async throws {}
    func signInKind() async -> SignInKind? { nil }
    func signOut() async throws {}
    func deleteAccount(appleCode: String?) async throws {}

    func finish() {
        held?.resume()
        held = nil
    }
}

private nonisolated struct NoReply: CheckedReply {
    func check() throws {}
}

/// Signs a guest in, then acts as if their session has ended: a function answers 401,
/// and a token refresh is refused.
private nonisolated final class EndedSessionServer: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let status: Int
        let body: String
        if url.path().hasSuffix("/signup") {
            (status, body) = (200, Self.session)
        } else if url.path().hasSuffix("/limit") {
            (status, body) = (429, #"{"error":"user_limit"}"#)
        } else if url.path().hasSuffix("/token") {
            (status, body) = (400, #"{"error_code":"refresh_token_not_found","msg":"Invalid Refresh Token"}"#)
        } else {
            (status, body) = (401, #"{"error":"not_signed_in"}"#)
        }
        guard let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"]
        ) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static let session = """
    {"access_token":"a","token_type":"bearer","expires_in":3600,"expires_at":4102444800,"refresh_token":"r",
     "user":{"id":"11111111-1111-1111-1111-111111111111","aud":"authenticated","app_metadata":{},
     "user_metadata":{},"created_at":"2026-12-25T00:00:00Z","updated_at":"2026-12-25T00:00:00Z"}}
    """
}

/// Off unless asked for. It reads this phone's own profile from our live server,
/// which costs no Sarvam credits. A simulator that already has a guest reuses it,
/// else it signs in as a new one.
///
///     TEST_RUNNER_KITTY_LIVE_LOGIN=1 xcodebuild test … -only-testing:KittyReadsTests/LiveLoginTests
@MainActor
struct LiveLoginTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["KITTY_LIVE_LOGIN"] != nil))
    func theGuestReadsItsOwnProfile() async throws {
        let backend = SupabaseBackend.app
        if await backend.currentUserID() == nil {
            _ = try await backend.signInAsGuest(name: "Test run")
            print("LIVE signed in as a new guest")
        }
        let id = try #require(await backend.currentUserID())

        let profile: Profile = try await backend.client
            .from("profiles")
            .select("name")
            .eq("id", value: id)
            .single()
            .execute()
            .value

        print("LIVE profile name: \(profile.name)")
        #expect(!profile.name.isEmpty)
    }
}

private nonisolated struct Profile: Decodable, Sendable {
    let name: String
}
