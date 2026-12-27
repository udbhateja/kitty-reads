import SwiftUI

/// Shows Login when the phone has no user, else the app. Login comes back if the session ends.
struct LoginGate<Content: View>: View {
    @State private var model: LoginModel
    @State private var network: NetworkMonitor
    private let content: Content

    init(auth: any AuthService, profile: any ProfileService, @ViewBuilder content: () -> Content) {
        let network = NetworkMonitor()
        _network = State(initialValue: network)
        _model = State(initialValue: LoginModel(auth: auth, profile: profile, network: network))
        self.content = content()
    }

    var body: some View {
        ZStack {
            switch model.phase {
            case .checking:
                Color.page.ignoresSafeArea()
            case .choosing, .signingInWithApple, .typing, .saving, .failed:
                LoginView(model: model)
                    .task { await network.watch() }
            case .signedIn:
                content
            }
        }
        .task { await model.followUser() }
    }
}
