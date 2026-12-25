import Foundation

/// For previews, tests and the simulator demo. Never talks to Apple.
final class FakeMembershipStore: MembershipStore {
    var pricesResult: Result<PlanPrices, AppError>
    var buyResult: Result<PurchaseResult, AppError>
    /// What Restore finds. An error makes Restore fail.
    var restoreResult: Result<MemberPlan?, MembershipError>
    /// The plan Apple has now.
    var plan: MemberPlan?
    /// Waits this long before the prices come.
    var priceDelay: Duration

    private(set) var boughtPlans: [MemberPlan] = []
    private(set) var priceLoads = 0
    private var onChange: ((MemberPlan?) -> Void)?

    static let samplePrices: PlanPrices = [.annual: "₹599.00", .lifetime: "₹1,799.00"]

    init(
        prices: Result<PlanPrices, AppError> = .success(samplePrices),
        buy: Result<PurchaseResult, AppError>? = nil,
        restore: Result<MemberPlan?, MembershipError> = .success(nil),
        plan: MemberPlan? = nil,
        priceDelay: Duration = .zero
    ) {
        self.pricesResult = prices
        self.buyResult = buy ?? .success(.bought(.annual))
        self.restoreResult = restore
        self.plan = plan
        self.priceDelay = priceDelay
    }

    func prices() async throws -> PlanPrices {
        priceLoads += 1
        if priceDelay > .zero { try await Task.sleep(for: priceDelay) }
        return try pricesResult.get()
    }

    func buy(_ plan: MemberPlan) async throws -> PurchaseResult {
        let result = try buyResult.get()
        if case .bought = result {
            boughtPlans.append(plan)
            self.plan = plan
            return .bought(plan)
        }
        return result
    }

    func restore() async throws -> MemberPlan? {
        let found = try restoreResult.get()
        if let found { plan = found }
        return found
    }

    func currentPlan() async -> MemberPlan? {
        plan
    }

    func followChanges(_ onChange: @escaping (MemberPlan?) -> Void) async {
        // Kept only while this runs. Tests send changes with `change(to:)`.
        self.onChange = onChange
        defer { self.onChange = nil }
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(3600))
            } catch {
                return // Cancelled: stop following.
            }
        }
    }

    /// As if Apple said something changed, such as a parent saying yes.
    func change(to plan: MemberPlan?) {
        self.plan = plan
        onChange?(plan)
    }
}

#if DEBUG
/// For checking the paywall in the simulator. Run from Xcode, the real store with
/// `Config/KittyReads.storekit` is better; this needs no Xcode.
///
///   -membershipDemo buy        prices load and buying works
///   -membershipDemo fail       buying fails ("That didn't go through.")
///   -membershipDemo pending    Ask to Buy ("Waiting for approval.")
///   -membershipDemo noprices   the prices don't load
///   -membershipDemo slow       the prices take 4 seconds
///   -membershipDemo restore    Restore finds a Lifetime Member
///   -membershipDemo member     already an Annual Member
enum MembershipDemo {
    static var store: FakeMembershipStore? {
        switch UserDefaults.standard.string(forKey: "membershipDemo") {
        case "buy": FakeMembershipStore()
        case "fail": FakeMembershipStore(buy: .failure(.server(status: nil)))
        case "pending": FakeMembershipStore(buy: .success(.pending))
        case "noprices": FakeMembershipStore(prices: .failure(.badReply))
        case "slow": FakeMembershipStore(priceDelay: .seconds(4))
        case "restore": FakeMembershipStore(restore: .success(.lifetime))
        case "member": FakeMembershipStore(plan: .annual)
        default: nil
        }
    }
}
#endif

/// The membership the app uses.
enum AppMembership {
    static func make() -> Membership {
        #if DEBUG
        if let demo = MembershipDemo.store { return Membership(store: demo) }
        #endif
        return Membership(store: StoreKitMembershipStore())
    }
}
