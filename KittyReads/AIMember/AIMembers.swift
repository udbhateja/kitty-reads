import SwiftUI

/// The AI members (SPEC.md, "Members"; DESIGN.md, "The members").
/// Their names live here and nowhere else. They are the same in every language
/// and are never translated. Renaming comes later (ticket 4.7).
///
/// The raw value matches `ai_member` in the club's messages: 1, 2 or 3.
nonisolated enum AIMember: Int, CaseIterable, Codable, Identifiable, Sendable {
    case margo = 1
    case quill = 2
    case paige = 3

    var id: Int { rawValue }

    var name: String {
        switch self {
        case .margo: "Margo"
        case .quill: "Quill"
        case .paige: "Paige"
        }
    }

    /// The member's picture: a magnifier, a key or an umbrella.
    /// Main actor, like the picture names Xcode makes from the asset catalog.
    @MainActor var picture: ImageResource {
        switch self {
        case .margo: .member1Magnifier
        case .quill: .member2Key
        case .paige: .member3Umbrella
        }
    }

    /// What the member says before the first question. Always in English
    /// (SPEC.md: the first chat starts in English). Agreed with Uday, 25 Dec.
    func greeting(chapter: Int, wentBack: Bool = false) -> String {
        let both = wentBack ? "We’ve both read up to Chapter \(chapter)." : "We’re both on Chapter \(chapter)."
        return switch self {
        case .margo: "\(both) Is there a line you didn’t get?"
        case .quill: "\(both) Did a word seem hard?"
        case .paige: "\(both) How do you like the story so far?"
        }
    }

    /// The two suggested questions before the first answer. They name no chapter
    /// and nothing from the story, so they can't give anything away.
    static let firstSuggestions = ["What has happened so far?", "Who is who so far?"]

    /// The members for a reader with `count` of them: Margo first, then Quill, then Paige.
    /// "With one AI member, it is Margo."
    static func members(count: Int) -> [AIMember] {
        Array(allCases.prefix(min(max(count, 1), allCases.count)))
    }

    /// How many AI members a reader has until clubs choose it. Three, as drawn.
    static var defaultCount: Int {
        #if DEBUG
        // For checking the chat in the simulator: launch with `-aiMembers 1`.
        let fromLaunch = UserDefaults.standard.integer(forKey: "aiMembers")
        if (1...3).contains(fromLaunch) { return fromLaunch }
        #endif
        return allCases.count
    }
}
