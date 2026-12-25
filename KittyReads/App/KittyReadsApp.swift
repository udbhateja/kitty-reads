import SwiftUI

@main
struct KittyReadsApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ChatDemo.opensChatScreen {
                ChatScreenDemo()
            } else if HomeDemo.skipsLogin {
                RootView()
            } else {
                LoginGate(auth: SupabaseBackend.app) {
                    RootView()
                }
            }
            #else
            LoginGate(auth: SupabaseBackend.app) {
                RootView()
            }
            #endif
        }
    }
}
