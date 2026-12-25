import Foundation

/// The two things a reader can buy (SPEC.md, "Membership"). Either one makes them a Member.
/// Everyone else is Free. Never Plus, Pro or Premium.
nonisolated enum MemberPlan: String, CaseIterable, Identifiable, Sendable {
    /// An auto-renewing subscription, ₹599 a year.
    case annual
    /// Paid once, ₹1,799.
    case lifetime

    var id: String { rawValue }

    /// The App Store product IDs. App Store Connect needs the same IDs before the app goes live.
    var productID: String {
        switch self {
        case .annual: "app.kittyreads.bookclub.member.annual"
        case .lifetime: "app.kittyreads.bookclub.member.lifetime"
        }
    }

    init?(productID: String) {
        guard let plan = Self.allCases.first(where: { $0.productID == productID }) else { return nil }
        self = plan
    }

    /// "Annual Member".
    var name: String {
        switch self {
        case .annual: "Annual Member"
        case .lifetime: "Lifetime Member"
        }
    }

    /// Under the price on the card.
    var per: String {
        switch self {
        case .annual: "a year"
        case .lifetime: "paid once"
        }
    }
}

/// Prices as Apple writes them for this Apple Account, such as "₹599.00".
typealias PlanPrices = [MemberPlan: String]

/// How a tap on "Become a member" ended.
nonisolated enum PurchaseResult: Equatable, Sendable {
    case bought(MemberPlan)
    /// The reader closed Apple's sheet. Back to the paywall, with no error.
    case cancelled
    /// Ask to Buy: a parent has to say yes first.
    case pending
}

/// When Annual ends or renews. Settings shows it under "Annual Member".
nonisolated struct Renewal: Equatable, Sendable {
    /// The end of the year that is paid for.
    let date: Date
    /// False when the reader cancelled: Annual ends on `date`.
    let willRenew: Bool
}

nonisolated enum MembershipError: Error, Equatable {
    /// The reader closed Apple's sign-in during Restore. Show nothing.
    case cancelled
    /// Apple's signature on a purchase didn't check out.
    case notVerified
}

/// Apple's store, behind a protocol so tests and previews can use a fake.
protocol MembershipStore: AnyObject {
    /// Both prices. Throws when either is missing.
    func prices() async throws -> PlanPrices

    /// Shows Apple's sheet for the plan.
    func buy(_ plan: MemberPlan) async throws -> PurchaseResult

    /// Asks Apple for this Apple Account's purchases again.
    /// - Returns: the plan found, or nil when there is none.
    /// - Throws: `MembershipError.cancelled` when the reader closes Apple's sign-in.
    func restore() async throws -> MemberPlan?

    /// The plan this Apple Account has now, or nil for Free. Works with no internet.
    func currentPlan() async -> MemberPlan?

    /// Runs until the task is cancelled. Calls `onChange` with the plan each time Apple
    /// says something changed: a parent said yes, a renewal, a refund, a purchase on another phone.
    func followChanges(_ onChange: @escaping (MemberPlan?) -> Void) async

    /// When Annual renews or ends, from Apple. Nil when the reader has no Annual,
    /// or Apple can't say.
    func annualRenewal() async -> Renewal?
}
