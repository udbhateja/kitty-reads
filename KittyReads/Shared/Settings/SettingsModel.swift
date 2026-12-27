import Foundation
import Observation

/// What Settings shows (DESIGN.md, section 5, "Settings"): my name, my membership,
/// "Become a member", "Restore", my account with "Continue with Apple" for a guest (ticket 11.7), "Sign out"
/// and "Delete my account" (ticket 11.8).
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
        /// "That didn't work." with "Try again": the phone is still signed in.
        case signOutFailed
        /// "That didn't work.": Apple sign-in didn't link, or the switch didn't happen.
        case appleFailed
        /// "That didn't work." with "Try again": the account wasn't deleted.
        case deleteFailed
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
    /// The sign-out message is open.
    private(set) var asksToSignOut = false
    private(set) var isSigningOut = false
    /// Guest or Apple. Nil until it is known.
    private(set) var signInKind: SignInKind?
    /// Apple said yes, and the server is linking, or switching.
    private(set) var isLinking = false
    /// The switch message is open: this Apple Account already has its own user.
    var asksToSwitch: Bool { pendingSwitch != nil }
    private var pendingSwitch: AppleCredential?
    /// The delete message is open.
    private(set) var asksToDelete = false
    private(set) var isDeleting = false

    let membership: Membership
    private let profile: any ProfileService
    private let network: any NetworkStatus
    private let defaults: UserDefaults
    private let signOut: SignOut
    private let deleteAccount: DeleteAccount
    private var problem: Note?

    /// The last name from the server, so Settings shows it with no internet too.
    static let nameKey = "settingsGuestName"

    init(
        membership: Membership,
        profile: any ProfileService,
        network: any NetworkStatus,
        signOut: SignOut,
        apple: any AppleConfirming = AppleConfirmSheet(),
        defaults: UserDefaults = .standard
    ) {
        self.membership = membership
        self.profile = profile
        self.network = network
        self.signOut = signOut
        deleteAccount = DeleteAccount(signOut: signOut, apple: apple)
        self.defaults = defaults
        name = defaults.string(forKey: Self.nameKey)
    }

    // MARK: What shows

    var isOffline: Bool { !network.isOnline }

    var note: Note? {
        isOffline ? .offline : problem
    }

    var isGuest: Bool { signInKind == .guest }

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

    var canChange: Bool { !isOffline && !isEditing && !isRestoring && !isLinking && !isDeleting }

    /// "Manage" shows only for Annual: Apple's own screen can cancel it.
    var showsManage: Bool { plan == .annual }
    var canManage: Bool { !isRestoring }

    /// "Become a member" shows only for Free.
    var showsJoin: Bool { plan == nil }
    /// With no internet it still opens the paywall, which says so itself.
    var canJoin: Bool { !isRestoring }

    var canRestore: Bool { !isOffline && !isRestoring && !isSaving && !isSigningOut && !isLinking && !isDeleting }

    /// Works with no internet too: then it signs out on the phone only.
    var canSignOut: Bool { !isRestoring && !isSaving && !isSigningOut && !isLinking && !isDeleting }

    /// Apple's button, for a guest: needs internet and nothing else going on.
    var canLinkApple: Bool {
        isGuest && !isOffline && !isRestoring && !isSaving && !isSigningOut && !isLinking && !isDeleting
    }

    /// "Delete my account": needs internet, a known account, and nothing else going on.
    var canDelete: Bool {
        signInKind != nil && !isOffline && !isRestoring && !isSaving && !isSigningOut && !isLinking && !isDeleting
    }

    /// The delete message's words, with my name as the club will show it. An Apple user also hears about Apple.
    var deleteText: String {
        let text = SettingsWords.deleteText(name: name ?? GuestName.serverDefault)
        return signInKind == .apple ? text + " " + SettingsWords.deleteTextApple : text
    }

    /// The sign-out message's words: a guest can't sign back in, an Apple user can.
    var signOutText: String {
        signInKind == .apple ? SettingsWords.signOutTextApple : SettingsWords.signOutTextGuest
    }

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

    /// When Settings opens: guest or Apple.
    func loadSignInKind() async {
        signInKind = await signOut.auth.signInKind()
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

    /// "Sign out": the sign-out message opens.
    func askToSignOut() {
        guard canSignOut else { return }
        isEditing = false
        clearProblem()
        asksToSignOut = true
    }

    /// "Cancel", or a tap outside the message. Nothing changes.
    func cancelSignOut() {
        asksToSignOut = false
    }

    /// The message's "Sign out", and "Try again" after it didn't work.
    /// Signs out, then clears the clubs, AI member chats and recordings on the phone. Login then shows by itself.
    func confirmSignOut() async {
        asksToSignOut = false
        guard canSignOut else { return }
        if problem == .signOutFailed { problem = nil }
        isSigningOut = true
        defer { isSigningOut = false }
        if await !signOut.run() {
            problem = .signOutFailed
        }
    }

    /// "Delete my account": the delete message opens.
    func askToDelete() {
        guard canDelete else { return }
        isEditing = false
        clearProblem()
        asksToDelete = true
    }

    /// "Cancel", or a tap outside the message. Nothing changes.
    func cancelDelete() {
        asksToDelete = false
    }

    /// The message's "Delete my account", and "Try again" after it didn't work.
    /// An Apple user confirms with Apple first. Then the server deletes the account,
    /// the phone is cleared as Sign out does, and Login shows by itself.
    func confirmDelete() async {
        asksToDelete = false
        guard canDelete, let kind = signInKind else { return }
        if problem == .deleteFailed { problem = nil }
        isDeleting = true
        defer { isDeleting = false }
        if await deleteAccount.run(kind: kind) == .failed {
            problem = .deleteFailed
        }
    }

    /// A guest's "Continue with Apple": Apple's sheet closed. Links Apple to this guest, so the name and clubs stay.
    /// If this Apple Account already has its own user, the switch message opens.
    func appleSheetEnded(_ result: AppleSheetResult) async {
        guard canLinkApple else { return }
        isEditing = false
        clearProblem()
        let credential: AppleCredential
        switch result {
        case .cancelled: return
        case .failed:
            problem = .appleFailed
            return
        case .credential(let given): credential = given
        }
        isLinking = true
        defer { isLinking = false }
        do {
            try await signOut.auth.linkApple(credential)
            signInKind = .apple
        } catch AppleSignInError.accountTaken {
            pendingSwitch = credential
        } catch is CancellationError {
            // Settings closed.
        } catch {
            problem = .appleFailed
        }
    }

    /// "Cancel", or a tap outside the switch message. The guest stays.
    func cancelSwitch() {
        pendingSwitch = nil
    }

    /// The switch message's "Switch": signs in to the Apple Account's own user. The guest is gone for good.
    func confirmSwitch() async {
        guard let credential = pendingSwitch else { return }
        pendingSwitch = nil
        isLinking = true
        defer { isLinking = false }
        do {
            try await signOut.switchToApple(credential)
        } catch {
            // Still the guest, with nothing deleted.
            problem = .appleFailed
            return
        }
        signInKind = .apple
        name = nil
        await loadName()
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
    static let signOut = "Sign out"
    static let signOutTitle = "Sign out?"
    static let signOutTextGuest = "You're a guest, so you can't sign back in. You'll lose access to your clubs, chats and recaps. You can rejoin a club with its invite code, as a new member."
    static let signOutTextApple = "Your clubs and club chats stay saved. Sign back in with Apple to see them again. Chats with AI members on this phone are deleted."
    static let account = "Account"
    static let guest = "Guest"
    static let signedInWithApple = "Signed in with Apple"
    static let appleKeepsClubs = "Sign in with Apple to keep your clubs on a new phone."
    static let signingIn = "Signing in…"
    static let switchTitle = "Switch accounts?"
    static let switchText = "This Apple Account already has its own clubs. You're a guest, so if you switch, you can't come back. You'll lose access to this guest's clubs, chats and recaps."
    static let switchButton = "Switch"
    static let deleteAccount = "Delete my account"
    static let deleting = "Deleting…"
    static let deleteTitle = "Delete my account?"
    static let deleteTextApple = "Apple will ask you to confirm. If you sign in again, you start a new, empty account."
    /// How a deleted friend's name shows in the club chat (Uday, 28 Dec): "Neha (Deleted)".
    static func deletedName(_ name: String) -> String { "\(name) (Deleted)" }

    /// Ticket 11.8, Uday 28 Dec.
    static func deleteText(name: String) -> String {
        "This deletes your account for good. Your messages stay in your clubs as “\(deletedName(name))”. A club where you're the only member is deleted. You can't undo this."
    }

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
