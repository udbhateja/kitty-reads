import Foundation
import Observation

/// Is the reader a Member? Read from Apple on the phone when the app opens,
/// and kept up to date while it runs.
///
///   .task { await membership.watch() }
@MainActor
@Observable
final class Membership {
    /// nil is Free.
    private(set) var plan: MemberPlan?
    /// A parent said yes after the reader left the paywall. The app shows
    /// Thank you once, with "Go to my books" (design canvas "Kitty Reads: Paywall", Thanks-Later).
    var approvedLater: MemberPlan?
    /// While true, the open paywall shows Thank you itself when a parent says yes.
    var isPaywallOpen = false

    let store: any MembershipStore

    private(set) var hasChecked = false
    private let defaults: UserDefaults

    /// Set while an Ask to Buy waits for a parent. Kept on the phone, because Apple
    /// may only say yes the next time the app opens.
    static let waitingKey = "membershipWaitsForApproval"

    init(store: any MembershipStore, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
    }

    var isMember: Bool { plan != nil }

    /// Asks Apple once, then follows Apple's changes until the task is cancelled.
    func watch() async {
        await check()
        await store.followChanges { [weak self] plan in
            self?.update(plan)
        }
    }

    /// Asks Apple first if the app hasn't yet, so a Member never sees the paywall
    /// because the app had only just opened.
    func isMemberNow() async -> Bool {
        if !hasChecked { await check() }
        return isMember
    }

    func check() async {
        update(await store.currentPlan())
        hasChecked = true
    }

    /// A purchase or a restore on the paywall went through. The paywall shows Thank you itself.
    func bought(_ plan: MemberPlan) {
        defaults.removeObject(forKey: Self.waitingKey)
        self.plan = plan
        hasChecked = true
    }

    /// Ask to Buy: remember it, so Thank you can show when a parent says yes.
    func waitForApproval() {
        defaults.set(true, forKey: Self.waitingKey)
    }

    private func update(_ newPlan: MemberPlan?) {
        plan = newPlan
        guard let newPlan, defaults.bool(forKey: Self.waitingKey) else { return }
        defaults.removeObject(forKey: Self.waitingKey)
        if !isPaywallOpen { approvedLater = newPlan }
    }
}
