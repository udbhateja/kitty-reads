import Foundation

/// One row of "What you get": the Free limit and the Member limit.
nonisolated struct LimitRow: Identifiable, Sendable {
    let name: String
    let free: String
    let member: String

    var id: String { name }

    /// VoiceOver reads a row as one thing.
    var spoken: String {
        "\(name). Free, \(free). Member, \(member)."
    }
}

/// The words on the paywall and Thank you (DESIGN.md, section 5, "Paywall").
nonisolated enum MembershipWords {
    /// The full table from SPEC.md, so judges see everything membership gives (Uday, 26 Dec).
    /// In the hackathon build only the books row is enforced: everyone keeps 50 questions
    /// and 1 recap a day. Before the App Store, the real limits must match these rows (11.5).
    static let rows = [
        LimitRow(name: "Books on your shelf", free: "3, plus your club’s book", member: "No limit"),
        LimitRow(name: "Questions a day", free: "10", member: "100"),
        LimitRow(name: "Talk and listen a day", free: "3", member: "30"),
        LimitRow(name: "Clubs", free: "1", member: "No limit"),
        LimitRow(name: "Meeting recaps", free: "None", member: "1 a day"),
    ]

    static let title = "Become a member"
    static let whatYouGet = "What you get"
    static let whatYouGetNow = "What you get now"
    static let free = "Free"
    static let member = "Member"
    static let roomLine = "Or remove a book on Home to make room."
    static let smallPrint = "Annual renews by itself. Cancel any time in iPhone Settings. Lifetime is paid once."
    static let buy = "Become a member"
    static let buying = "Waiting for Apple…"
    static let restore = "Restore"
    static let restoring = "Restoring…"
    static let notNow = "Not now"
    static let terms = "Terms"
    static let privacy = "Privacy"
    static let loadingPrice = "Loading the price"
    static let picked = "Picked"

    static let offline = "No internet. You need it to become a member."
    static let noPrices = "Prices didn’t load."
    static let tryAgain = "Try again"
    static let didntGoThrough = "That didn’t go through. You can try again."
    static let nothingToRestore = "No membership found for this Apple Account."
    static let waiting = "Waiting for approval. A parent has to say yes first."

    static let thankYou = "Thank you"
    static let goToMyBooks = "Go to my books"
    static let backToSettings = "Back to Settings"
    static let backToFindABook = "Back to Find a book"

    /// "You are an Annual Member."
    static func youAre(_ plan: MemberPlan) -> String {
        "You are \(plan == .annual ? "an" : "a") \(plan.name)."
    }
}

/// Terms and Privacy. These are placeholders: there are no pages yet.
/// Put the real addresses here before the App Store (SPEC.md, "Before the App Store").
nonisolated enum MembershipLinks {
    // example.com is kept for examples, so nobody else can own these pages.
    static let terms = URL(string: "https://example.com/kitty-reads/terms")
    static let privacy = URL(string: "https://example.com/kitty-reads/privacy")
}
