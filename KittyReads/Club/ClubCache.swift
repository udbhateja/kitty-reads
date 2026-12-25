import Foundation

/// The last known clubs, members and messages, saved on the phone,
/// so the club screens still show something with no internet.
///
/// Small JSON files in Application Support/Clubs. Nothing here is secret:
/// it is only what the server already let me see.
actor ClubCache {
    /// What one club's chat showed last time.
    nonisolated struct Chat: Codable, Sendable {
        var members: [ClubMember]
        var messages: [ClubMessage]
        /// Placeholders only: who wrote it and the chapter, never the words.
        var hiddenMessages: [HiddenMessage]
    }

    private let folder: URL

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "Clubs", directoryHint: .isDirectory)) {
        self.folder = folder
    }

    func clubs() throws -> [Club]? {
        try read([Club].self, from: "clubs.json")
    }

    func saveClubs(_ clubs: [Club]) throws {
        try write(clubs, to: "clubs.json")
    }

    func memberCounts() throws -> [UUID: Int]? {
        try read([UUID: Int].self, from: "member-counts.json")
    }

    func saveMemberCounts(_ counts: [UUID: Int]) throws {
        try write(counts, to: "member-counts.json")
    }

    func chat(for clubID: UUID) throws -> Chat? {
        try read(Chat.self, from: fileName(clubID))
    }

    func saveChat(_ chat: Chat, for clubID: UUID) throws {
        try write(chat, to: fileName(clubID))
    }

    /// For sign out: the next person must not see these clubs.
    func removeAll() throws {
        guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else { return }
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: Files

    private func fileName(_ clubID: UUID) -> String {
        "chat-\(clubID.uuidString.lowercased()).json"
    }

    /// nil when nothing was saved yet.
    private func read<T: Decodable>(_ type: T.Type, from name: String) throws -> T? {
        let url = folder.appending(path: name)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }

    private func write<T: Encodable>(_ value: T, to name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: folder.appending(path: name), options: .atomic)
    }
}
