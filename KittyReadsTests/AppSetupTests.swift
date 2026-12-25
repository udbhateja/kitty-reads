import Testing
import UIKit
@testable import KittyReads

/// Checks that the project settings reach the app.
@MainActor
struct AppSetupTests {
    @Test func serverSettingsLoad() throws {
        let config = try AppConfig.load()
        #expect(config.supabaseURL.scheme == "https")
        #expect(config.supabaseURL.host()?.hasSuffix(".supabase.co") == true)
        // Only the public key may be in the app.
        #expect(config.supabasePublishableKey.hasPrefix("sb_publishable_"))
    }

    @Test(arguments: ["AnekLatin-Medium", "AtkinsonHyperlegibleNext-Regular"])
    func fontLoads(name: String) {
        #expect(UIFont(name: name, size: 17) != nil)
    }
}
