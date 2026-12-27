import Foundation

/// The rules for a guest's name, shared by Login and Settings.
nonisolated enum GuestName {
    /// The database keeps at most this many characters of a name.
    static let limit = 40

    /// The name the database gives a user who came with none, such as a new Apple account.
    /// It must match `private.handle_new_user()` in the first migration.
    static let serverDefault = "Reader"

    /// Cuts the name to what the database keeps. It counts code points, and a letter is never cut in half.
    static func cut(_ name: String) -> String {
        var cut = name
        while cut.unicodeScalars.count > limit {
            cut.removeLast()
        }
        return cut
    }

    /// The name without spaces at the ends. Only spaces counts as no name.
    static func trimmed(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
