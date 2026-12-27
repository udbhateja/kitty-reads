import Foundation
import Observation

/// What Login shows: "Continue with Apple" or "Continue as guest", then the name step (ticket 11.7).
@MainActor
@Observable
final class LoginModel {
    enum Phase: Equatable {
        /// Reading the user saved on the phone.
        case checking
        /// No user yet. "Continue with Apple" and "Continue as guest".
        case choosing
        /// Apple said yes. Our server signs in, then the name is checked.
        case signingInWithApple
        /// The name step waits for a name. `nameStep` says whose.
        case typing
        /// "Saving…"
        case saving
        /// "That didn't work." with "Try again".
        case failed
        /// The phone has a user. The app shows.
        case signedIn
    }

    /// Whose name the name step asks for.
    enum NameStep: Equatable {
        /// "Continue as guest". Back goes to the two choices.
        case guest
        /// A new Apple account that came with no name. It is already signed in, so there is no way back.
        case apple
    }

    /// The database keeps at most this many characters of a name.
    static let nameLimit = GuestName.limit

    /// The words in the "Your name" field.
    var name = ""
    private(set) var phase: Phase = .checking
    private(set) var nameStep: NameStep = .guest
    /// "That didn't work." on the two choices, after Apple sign-in failed.
    private(set) var appleFailed = false

    private let auth: any AuthService
    private let profile: any ProfileService
    private let network: any NetworkStatus

    init(auth: any AuthService, profile: any ProfileService, network: any NetworkStatus) {
        self.auth = auth
        self.profile = profile
        self.network = network
    }

    var isOffline: Bool { !network.isOnline }
    var isSaving: Bool { phase == .saving }
    var isSigningInWithApple: Bool { phase == .signingInWithApple }
    /// The two choices, or the name step.
    var showsChoices: Bool { phase == .choosing || phase == .signingInWithApple }
    /// "Continue" needs a name, not only spaces, and internet.
    var canContinue: Bool { !trimmedName.isEmpty && !isOffline && !isSaving }
    /// Apple's button needs internet, and works once at a time.
    var canSignInWithApple: Bool { phase == .choosing && !isOffline }
    /// Only a guest can go back from the name step.
    var showsBack: Bool { !showsChoices && nameStep == .guest && !isSaving }

    /// Runs as long as the app. Shows Login when the phone has no user,
    /// and brings it back if the session ends.
    func followUser() async {
        for await user in await auth.userChanges() {
            userChanged(to: user)
        }
    }

    func userChanged(to user: UUID?) {
        if user != nil {
            // Apple sign-in lets the app show itself, once the name is known.
            guard !isFindingAppleName else { return }
            phase = .signedIn
        } else if phase == .checking || phase == .signedIn || isFindingAppleName {
            // Not while a guest's name is being saved, or after it didn't work.
            // After a sign-out the field is empty, as on a fresh install.
            name = ""
            nameStep = .guest
            appleFailed = false
            phase = .choosing
        }
    }

    // MARK: Two choices

    /// "Continue as guest": the name step.
    func chooseGuest() {
        guard phase == .choosing else { return }
        appleFailed = false
        nameStep = .guest
        phase = .typing
    }

    /// The name step's back arrow: the two choices again. The typed name stays.
    func goBack() {
        guard showsBack else { return }
        phase = .choosing
    }

    /// Apple's sheet closed. A returning account goes straight in with its name from the server.
    /// A new one takes the first name Apple gave. With none, the name step asks for it.
    func appleSheetEnded(_ result: AppleSheetResult) async {
        guard phase == .choosing else { return }
        switch result {
        case .cancelled:
            return
        case .failed:
            appleFailed = true
            return
        case .credential(let credential):
            await signIn(with: credential)
        }
    }

    private func signIn(with credential: AppleCredential) async {
        guard !isOffline else { return }
        appleFailed = false
        phase = .signingInWithApple
        do {
            _ = try await auth.signInWithApple(credential)
        } catch {
            phase = .choosing
            appleFailed = true
            return
        }
        // Signed in. From here on a problem never sends the reader back to the choices.
        guard await needsName() else {
            phase = .signedIn
            return
        }
        nameStep = .apple
        if let given = credential.givenName {
            name = given
            await submit(from: .signingInWithApple)
        } else {
            name = ""
            phase = .typing
        }
    }

    /// A new account has the database's own name. Anyone else keeps theirs.
    private func needsName() async -> Bool {
        do {
            return try await profile.myName() == GuestName.serverDefault
        } catch {
            // The account is there either way. Its name can be changed in Settings.
            return false
        }
    }

    // MARK: Name step

    /// "Continue", the keyboard's Continue key and "Try again".
    func submit() async {
        await submit(from: phase)
    }

    private func submit(from current: Phase) async {
        guard [.typing, .failed, .signingInWithApple].contains(current), phase == current, canContinue else {
            // Apple gave a name but there's no internet now: the name step shows it.
            if current == .signingInWithApple, phase == current { phase = .typing }
            return
        }
        phase = .saving
        do {
            switch nameStep {
            case .guest:
                _ = try await auth.signInAsGuest(name: trimmedName)
            case .apple:
                _ = try await profile.changeName(to: trimmedName)
            }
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
        appleFailed = false
        if phase == .failed { phase = .typing }
    }

    /// Between Apple's yes and the app: the user is there, but its name may still be missing.
    private var isFindingAppleName: Bool {
        phase == .signingInWithApple || (nameStep == .apple && [.typing, .saving, .failed].contains(phase))
    }

    private var trimmedName: String {
        GuestName.trimmed(name)
    }
}
