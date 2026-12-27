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

/// Apple's own "Sign in with Apple" button, black in light mode and white in dark.
/// Apple's rules let us change only its size and corners: it gets square corners, like cut paper.
/// Only UIKit's button can change its corners, so this wraps it.
struct AppleButton: View {
    let onResult: (AppleSheetResult) -> Void

    @State private var sheet = AppleSheet()
    @ScaledMetric(relativeTo: .title3) private var height: CGFloat = 56
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        AppleIDButton(isDark: colorScheme == .dark) {
            sheet.open(onResult)
        }
        // Apple's button can't change its colors once made, so a new look makes a new button.
        .id(colorScheme)
        // Apple's words grow with the button, so very large text stops it at a sensible size.
        .frame(height: min(height, 80))
        // Apple's button has no turned-off look of its own.
        .opacity(isEnabled ? 1 : 0.4)
    }
}

/// UIKit's Apple button, with square corners.
private struct AppleIDButton: UIViewRepresentable {
    let isDark: Bool
    let action: () -> Void

    func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
        let button = ASAuthorizationAppleIDButton(authorizationButtonType: .signIn,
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
private final class AppleSheet: NSObject, ASAuthorizationControllerDelegate,
                                ASAuthorizationControllerPresentationContextProviding {
    private var nonce = ""
    private var onResult: ((AppleSheetResult) -> Void)?
    /// Kept until Apple answers.
    private var controller: ASAuthorizationController?

    func open(_ onResult: @escaping (AppleSheetResult) -> Void) {
        // One sheet at a time.
        guard controller == nil else { return }
        nonce = AppleNonce.make()
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = [.fullName, .email]
        request.nonce = AppleNonce.hashed(nonce)
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        self.controller = controller
        self.onResult = onResult
        controller.performRequests()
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
        done?(AppleSheetResult.from(result, rawNonce: nonce))
    }
}
