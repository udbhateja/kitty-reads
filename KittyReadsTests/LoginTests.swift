import Foundation
import Supabase
import Testing
@testable import KittyReads

@MainActor
struct LoginTests {
    private let backend = FakeBackend(signedIn: false)
    private let network = FakeNetworkStatus()

    /// Login, after it has found no user on the phone.
    private func login() async -> LoginModel {
        let model = LoginModel(auth: backend, network: network)
        await model.checkUser()
        return model
    }

    @Test func aPhoneWithAUserGoesStraightIn() async {
        let model = LoginModel(auth: FakeBackend(signedIn: true), network: network)
        await model.checkUser()
        #expect(model.phase == .signedIn)
    }

    @Test func aPhoneWithNoUserShowsLogin() async {
        let model = await login()
        #expect(model.phase == .typing)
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
        let model = LoginModel(auth: auth, network: network)
        await model.checkUser()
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

    func signInAsGuest(name: String) async throws -> UUID {
        signIns += 1
        await withCheckedContinuation { held = $0 }
        return UUID()
    }

    func signOut() async throws {}

    func finish() {
        held?.resume()
        held = nil
    }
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
