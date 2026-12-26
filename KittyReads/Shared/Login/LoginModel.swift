import Foundation
import Observation

/// What Login shows, and the guest login itself.
@MainActor
@Observable
final class LoginModel {
    enum Phase: Equatable {
        /// Reading the user saved on the phone.
        case checking
        /// No user yet. Login waits for a name.
        case typing
        /// "Saving…"
        case saving
        /// "That didn't work." with "Try again".
        case failed
        /// The phone has a user. The app shows.
        case signedIn
    }

    /// The database keeps at most this many characters of a name.
    static let nameLimit = GuestName.limit

    /// The words in the "Your name" field.
    var name = ""
    private(set) var phase: Phase = .checking

    private let auth: any AuthService
    private let network: any NetworkStatus

    init(auth: any AuthService, network: any NetworkStatus) {
        self.auth = auth
        self.network = network
    }

    var isOffline: Bool { !network.isOnline }
    var isSaving: Bool { phase == .saving }
    /// "Continue" needs a name, not only spaces, and internet.
    var canContinue: Bool { !trimmedName.isEmpty && !isOffline && !isSaving }

    /// Runs as long as the app. Shows Login when the phone has no user,
    /// and brings it back if the session ends.
    func followUser() async {
        for await user in await auth.userChanges() {
            userChanged(to: user)
        }
    }

    func userChanged(to user: UUID?) {
        if user != nil {
            phase = .signedIn
        } else if phase == .checking || phase == .signedIn {
            // Not while a name is being saved, or after it didn't work.
            // After a sign-out the field is empty, as on a fresh install.
            if phase == .signedIn { name = "" }
            phase = .typing
        }
    }

    /// "Continue", the keyboard's Continue key and "Try again".
    func submit() async {
        guard phase == .typing || phase == .failed, canContinue else { return }
        phase = .saving
        do {
            _ = try await auth.signInAsGuest(name: trimmedName)
            phase = .signedIn
        } catch {
            phase = .failed
        }
    }

    /// Cuts the name to what the database keeps. It counts code points, and a letter is never cut in half.
    /// The view calls it after each change. Cutting inside the field's own write leaves the old text on screen.
    func limitName() {
        let cut = GuestName.cut(name)
        if cut != name { name = cut }
    }

    /// Takes "That didn't work." away, for example when the internet drops or comes back.
    func clearFailure() {
        if phase == .failed { phase = .typing }
    }

    private var trimmedName: String {
        GuestName.trimmed(name)
    }
}
