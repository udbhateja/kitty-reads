import Foundation
import Observation

/// What Settings shows (DESIGN.md, section 5, "Settings"): my name, my membership,
/// "Become a member" and "Restore".
@MainActor
@Observable
final class SettingsModel {
    /// The note strip under the header. Only one shows at a time.
    enum Note: Equatable {
        /// "No internet. You need it to change your name or to restore."
        case offline
        /// "No membership found for this Apple Account."
        case nothingToRestore
        /// "That didn't go through. You can try again." Goes when Restore is tapped.
        case restoreFailed
        /// "That didn't work." with "Try again": the new name didn't save.
        case nameNotSaved
        /// "That didn't work." with "Try again": the name didn't load.
        case nameNotLoaded
    }

    /// The name my club sees. Nil until it is known.
    private(set) var name: String?
    /// The words in the name bar while the name is being changed.
    var draft = ""
    /// The name bar is open.
    private(set) var isEditing = false
    private(set) var isSaving = false
    private(set) var isRestoring = false
    /// When Annual renews or ends.
    private(set) var renewal: Renewal?
    /// Set when Restore found a membership, so VoiceOver can read it.
    private(set) var restoredPlan: MemberPlan?
    /// The paywall, while it is open.
    var paywall: PaywallModel?

    let membership: Membership
    private let profile: any ProfileService
    private let network: any NetworkStatus
    private let defaults: UserDefaults
    private var problem: Note?

    /// The last name from the server, so Settings shows it with no internet too.
    static let nameKey = "settingsGuestName"

    init(
        membership: Membership,
        profile: any ProfileService,
        network: any NetworkStatus,
        defaults: UserDefaults = .standard
    ) {
        self.membership = membership
        self.profile = profile
        self.network = network
        self.defaults = defaults
        name = defaults.string(forKey: Self.nameKey)
    }

    // MARK: What shows

    var isOffline: Bool { !network.isOnline }

    var note: Note? {
        isOffline ? .offline : problem
    }

    var plan: MemberPlan? { membership.plan }

    /// "Free", "Annual Member" or "Lifetime Member".
    var planName: String { plan?.name ?? SettingsWords.free }

    /// The line under the membership: "Renews on 25 Dec 2027", "Ends on 25 Dec 2027"
    /// or "Paid once". Nil for Free, and while Apple hasn't said the date.
    func term(locale: Locale = .current) -> String? {
        switch plan {
        case nil:
            return nil
        case .lifetime:
            return SettingsWords.paidOnce
        case .annual:
            guard let renewal else { return nil }
            return SettingsWords.term(renewal, locale: locale)
        }
    }

    var canChange: Bool { !isOffline && !isEditing && !isRestoring }

    /// "Manage" shows only for Annual: Apple's own screen can cancel it.
    var showsManage: Bool { plan == .annual }
    var canManage: Bool { !isRestoring }

    /// "Become a member" shows only for Free.
    var showsJoin: Bool { plan == nil }
    /// With no internet it still opens the paywall, which says so itself.
    var canJoin: Bool { !isRestoring }

    var canRestore: Bool { !isOffline && !isRestoring && !isSaving }

    /// "Save" needs a name that isn't only spaces, and internet.
    var canSave: Bool { !GuestName.trimmed(draft).isEmpty && !isOffline && !isSaving }

    // MARK: Taps

    /// When Settings opens and on "Try again". Shows the saved name first.
    func loadName() async {
        if problem == .nameNotLoaded { problem = nil }
        guard !isOffline else { return }
        do {
            let loaded = try await profile.myName()
            name = loaded
            defaults.set(loaded, forKey: Self.nameKey)
        } catch is CancellationError {
            // Settings closed.
        } catch {
            // With a saved name the screen still works, so say nothing.
            if name == nil { problem = .nameNotLoaded }
        }
    }

    /// When Settings opens, when the plan changes and after Apple's own screen closes.
    func loadRenewal() async {
        renewal = plan == .annual ? await membership.store.annualRenewal() : nil
    }

    /// "Change": the name bar shows with the name in it.
    func startChange() {
        guard canChange else { return }
        draft = name ?? ""
        clearProblem()
        isEditing = true
    }

    /// "Cancel": the old name stays.
    func cancelChange() {
        guard !isSaving else { return }
        isEditing = false
        if problem == .nameNotSaved { problem = nil }
    }

    /// Cuts the draft to what the database keeps. The view calls it after each change.
    func limitDraft() {
        let cut = GuestName.cut(draft)
        if cut != draft { draft = cut }
    }

    /// "Save", the keyboard's Done key and "Try again".
    func save() async {
        guard isEditing, canSave else { return }
        if problem == .nameNotSaved { problem = nil }
        isSaving = true
        defer { isSaving = false }
        do {
            let saved = try await profile.changeName(to: draft)
            name = saved
            defaults.set(saved, forKey: Self.nameKey)
            isEditing = false
        } catch is CancellationError {
            // Settings closed. The name on the server may or may not have changed.
        } catch {
            // The field keeps what was typed.
            problem = .nameNotSaved
        }
    }

    /// "Restore". If Apple finds a membership, Settings changes to it. No Thank you.
    func restore() async {
        guard canRestore else { return }
        isEditing = false
        clearProblem()
        restoredPlan = nil
        isRestoring = true
        defer { isRestoring = false }
        do {
            if let found = try await membership.store.restore() {
                membership.bought(found)
                restoredPlan = found
                await loadRenewal()
            } else {
                problem = .nothingToRestore
            }
        } catch MembershipError.cancelled {
            // Apple's sign-in was closed: nothing to show.
        } catch {
            problem = .restoreFailed
        }
    }

    /// "Become a member".
    func openPaywall() {
        guard showsJoin, canJoin else { return }
        clearProblem()
        paywall = PaywallModel(reason: .settings, membership: membership, network: network)
    }

    /// "Not now", or Thank you's "Back to Settings".
    func closePaywall() {
        paywall = nil
    }

    private func clearProblem() {
        if problem != .nameNotLoaded { problem = nil }
    }
}

/// The words on Settings (DESIGN.md, section 5, "Settings").
nonisolated enum SettingsWords {
    static let title = "Settings"
    static let yourName = "Your name"
    static let clubSeesName = "Your club sees this name."
    static let change = "Change"
    static let changeSpoken = "Change your name"
    static let cancel = "Cancel"
    static let cancelSpoken = "Cancel, and keep your name"
    static let save = "Save"
    static let saving = "Saving…"
    static let membership = "Membership"
    static let free = "Free"
    static let paidOnce = "Paid once"
    static let manage = "Manage"
    static let manageSpoken = "Manage your membership with Apple"
    static let offline = "No internet. You need it to change your name or to restore."
    static let didntWork = "That didn’t work."
    static let tryAgain = "Try again"
    static let loadingName = "Loading your name"

    /// "Renews on 25 Dec 2027" or "Ends on 25 Dec 2027".
    static func term(_ renewal: Renewal, locale: Locale) -> String {
        let date = renewal.date.formatted(.dateTime.day().month(.abbreviated).year().locale(locale))
        return renewal.willRenew ? "Renews on \(date)" : "Ends on \(date)"
    }

    /// "Version 1.0", from the app's own settings.
    static var version: String {
        let number = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return "Version \(number ?? "1.0")"
    }
}
