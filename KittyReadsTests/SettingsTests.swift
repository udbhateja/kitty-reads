import Foundation
import Testing
@testable import KittyReads

@MainActor
struct SettingsModelTests {
    /// 25 Dec 2027 at noon, here.
    private let renewsDate = Calendar.current.date(from: DateComponents(year: 2027, month: 12, day: 25, hour: 12)) ?? .now
    private let india = Locale(identifier: "en_IN")

    // MARK: Name

    @Test func showsTheNameFromTheServerAndKeepsIt() async {
        let saved = defaults()
        let model = makeModel(profile: FakeProfileService(name: "Neha"), defaults: saved)
        #expect(model.name == nil)

        await model.loadName()

        #expect(model.name == "Neha")
        #expect(saved.string(forKey: SettingsModel.nameKey) == "Neha")
    }

    @Test func showsTheKeptNameWithNoInternet() async {
        let saved = defaults()
        saved.set("Neha", forKey: SettingsModel.nameKey)
        let profile = FakeProfileService(name: "Someone else")
        let model = makeModel(profile: profile, online: false, defaults: saved)

        await model.loadName()

        #expect(model.name == "Neha")
        #expect(await profile.nameLoads == 0)
        #expect(model.note == .offline)
    }

    @Test func aNameThatDidNotLoadCanBeTriedAgain() async {
        let profile = FakeProfileService(name: "Neha", error: .server(status: 500))
        let model = makeModel(profile: profile)

        await model.loadName()
        #expect(model.note == .nameNotLoaded)

        await profile.fail(with: nil)
        await model.loadName()
        #expect(model.note == nil)
        #expect(model.name == "Neha")
    }

    @Test func aKeptNameHidesALoadProblem() async {
        let saved = defaults()
        saved.set("Neha", forKey: SettingsModel.nameKey)
        let model = makeModel(profile: FakeProfileService(error: .server(status: 500)), defaults: saved)

        await model.loadName()

        #expect(model.name == "Neha")
        #expect(model.note == nil)
    }

    @Test func changeOpensTheNameBarWithTheName() async {
        let model = makeModel()
        await model.loadName()

        model.startChange()

        #expect(model.isEditing)
        #expect(model.draft == "Neha")
        #expect(!model.canChange)
    }

    @Test func cancelKeepsTheOldName() async {
        let profile = FakeProfileService(name: "Neha")
        let model = makeModel(profile: profile)
        await model.loadName()
        model.startChange()
        model.draft = "Neha K"

        model.cancelChange()

        #expect(!model.isEditing)
        #expect(model.name == "Neha")
        #expect(await profile.savedNames.isEmpty)
    }

    @Test func saveWritesTheNameWithoutEndSpaces() async {
        let saved = defaults()
        let profile = FakeProfileService(name: "Neha")
        let model = makeModel(profile: profile, defaults: saved)
        await model.loadName()
        model.startChange()
        model.draft = "  Neha Kapoor "

        await model.save()

        #expect(await profile.savedNames == ["Neha Kapoor"])
        #expect(model.name == "Neha Kapoor")
        #expect(!model.isEditing)
        #expect(saved.string(forKey: SettingsModel.nameKey) == "Neha Kapoor")
    }

    @Test func onlySpacesIsNoName() async {
        let profile = FakeProfileService()
        let model = makeModel(profile: profile)
        model.startChange()
        model.draft = "   "

        #expect(!model.canSave)
        await model.save()
        #expect(await profile.savedNames.isEmpty)
        #expect(model.isEditing)
    }

    @Test func aNameThatDidNotSaveKeepsWhatWasTyped() async {
        let profile = FakeProfileService(name: "Neha", error: .noInternet)
        let model = makeModel(profile: profile)
        model.startChange()
        model.draft = "Neha K"

        await model.save()

        #expect(model.note == .nameNotSaved)
        #expect(model.isEditing)
        #expect(model.draft == "Neha K")

        // "Try again"
        await profile.fail(with: nil)
        await model.save()
        #expect(model.note == nil)
        #expect(model.name == "Neha K")
        #expect(!model.isEditing)
    }

    @Test func theNameIsCutToWhatTheServerKeeps() {
        let model = makeModel()
        model.startChange()
        model.draft = String(repeating: "a", count: 45)

        model.limitDraft()

        #expect(model.draft.count == GuestName.limit)
    }

    // MARK: Membership

    @Test func freeShowsBecomeAMember() async {
        let model = makeModel()
        await model.membership.check()
        await model.loadRenewal()

        #expect(model.planName == "Free")
        #expect(model.term(locale: india) == nil)
        #expect(model.showsJoin)
        #expect(!model.showsManage)
    }

    @Test func annualShowsTheRenewalDateAndManage() async {
        let store = FakeMembershipStore(plan: .annual, renewal: Renewal(date: renewsDate, willRenew: true))
        let model = makeModel(store: store)
        await model.membership.check()
        await model.loadRenewal()

        #expect(model.planName == "Annual Member")
        #expect(model.term(locale: india) == "Renews on 25 Dec 2027")
        #expect(model.showsManage)
        #expect(!model.showsJoin)
    }

    @Test func cancelledAnnualShowsTheEndDate() async {
        let store = FakeMembershipStore(plan: .annual, renewal: Renewal(date: renewsDate, willRenew: false))
        let model = makeModel(store: store)
        await model.membership.check()
        await model.loadRenewal()

        #expect(model.term(locale: india) == "Ends on 25 Dec 2027")
    }

    @Test func lifetimeIsPaidOnceWithNoManage() async {
        let model = makeModel(store: FakeMembershipStore(plan: .lifetime))
        await model.membership.check()
        await model.loadRenewal()

        #expect(model.planName == "Lifetime Member")
        #expect(model.term(locale: india) == "Paid once")
        #expect(!model.showsManage)
        #expect(!model.showsJoin)
    }

    @Test func becomeAMemberOpensThePaywallForSettings() {
        let model = makeModel()

        model.openPaywall()

        #expect(model.paywall?.reason == .settings)
        #expect(model.paywall?.backTitle == "Back to Settings")
        #expect(model.paywall?.showsRoomLine == false)

        model.closePaywall()
        #expect(model.paywall == nil)
    }

    @Test func becomeAMemberWorksWithNoInternet() {
        let model = makeModel(online: false)

        model.openPaywall()

        #expect(model.paywall != nil)
    }

    // MARK: Restore

    @Test func restoreStaysOnSettingsWithTheNewMembership() async {
        let store = FakeMembershipStore(
            restore: .success(.annual),
            renewal: Renewal(date: renewsDate, willRenew: true)
        )
        let model = makeModel(store: store)

        await model.restore()

        #expect(model.plan == .annual)
        #expect(model.restoredPlan == .annual)
        #expect(model.paywall == nil)
        #expect(model.note == nil)
        #expect(!model.showsJoin)
        #expect(model.term(locale: india) == "Renews on 25 Dec 2027")
    }

    @Test func restoreThatFindsNothingSaysSo() async {
        let model = makeModel()

        await model.restore()

        #expect(model.note == .nothingToRestore)
        #expect(model.plan == nil)
    }

    @Test func restoreThatFailsCanBeTriedAgain() async {
        let store = FakeMembershipStore(restore: .failure(.notVerified))
        let model = makeModel(store: store)

        await model.restore()
        #expect(model.note == .restoreFailed)

        store.restoreResult = .success(.lifetime)
        await model.restore()
        #expect(model.note == nil)
        #expect(model.plan == .lifetime)
    }

    @Test func closingApplesSignInShowsNothing() async {
        let model = makeModel(store: FakeMembershipStore(restore: .failure(.cancelled)))

        await model.restore()

        #expect(model.note == nil)
        #expect(model.plan == nil)
    }

    @Test func whileRestoringTheOtherButtonsWait() async throws {
        let store = FakeMembershipStore(plan: .annual, restoreDelay: .milliseconds(300))
        let model = makeModel(store: store)
        await model.membership.check()

        let restoring = Task { await model.restore() }
        try await waitUntil { model.isRestoring }

        #expect(!model.canChange)
        #expect(!model.canManage)
        #expect(!model.canJoin)
        #expect(!model.canRestore)

        await restoring.value
        #expect(model.canChange)
        #expect(model.canManage)
    }

    @Test func noInternetTurnsOffChangeAndRestore() {
        let model = makeModel(online: false)

        #expect(model.note == .offline)
        #expect(!model.canChange)
        #expect(!model.canRestore)
        #expect(model.canJoin)
    }

    @Test func noInternetWhileChangingTurnsOffSave() async {
        let network = FakeNetworkStatus()
        let model = makeModel(network: network)
        model.startChange()
        model.draft = "Neha K"
        #expect(model.canSave)

        network.isOnline = false

        #expect(!model.canSave)
        #expect(model.note == .offline)
        #expect(model.draft == "Neha K")
    }

    // MARK: Helpers

    private func makeModel(
        store: FakeMembershipStore = FakeMembershipStore(),
        profile: FakeProfileService = FakeProfileService(),
        online: Bool = true,
        network: FakeNetworkStatus? = nil,
        defaults saved: UserDefaults? = nil
    ) -> SettingsModel {
        let saved = saved ?? defaults()
        let folder = URL.temporaryDirectory.appending(path: "Settings \(UUID().uuidString)", directoryHint: .isDirectory)
        let clubs = MyClubs(service: FakeClubService(myUserID: UUID()), cache: ClubCache(folder: folder.appending(path: "Clubs")))
        return SettingsModel(
            membership: Membership(store: store, defaults: defaults()),
            profile: profile,
            network: network ?? FakeNetworkStatus(isOnline: online),
            signOut: SignOut(auth: FakeBackend(), cleanup: SignOutCleanup(
                clubs: clubs, recaps: RecapStore(folder: folder.appending(path: "Recaps")),
                chats: ChatStore(folder: folder.appending(path: "Chats")), defaults: saved)),
            defaults: saved
        )
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(condition())
    }
}

struct GuestNameTests {
    @Test func cutKeepsWholeLetters() {
        // 41 code points. The last letter is two of them, so both go.
        let name = String(repeating: "न", count: 39) + "मि"
        #expect(GuestName.cut(name) == String(repeating: "न", count: 39))
        #expect(GuestName.cut("Neha") == "Neha")
    }

    @Test func trimmedDropsEndSpaces() {
        #expect(GuestName.trimmed("  Neha  ") == "Neha")
        #expect(GuestName.trimmed("   ").isEmpty)
    }
}

/// A fresh place to keep things, so tests don't share saved values.
private func defaults() -> UserDefaults {
    let name = "SettingsTests-\(UUID().uuidString)"
    return UserDefaults(suiteName: name) ?? .standard
}
