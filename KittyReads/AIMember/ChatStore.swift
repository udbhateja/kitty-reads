import Foundation

/// Saves each book's AI member chats on the phone, so reopening the book shows the last chat.
///
/// One small JSON file per book in Application Support/Chats, with one chat per member.
/// Only questions and checked answers are saved. The voice copy is saved too, for Listen later.
actor ChatStore {
    nonisolated let folder: URL

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "Chats", directoryHint: .isDirectory)) {
        self.folder = folder
    }

    /// Empty when this book has no chat yet.
    /// - Parameter bookID: a stable ID, such as "gutenberg-2852".
    func chats(for bookID: String) throws -> [AIMember: [ChatEntry]] {
        let url = try fileURL(bookID)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return [:] }
        let saved = try JSONDecoder().decode(SavedChats.self, from: Data(contentsOf: url))
        var chats: [AIMember: [ChatEntry]] = [:]
        for chat in saved.chats {
            // A member that no longer exists is left out.
            if let member = AIMember(rawValue: chat.member) {
                chats[member] = chat.entries
            }
        }
        return chats
    }

    func save(_ chats: [AIMember: [ChatEntry]], for bookID: String) throws {
        let url = try fileURL(bookID)
        let saved = SavedChats(chats: chats.keys.sorted { $0.rawValue < $1.rawValue }.map {
            SavedChats.Chat(member: $0.rawValue, entries: chats[$0] ?? [])
        })
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(saved).write(to: url, options: .atomic)
    }

    /// For when a book is removed from the phone.
    func remove(for bookID: String) throws {
        let url = try fileURL(bookID)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
        try FileManager.default.removeItem(at: url)
    }

    /// For sign-out: deletes the whole Chats folder, so the next guest on this phone
    /// sees none of these chats (ticket 4.12, B9).
    func removeAll() throws {
        guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else { return }
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: Files

    /// Same rule as `ChapterProgressStore`: letters, digits, "-" and "_" stay; anything else
    /// is percent-encoded, so two IDs never share a file and no ID can leave the folder.
    private func fileURL(_ bookID: String) throws -> URL {
        guard !bookID.isEmpty,
              let safe = bookID.addingPercentEncoding(withAllowedCharacters: Self.safeCharacters)
        else { throw CocoaError(.fileNoSuchFile) }
        return folder.appending(path: "chat-\(safe).json")
    }

    private static let safeCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
}

/// The file's shape. A list, not a dictionary, so the JSON stays plain.
private nonisolated struct SavedChats: Codable {
    struct Chat: Codable {
        let member: Int
        let entries: [ChatEntry]
    }

    let chats: [Chat]
}
