import Foundation
import OSLog
import StoreKit

/// Apple's store, with StoreKit 2.
///
/// Run from Xcode, the scheme uses `Config/KittyReads.storekit`, so every purchase is a test
/// and nothing is paid. The membership is checked on the phone only for now (ticket 11.6
/// adds the server check).
final class StoreKitMembershipStore: MembershipStore {
    /// Kept from `prices()`, so "Become a member" doesn't ask Apple for the product again.
    private var products: [MemberPlan: Product] = [:]

    private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Membership")

    func prices() async throws -> PlanPrices {
        let found: [Product]
        do {
            found = try await Product.products(for: MemberPlan.allCases.map(\.productID))
        } catch {
            throw Self.appError(error)
        }
        for product in found {
            if let plan = MemberPlan(productID: product.id) { products[plan] = product }
        }
        var prices: PlanPrices = [:]
        for (plan, product) in products { prices[plan] = product.displayPrice }
        guard prices.count == MemberPlan.allCases.count else {
            Self.log.error("Apple sent \(found.count) of \(MemberPlan.allCases.count) products")
            throw AppError.badReply
        }
        return prices
    }

    func buy(_ plan: MemberPlan) async throws -> PurchaseResult {
        let product = try await product(for: plan)
        let result: Product.PurchaseResult
        do {
            result = try await product.purchase()
        } catch {
            throw Self.appError(error)
        }
        switch result {
        case .success(let verification):
            let transaction = try Self.checked(verification)
            await transaction.finish()
            return .bought(plan)
        case .userCancelled:
            return .cancelled
        case .pending:
            return .pending
        @unknown default:
            Self.log.error("Unknown purchase result for \(plan.productID, privacy: .public)")
            return .cancelled
        }
    }

    func restore() async throws -> MemberPlan? {
        do {
            try await AppStore.sync()
        } catch StoreKitError.userCancelled {
            throw MembershipError.cancelled
        } catch {
            throw Self.appError(error)
        }
        return await currentPlan()
    }

    func currentPlan() async -> MemberPlan? {
        var plans: Set<MemberPlan> = []
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else {
                Self.log.error("An entitlement didn't verify")
                continue
            }
            if transaction.revocationDate == nil, let plan = MemberPlan(productID: transaction.productID) {
                plans.insert(plan)
            }
        }
        // Someone with both is a Lifetime Member: that one never ends.
        return plans.contains(.lifetime) ? .lifetime : plans.first
    }

    func followChanges(_ onChange: @escaping (MemberPlan?) -> Void) async {
        for await result in Transaction.updates {
            if case .verified(let transaction) = result {
                await transaction.finish()
            } else {
                Self.log.error("An update didn't verify")
            }
            onChange(await currentPlan())
        }
    }

    func annualRenewal() async -> Renewal? {
        let statuses: [Product.SubscriptionInfo.Status]
        do {
            statuses = try await product(for: .annual).subscription?.status ?? []
        } catch {
            Self.log.error("No renewal date: \(error)")
            return nil
        }
        let active: [Product.SubscriptionInfo.RenewalState] = [.subscribed, .inGracePeriod, .inBillingRetryPeriod]
        for status in statuses where active.contains(status.state) {
            guard case .verified(let transaction) = status.transaction,
                  transaction.productID == MemberPlan.annual.productID,
                  transaction.revocationDate == nil,
                  let date = transaction.expirationDate,
                  case .verified(let info) = status.renewalInfo
            else { continue }
            return Renewal(date: date, willRenew: info.willAutoRenew)
        }
        return nil
    }

    // MARK: Helpers

    private func product(for plan: MemberPlan) async throws -> Product {
        if let product = products[plan] { return product }
        _ = try await prices()
        guard let product = products[plan] else { throw AppError.badReply }
        return product
    }

    private static func checked(_ verification: VerificationResult<Transaction>) throws -> Transaction {
        switch verification {
        case .verified(let transaction):
            return transaction
        case .unverified(_, let error):
            log.error("A purchase didn't verify: \(error)")
            throw MembershipError.notVerified
        }
    }

    private static func appError(_ error: Error) -> Error {
        if let error = error as? StoreKitError, case .networkError = error {
            return AppError.noInternet
        }
        log.error("StoreKit: \(error)")
        return error
    }
}
