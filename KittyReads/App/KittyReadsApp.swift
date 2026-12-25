import SwiftUI

@main
struct KittyReadsApp: App {
    var body: some Scene {
        WindowGroup {
            LoginGate(auth: SupabaseBackend.app) {
                RootView()
            }
        }
    }
}
