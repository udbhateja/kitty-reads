import Foundation
import Observation

/// What the paywall shows (DESIGN.md, section 5, "Paywall"). One model each time it opens,
/// so "Waiting for approval" lasts only until the reader leaves.
@MainActor
@Observable
final class PaywallModel: Identifiable {
    /// Why the paywall opened.
    enum Reason: Equatable {
        /// "Download" on a 4th book. Thank you goes back to it.
        case book(title: String)
        /// "Add my own EPUB or PDF" with 3 books that count. Thank you goes back to Find a book.
        case ownBook
        /// "Become a member" in Settings. Thank you goes back to Settings.
        case settings
    }

    enum Prices: Equatable {
        case loading
        case loaded(PlanPrices)
        /// "Prices didn't load." with "Try again".
        case failed
    }

    enum Busy: Equatable {
        /// Apple's sheet is up.
        case buying
        case restoring
    }

    /// A problem from the last tap. The strip goes when the reader taps it or tries again.
    enum Problem: Equatable {
        /// "That didn't go through. You can try again."
        case didntGoThrough
        /// "No membership found for this Apple Account."
        case nothingToRestore
    }

    /// The note strip under the header. Only one shows at a time.
    enum Note: Equatable {
        case offline
        case didntGoThrough
        case nothingToRestore
        case waiting
        case noPrices
    }

    let reason: Reason
    let membership: Membership
    /// One card is always picked. It starts on Annual Member.
    var picked: MemberPlan = .annual
    private(set) var prices: Prices = .loading
    private(set) var busy: Busy?
    private(set) var problem: Problem?
    /// Ask to Buy. "Become a member" stays off until the paywall closes.
    private(set) var isWaitingForApproval = false
    /// Set when a purchase or restore went through. Thank you shows.
    private(set) var boughtPlan: MemberPlan?

    private let network: any NetworkStatus

    init(reason: Reason, membership: Membership, network: any NetworkStatus) {
        self.reason = reason
        self.membership = membership
        self.network = network
    }

    // MARK: What shows

    var isOffline: Bool { !network.isOnline }

    var note: Note? {
        if isOffline { return .offline }
        switch problem {
        case .didntGoThrough: return .didntGoThrough
        case .nothingToRestore: return .nothingToRestore
        case nil: break
        }
        if isWaitingForApproval { return .waiting }
        if prices == .failed { return .noPrices }
        return nil
    }

    /// Thank you shows for this plan. A parent saying yes while the paywall is
    /// still open counts too.
    var thanks: MemberPlan? {
        boughtPlan ?? (isWaitingForApproval ? membership.plan : nil)
    }

    /// "Or remove a book on Home to make room." Not with "Prices didn't load",
    /// because that strip has a button and there is no space for both.
    var showsRoomLine: Bool {
        switch reason {
        case .book, .ownBook: note != .noPrices
        case .settings: false
        }
    }

    /// The card shows a price, or the loading shape, and "a year" or "paid once".
    var showsPrices: Bool { !isOffline && prices != .failed }

    /// nil while the prices load: the card shows a still `track` shape.
    func price(of plan: MemberPlan) -> String? {
        guard case .loaded(let prices) = prices else { return nil }
        return prices[plan]
    }

    var canPick: Bool { busy == nil && !isWaitingForApproval }

    var isBuying: Bool { busy == .buying }

    /// "Become a member" works. While buying it shows "Waiting for Apple…" instead.
    var canBuy: Bool {
        guard case .loaded = prices else { return false }
        return busy == nil && !isOffline && !isWaitingForApproval
    }

    var isRestoring: Bool { busy == .restoring }

    var canRestore: Bool { busy == nil && !isOffline }

    var canLeave: Bool { busy == nil }

    /// The words on Thank you's only button.
    var backTitle: String {
        switch reason {
        case .book(let title): "Back to \(title)"
        case .ownBook: MembershipWords.backToFindABook
        case .settings: MembershipWords.backToSettings
        }
    }

    // MARK: Taps

    /// When the paywall opens, on "Try again", and when the internet comes back.
    func loadPrices() async {
        if case .loaded = prices { return }
        guard !isOffline else { return }
        prices = .loading
        do {
            let loaded = try await membership.store.prices()
            prices = .loaded(loaded)
        } catch is CancellationError {
            // The paywall closed.
        } catch {
            prices = .failed
        }
    }

    func pick(_ plan: MemberPlan) {
        guard canPick else { return }
        picked = plan
    }

    /// "Become a member": buys the picked card.
    func buy() async {
        guard canBuy else { return }
        problem = nil
        busy = .buying
        defer { busy = nil }
        do {
            switch try await membership.store.buy(picked) {
            case .bought(let plan):
                membership.bought(plan)
                boughtPlan = plan
            case .cancelled:
                // Apple's sheet was closed: back to the paywall with no error.
                break
            case .pending:
                isWaitingForApproval = true
                membership.waitForApproval()
            }
        } catch {
            problem = .didntGoThrough
        }
    }

    func restore() async {
        guard canRestore else { return }
        problem = nil
        busy = .restoring
        defer { busy = nil }
        do {
            if let plan = try await membership.store.restore() {
                membership.bought(plan)
                boughtPlan = plan
            } else {
                problem = .nothingToRestore
            }
        } catch MembershipError.cancelled {
            // Apple's sign-in was closed: nothing to show.
        } catch {
            problem = .didntGoThrough
        }
    }

    /// A tap on "That didn't go through." takes it away.
    func dismissProblem() {
        problem = nil
    }
}
