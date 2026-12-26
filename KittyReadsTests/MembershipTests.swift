import Foundation
import Testing
@testable import KittyReads

// MARK: - The Free shelf rule

struct ShelfRuleTests {
    private let three: Set<String> = ["gutenberg-2852", "gutenberg-1661", "gutenberg-244"]

    @Test func aFourthBookNeedsAMembership() {
        #expect(ShelfRule.isFull(adding: "gutenberg-139", onShelf: three, clubBooks: []))
    }

    @Test func aThirdBookStillFits() {
        let two: Set<String> = ["gutenberg-2852", "gutenberg-1661"]
        #expect(!ShelfRule.isFull(adding: "gutenberg-139", onShelf: two, clubBooks: []))
    }

    @Test func aClubsBookDoesNotCount() {
        #expect(ShelfRule.countedBooks(onShelf: three, clubBooks: ["gutenberg-2852"]) == 2)
        #expect(!ShelfRule.isFull(adding: "gutenberg-139", onShelf: three, clubBooks: ["gutenberg-2852"]))
    }

    @Test func aClubsBookAlwaysFits() {
        #expect(!ShelfRule.isFull(adding: "gutenberg-1342", onShelf: three, clubBooks: ["gutenberg-1342"]))
    }

    @Test func aBookAlreadyOnTheShelfIsNeverBlocked() {
        #expect(!ShelfRule.isFull(adding: "gutenberg-244", onShelf: three, clubBooks: []))
    }

    @Test func ownFilesCountToo() {
        let withOwn: Set<String> = ["gutenberg-2852", "gutenberg-1661", "my-notes"]
        #expect(ShelfRule.isFull(adding: "gutenberg-139", onShelf: withOwn, clubBooks: []))
    }
}

// MARK: - The limit in the app

private final class IDShelf: BookShelf {
    var ids: [String]
    var fails = false

    init(_ ids: [String]) {
        self.ids = ids
    }

    func books() async throws -> [ShelfBook] {
        ids.map { ShelfBook(id: $0, title: $0, author: nil, file: URL(filePath: "/tmp/\($0).epub")) }
    }

    func remove(_ book: ShelfBook) async throws {
        ids.removeAll { $0 == book.id }
    }

    func bookIDs() async throws -> [String] {
        if fails { throw CocoaError(.fileReadNoPermission) }
        return ids
    }
}

private let threeBooks = ["gutenberg-2852", "gutenberg-1661", "gutenberg-244"]
private let lostWorld = GutenbergBook(id: 139, title: "The Lost World", author: "Arthur Conan Doyle")

private func defaults() -> UserDefaults {
    let name = "membership-tests-\(UUID().uuidString)"
    return UserDefaults(suiteName: name) ?? .standard
}

private func limit(
    shelf: IDShelf = IDShelf(threeBooks),
    store: FakeMembershipStore = FakeMembershipStore(),
    clubBooks: Set<String> = [],
    isOnline: Bool = true
) -> ShelfLimit {
    ShelfLimit(
        membership: Membership(store: store, defaults: defaults()),
        shelf: shelf,
        network: FakeNetworkStatus(isOnline: isOnline),
        clubBooks: { clubBooks }
    )
}

struct ShelfLimitTests {
    @Test func aFreeReaderWithThreeBooksIsStopped() async {
        #expect(await !limit().allowsAdding("gutenberg-139", coming: []))
    }

    @Test func aMemberIsNeverStopped() async {
        // Apple says Member, though the app hasn't asked yet.
        #expect(await limit(store: FakeMembershipStore(plan: .annual)).allowsAdding("gutenberg-139", coming: []))
    }

    @Test func removingABookFreesAPlace() async {
        let shelf = IDShelf(threeBooks)
        let limit = limit(shelf: shelf)
        #expect(await !limit.allowsAdding("gutenberg-139", coming: []))
        shelf.ids.removeLast()
        #expect(await limit.allowsAdding("gutenberg-139", coming: []))
    }

    @Test func booksDownloadingNowCount() async {
        let limit = limit(shelf: IDShelf(["gutenberg-2852", "gutenberg-1661"]))
        #expect(await limit.allowsAdding("gutenberg-139", coming: []))
        #expect(await !limit.allowsAdding("gutenberg-139", coming: ["gutenberg-244"]))
    }

    @Test func myClubsBookGoesThroughAtTheLimit() async {
        #expect(await limit(clubBooks: ["gutenberg-1342"]).allowsAdding("gutenberg-1342", coming: []))
    }

    @Test func aShelfThatCantBeReadNeverBlocks() async {
        let shelf = IDShelf(threeBooks)
        shelf.fails = true
        #expect(await limit(shelf: shelf).allowsAdding("gutenberg-139", coming: []))
    }
}

struct FindBookLimitTests {
    private func model(
        shelf: IDShelf = IDShelf(threeBooks),
        store: FakeMembershipStore = FakeMembershipStore()
    ) -> FindBookModel {
        FindBookModel(
            bookSearch: FakeBookSearch(),
            downloads: BookDownloads(downloader: FakeBookDownloader(steps: [0.5], delay: .seconds(3600))),
            limit: limit(shelf: shelf, store: store)
        )
    }

    @Test func aFourthBookOpensThePaywall() async {
        let model = model()
        await model.download(lostWorld)
        #expect(model.paywall != nil)
        #expect(model.paywall?.showsRoomLine == true)
        #expect(model.downloads.state(of: lostWorld) == .notOnPhone)
    }

    @Test func aThirdBookDownloads() async {
        let model = model(shelf: IDShelf(["gutenberg-2852", "gutenberg-1661"]))
        await model.download(lostWorld)
        #expect(model.paywall == nil)
        #expect(model.downloads.state(of: lostWorld) != .notOnPhone)
    }

    @Test func notNowDownloadsNothing() async {
        let model = model()
        await model.download(lostWorld)
        model.closePaywall()
        #expect(model.paywall == nil)
        #expect(model.downloads.state(of: lostWorld) == .notOnPhone)
    }

    @Test func afterBuyingTheWantedBookDownloads() async throws {
        let model = model()
        await model.download(lostWorld)
        let paywall = try #require(model.paywall)
        await paywall.loadPrices()
        await paywall.buy()
        #expect(paywall.thanks == .annual)
        #expect(paywall.backTitle == "Back to The Lost World")

        model.closePaywall()
        #expect(model.paywall == nil)
        #expect(model.downloads.state(of: lostWorld) != .notOnPhone)
    }

    @Test func theLimitIsGoneAfterBuying() async throws {
        let model = model()
        await model.download(lostWorld)
        let paywall = try #require(model.paywall)
        await paywall.loadPrices()
        await paywall.buy()
        model.closePaywall()

        let another = GutenbergBook(id: 1342, title: "Pride and Prejudice", author: "Jane Austen")
        await model.download(another)
        #expect(model.paywall == nil)
        #expect(model.downloads.state(of: another) != .notOnPhone)
    }
}

// MARK: - The paywall

struct PaywallModelTests {
    private func paywall(
        store: FakeMembershipStore = FakeMembershipStore(),
        network: FakeNetworkStatus = FakeNetworkStatus(),
        defaults: UserDefaults = defaults()
    ) -> PaywallModel {
        PaywallModel(reason: .book(title: "The Lost World"),
                     membership: Membership(store: store, defaults: defaults),
                     network: network)
    }

    @Test func annualIsPickedAndBuyWaitsForPrices() async {
        let paywall = paywall()
        #expect(paywall.picked == .annual)
        #expect(paywall.prices == .loading)
        #expect(paywall.showsPrices)
        #expect(paywall.price(of: .annual) == nil)
        #expect(!paywall.canBuy)
        #expect(paywall.canRestore)
        #expect(paywall.canLeave)

        await paywall.loadPrices()
        #expect(paywall.price(of: .annual) == "₹599.00")
        #expect(paywall.price(of: .lifetime) == "₹1,799.00")
        #expect(paywall.canBuy)
        #expect(paywall.note == nil)
        #expect(paywall.showsRoomLine)
    }

    @Test func buyingTheAnnualCard() async {
        let store = FakeMembershipStore()
        let paywall = paywall(store: store)
        await paywall.loadPrices()
        await paywall.buy()
        #expect(store.boughtPlans == [.annual])
        #expect(paywall.thanks == .annual)
        #expect(paywall.membership.isMember)
    }

    @Test func buyingThePickedCard() async {
        let store = FakeMembershipStore()
        let paywall = paywall(store: store)
        await paywall.loadPrices()
        paywall.pick(.lifetime)
        await paywall.buy()
        #expect(store.boughtPlans == [.lifetime])
        #expect(paywall.thanks == .lifetime)
    }

    @Test func closingApplesSheetShowsNoError() async {
        let paywall = paywall(store: FakeMembershipStore(buy: .success(.cancelled)))
        await paywall.loadPrices()
        paywall.pick(.lifetime)
        await paywall.buy()
        #expect(paywall.note == nil)
        #expect(paywall.thanks == nil)
        #expect(paywall.picked == .lifetime)
        #expect(paywall.canBuy)
    }

    @Test func aFailedPurchaseCanBeTriedAgain() async {
        let paywall = paywall(store: FakeMembershipStore(buy: .failure(.server(status: nil))))
        await paywall.loadPrices()
        await paywall.buy()
        #expect(paywall.note == .didntGoThrough)
        #expect(paywall.thanks == nil)
        #expect(!paywall.membership.isMember)
        #expect(paywall.canBuy)
        paywall.dismissProblem()
        #expect(paywall.note == nil)
    }

    @Test func askToBuyWaitsForAParent() async {
        let store = FakeMembershipStore(buy: .success(.pending))
        let paywall = paywall(store: store)
        await paywall.loadPrices()
        await paywall.buy()
        #expect(paywall.note == .waiting)
        #expect(!paywall.canBuy)
        #expect(!paywall.canPick)
        #expect(paywall.canRestore)
        #expect(paywall.canLeave)
        #expect(paywall.thanks == nil)
    }

    @Test func noInternet() async {
        let store = FakeMembershipStore()
        let network = FakeNetworkStatus(isOnline: false)
        let paywall = paywall(store: store, network: network)
        await paywall.loadPrices()
        #expect(store.priceLoads == 0)
        #expect(paywall.note == .offline)
        #expect(!paywall.showsPrices)
        #expect(!paywall.canBuy)
        #expect(!paywall.canRestore)
        #expect(paywall.canLeave)

        network.isOnline = true
        await paywall.loadPrices()
        #expect(paywall.note == nil)
        #expect(paywall.canBuy)
    }

    @Test func pricesThatDidntLoadCanBeTriedAgain() async {
        let store = FakeMembershipStore(prices: .failure(.badReply))
        let paywall = paywall(store: store)
        await paywall.loadPrices()
        #expect(paywall.note == .noPrices)
        #expect(!paywall.showsPrices)
        #expect(!paywall.showsRoomLine)
        #expect(!paywall.canBuy)
        #expect(paywall.canRestore)

        store.pricesResult = .success(FakeMembershipStore.samplePrices)
        await paywall.loadPrices()
        #expect(paywall.note == nil)
        #expect(paywall.showsRoomLine)
        #expect(paywall.canBuy)
    }

    @Test func restoreFindsAMembership() async {
        let paywall = paywall(store: FakeMembershipStore(restore: .success(.lifetime)))
        await paywall.restore()
        #expect(paywall.thanks == .lifetime)
        #expect(paywall.membership.plan == .lifetime)
    }

    @Test func restoreFindsNothing() async {
        let paywall = paywall()
        await paywall.restore()
        #expect(paywall.note == .nothingToRestore)
        #expect(paywall.thanks == nil)
    }

    @Test func restoreThatFailed() async {
        let paywall = paywall(store: FakeMembershipStore(restore: .failure(.notVerified)))
        await paywall.restore()
        #expect(paywall.note == .didntGoThrough)
    }

    @Test func closingApplesSignInDuringRestoreShowsNothing() async {
        let paywall = paywall(store: FakeMembershipStore(restore: .failure(.cancelled)))
        await paywall.restore()
        #expect(paywall.note == nil)
        #expect(paywall.thanks == nil)
    }

    @Test func aParentSaysYesWhileThePaywallIsOpen() async {
        let store = FakeMembershipStore(buy: .success(.pending))
        let paywall = paywall(store: store)
        paywall.membership.isPaywallOpen = true
        let watching = Task { await paywall.membership.watch() }
        defer { watching.cancel() }
        await paywall.loadPrices()
        await paywall.buy()
        #expect(paywall.thanks == nil)

        while !paywall.membership.hasChecked { await Task.yield() }
        await Task.yield()
        store.change(to: .annual)
        #expect(paywall.thanks == .annual)
        #expect(paywall.membership.approvedLater == nil)
    }
}

// MARK: - Membership

struct MembershipTests {
    @Test func readsApplesPlanWhenTheAppOpens() async {
        let membership = Membership(store: FakeMembershipStore(plan: .lifetime), defaults: defaults())
        #expect(!membership.isMember)
        await membership.check()
        #expect(membership.plan == .lifetime)
    }

    @Test func followsApplesChanges() async {
        let store = FakeMembershipStore()
        let membership = Membership(store: store, defaults: defaults())
        let watching = Task { await membership.watch() }
        defer { watching.cancel() }
        while !membership.hasChecked { await Task.yield() }
        await Task.yield()

        store.change(to: .annual)
        #expect(membership.plan == .annual)
        // The annual one ran out. Every book stays; only new ones stop.
        store.change(to: nil)
        #expect(!membership.isMember)
        #expect(membership.approvedLater == nil)
    }

    @Test func aParentSaidYesWhileTheAppWasClosed() async {
        let saved = defaults()
        let membership = Membership(store: FakeMembershipStore(plan: .annual), defaults: saved)
        membership.waitForApproval()
        await membership.check()
        #expect(membership.approvedLater == .annual)
        #expect(!saved.bool(forKey: Membership.waitingKey))
    }

    @Test func noThankYouWithoutAnAskToBuy() async {
        let membership = Membership(store: FakeMembershipStore(plan: .annual), defaults: defaults())
        await membership.check()
        #expect(membership.approvedLater == nil)
    }
}

/// Ticket 11.3.1: the paywall shows SPEC.md's whole table. Only the books row is enforced.
struct MemberTableRowsTests {
    @Test func allFiveRowsFromTheSpecInOrder() {
        #expect(MembershipWords.rows.map(\.name) == [
            "Books on your shelf", "Questions a day", "Talk and listen a day", "Clubs", "Meeting recaps",
        ])
        #expect(MembershipWords.rows.map(\.free) == ["3, plus your club’s book", "10", "3", "1", "None"])
        #expect(MembershipWords.rows.map(\.member) == ["No limit", "100", "30", "No limit", "1 a day"])
    }

    @Test func voiceOverReadsEachRowAsOneThing() {
        #expect(MembershipWords.rows.map(\.spoken) == [
            "Books on your shelf. Free, 3, plus your club’s book. Member, No limit.",
            "Questions a day. Free, 10. Member, 100.",
            "Talk and listen a day. Free, 3. Member, 30.",
            "Clubs. Free, 1. Member, No limit.",
            "Meeting recaps. Free, None. Member, 1 a day.",
        ])
    }
}
