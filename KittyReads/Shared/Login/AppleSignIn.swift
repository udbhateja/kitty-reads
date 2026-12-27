import AuthenticationServices
import CryptoKit
import SwiftUI

/// What our server needs from Apple's sign-in sheet (ticket 11.7).
nonisolated struct AppleCredential: Sendable, Equatable {
    /// Apple's signed token. Supabase checks it with Apple.
    let idToken: String
    /// The nonce before hashing. Apple got its hash, so the token can't be used again elsewhere.
    let rawNonce: String
    /// The first name, only the first time this Apple Account signs in to the app, and only if shared.
    let givenName: String?

    /// - Returns: nil when Apple sent no token, which our server can't use.
    static func make(idToken: Data?, rawNonce: String, name: PersonNameComponents?) -> AppleCredential? {
        guard let idToken, let token = String(data: idToken, encoding: .utf8), !token.isEmpty else { return nil }
        // A club shows first names. Some people only fill in the family name.
        let first = [name?.givenName, name?.familyName]
            .compactMap { $0.map(GuestName.trimmed) }
            .first { !$0.isEmpty }
        return AppleCredential(idToken: token, rawNonce: rawNonce, givenName: first.map(GuestName.cut))
    }
}

nonisolated enum AppleSignInError: Error, Equatable {
    /// This Apple Account already has its own Kitty Reads user, so it can't be linked to this guest.
    case accountTaken
}

/// The random words Apple hashes into its token.
nonisolated enum AppleNonce {
    private static let letters = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-._")

    static func make(length: Int = 32) -> String {
        var generator = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in letters[Int.random(in: letters.indices, using: &generator)] })
    }

    /// SHA-256, in small hex letters, as Apple and Supabase expect.
    static func hashed(_ nonce: String) -> String {
        SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// How Apple's sheet ended.
nonisolated enum AppleSheetResult: Equatable {
    case credential(AppleCredential)
    /// The reader closed the sheet. Nothing to show.
    case cancelled
    /// Apple said no, or sent no token.
    case failed

    static func from(_ result: Result<ASAuthorization, any Error>, rawNonce: String) -> AppleSheetResult {
        switch result {
        case .success(let authorization):
            guard let apple = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let credential = AppleCredential.make(
                    idToken: apple.identityToken, rawNonce: rawNonce, name: apple.fullName
                  )
            else { return .failed }
            return .credential(credential)
        case .failure(let error):
            return (error as? ASAuthorizationError)?.code == .canceled ? .cancelled : .failed
        }
    }
}

/// How Apple's sheet ended for "Delete my account" (ticket 11.8). The one-time code lets our server
/// revoke the Apple token, as Apple's rules ask.
nonisolated enum AppleConfirmResult: Equatable {
    case code(String)
    /// The reader closed the sheet: nothing is deleted, and nothing shows.
    case cancelled
    /// Apple said no, or sent no code.
    case failed

    static func from(_ result: Result<ASAuthorization, any Error>) -> AppleConfirmResult {
        switch result {
        case .success(let authorization):
            guard let apple = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let data = apple.authorizationCode,
                  let code = String(data: data, encoding: .utf8), !code.isEmpty
            else { return .failed }
            return .code(code)
        case .failure(let error):
            return (error as? ASAuthorizationError)?.code == .canceled ? .cancelled : .failed
        }
    }
}

/// Asks the person to confirm with Apple, for a fresh one-time code. A protocol, so tests can answer.
@MainActor
protocol AppleConfirming {
    func confirm() async -> AppleConfirmResult
}

/// Apple's own sheet, with no name or email asked: Apple already has this app's account.
@MainActor
final class AppleConfirmSheet: AppleConfirming {
    private let sheet = AppleSheet()

    func confirm() async -> AppleConfirmResult {
        await withCheckedContinuation { continuation in
            let opened = sheet.open(scopes: []) { result, _ in
                continuation.resume(returning: AppleConfirmResult.from(result))
            }
            // A sheet is already open. Never seen: the delete message is gone by now.
            if !opened { continuation.resume(returning: .cancelled) }
        }
    }
}

/// Apple's own "Continue with Apple" button, black in light mode and white in dark.
/// Apple's rules let us change only its size and corners. It gets the size of the app's full-width
/// paper buttons, so it matches "Continue as guest" at every text size, and square corners, like cut paper.
/// Only UIKit's button can change its corners, so this wraps it.
struct AppleButton: View {
    let onResult: (AppleSheetResult) -> Void

    @State private var sheet = AppleSheet()
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        // A hidden paper button label sets the size, so the height follows the text size like the
        // app's other buttons. Apple's words are as long as "Continue as guest", so they wrap at the same size.
        Text(AppleButtonWords.continueWithApple)
            .textStyle(.button)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: AppleButtonWords.labelHeight)
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .hidden()
            .overlay {
                AppleIDButton(isDark: colorScheme == .dark) {
                    sheet.open(onResult)
                }
                // Apple's button can't change its colors once made, so a new look makes a new button.
                .id(colorScheme)
            }
            // Apple's button has no turned-off look of its own.
            .opacity(isEnabled ? 1 : 0.4)
    }
}

nonisolated enum AppleButtonWords {
    /// What Apple's `.continue` button says. Only sizes the button: Apple draws its own words.
    static let continueWithApple = "Continue with Apple"
    /// The label height of a full-width paper button: 34 pt, plus 8 pt above and below makes 50 pt.
    static let labelHeight: CGFloat = 34
}

/// UIKit's Apple button, with square corners.
private struct AppleIDButton: UIViewRepresentable {
    let isDark: Bool
    let action: () -> Void

    func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
        let button = ASAuthorizationAppleIDButton(authorizationButtonType: .continue,
                                                  authorizationButtonStyle: isDark ? .white : .black)
        button.cornerRadius = 0
        button.addTarget(context.coordinator, action: #selector(Coordinator.tapped), for: .touchUpInside)
        return button
    }

    func updateUIView(_ button: ASAuthorizationAppleIDButton, context: Context) {
        context.coordinator.action = action
        // SwiftUI's own turned-off state doesn't reach a UIKit button by itself.
        button.isEnabled = context.environment.isEnabled
    }

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    final class Coordinator: NSObject {
        var action: () -> Void

        init(action: @escaping () -> Void) { self.action = action }

        @objc func tapped() { action() }
    }
}

/// Opens Apple's sheet, with a new nonce each time, and hands back how it ended.
@MainActor
final class AppleSheet: NSObject, ASAuthorizationControllerDelegate,
                        ASAuthorizationControllerPresentationContextProviding {
    private var nonce = ""
    private var onResult: ((Result<ASAuthorization, any Error>, String) -> Void)?
    /// Kept until Apple answers.
    private var controller: ASAuthorizationController?

    /// Sign-in: asks for the name, for a new account.
    func open(_ onResult: @escaping (AppleSheetResult) -> Void) {
        open(scopes: [.fullName, .email]) { result, nonce in
            onResult(AppleSheetResult.from(result, rawNonce: nonce))
        }
    }

    /// - Returns: false when a sheet is already open. Then `onResult` never runs.
    @discardableResult
    func open(scopes: [ASAuthorization.Scope],
              _ onResult: @escaping (Result<ASAuthorization, any Error>, String) -> Void) -> Bool {
        // One sheet at a time.
        guard controller == nil else { return false }
        nonce = AppleNonce.make()
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = scopes
        request.nonce = AppleNonce.hashed(nonce)
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        self.controller = controller
        self.onResult = onResult
        controller.performRequests()
        return true
    }

    func authorizationController(controller: ASAuthorizationController,
                                 didCompleteWithAuthorization authorization: ASAuthorization) {
        finish(.success(authorization))
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: any Error) {
        finish(.failure(error))
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows)
        if let window = windows.first(where: \.isKeyWindow) ?? windows.first { return window }
        // Never seen: the button is on screen, so the app has a window. Apple's sheet needs one anyway.
        guard let scene = scenes.first else { preconditionFailure("A button on screen with no window scene") }
        return ASPresentationAnchor(windowScene: scene)
    }

    private func finish(_ result: Result<ASAuthorization, any Error>) {
        let done = onResult
        onResult = nil
        controller = nil
        done?(result, nonce)
    }
}
