import Foundation
import StoreKit
import StoreKitTest
import Testing
@testable import KittyReads

/// The real StoreKit code, against `Config/KittyReads.storekit`. Nothing is paid.
///
/// One test with one test session: separate sessions step on each other, and an
/// expired subscription doesn't reliably leave the session's entitlements, so that
/// part is only checked with the fake store. Purchases go through the session, because Apple's purchase sheet can't be tapped
/// in a unit test, and Restore waits for Apple's sign-in. Try "Become a member" and
/// "Restore" in Xcode, with the scheme's StoreKit file.
@Suite(.timeLimit(.minutes(1)))
struct StoreKitMembershipTests {
    @Test func pricesAndPurchases() async throws {
        let file = URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "Config/KittyReads.storekit")
        let session = try SKTestSession(contentsOf: file)
        session.disableDialogs = true
        session.resetToDefaultState()
        session.clearTransactions()
        let store = StoreKitMembershipStore()

        // The product IDs in the code match the StoreKit file.
        let prices = try await store.prices()
        #expect(prices.count == 2)
        #expect(prices[.annual]?.contains("599") == true)
        #expect(prices[.lifetime]?.contains("799") == true)

        #expect(try await plan(of: store, becomes: nil) == nil)

        try await session.buyProduct(identifier: MemberPlan.annual.productID)
        #expect(try await plan(of: store, becomes: .annual) == .annual)

        // Settings shows when Annual renews.
        let renewal = try await renewal(of: store)
        #expect(renewal?.willRenew == true)
        #expect((renewal?.date ?? .distantPast) > .now)

        // Someone with both is a Lifetime Member.
        try await session.buyProduct(identifier: MemberPlan.lifetime.productID)
        #expect(try await plan(of: store, becomes: .lifetime) == .lifetime)

        session.clearTransactions()
    }

    /// Waits up to 5 seconds for Apple's renewal date.
    private func renewal(of store: StoreKitMembershipStore) async throws -> Renewal? {
        var renewal = await store.annualRenewal()
        for _ in 0..<50 where renewal == nil {
            try await Task.sleep(for: .milliseconds(100))
            renewal = await store.annualRenewal()
        }
        return renewal
    }

    /// The test session takes a moment to show a change. Waits up to 5 seconds for it.
    private func plan(of store: StoreKitMembershipStore, becomes expected: MemberPlan?) async throws -> MemberPlan? {
        var plan = await store.currentPlan()
        for _ in 0..<50 where plan != expected {
            try await Task.sleep(for: .milliseconds(100))
            plan = await store.currentPlan()
        }
        return plan
    }
}
