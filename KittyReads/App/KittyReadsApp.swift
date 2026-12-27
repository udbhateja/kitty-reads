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
                LoginGate(auth: SupabaseBackend.app, profile: AppProfile.make()) {
                    RootView()
                }
            }
            #else
            LoginGate(auth: SupabaseBackend.app, profile: AppProfile.make()) {
                RootView()
            }
            #endif
        }
    }
}
