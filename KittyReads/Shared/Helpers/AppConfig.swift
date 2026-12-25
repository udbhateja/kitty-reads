import Foundation

/// Settings read from Info.plist. The values come from Config/App.xcconfig.
///
/// Only the Supabase URL and publishable key live in the app.
/// The Sarvam key never does: it stays in Supabase secrets.
struct AppConfig: Sendable {
    let supabaseURL: URL
    let supabasePublishableKey: String

    enum ConfigError: LocalizedError {
        case missing(String)

        var errorDescription: String? {
            switch self {
            case .missing(let key): "The app is missing the setting \(key). Check Config/App.xcconfig."
            }
        }
    }

    static func load(from bundle: Bundle = .main) throws -> AppConfig {
        guard let urlText = bundle.object(forInfoDictionaryKey: "SUPABASE_URL") as? String,
              let url = URL(string: urlText), url.scheme == "https"
        else { throw ConfigError.missing("SUPABASE_URL") }

        guard let key = bundle.object(forInfoDictionaryKey: "SUPABASE_PUBLISHABLE_KEY") as? String,
              !key.isEmpty
        else { throw ConfigError.missing("SUPABASE_PUBLISHABLE_KEY") }

        return AppConfig(supabaseURL: url, supabasePublishableKey: key)
    }
}
