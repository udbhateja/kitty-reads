import Foundation

/// A recording that has no recap yet. It waits on the phone until the recap is ready,
/// or until the reader throws it away (SPEC.md, Meeting recap).
nonisolated struct PendingMeeting: Codable, Sendable, Hashable, Identifiable {
    let id: UUID
    let clubID: UUID
    let recordedAt: Date
    /// How long the recording is, in seconds.
    let seconds: Double
    /// The loudest moment, in decibels below full scale.
    let loudest: Float
    /// It stopped by itself at the longest length.
    let stoppedAtLimit: Bool
    /// hear-meeting's id, once the recording was sent.
    var serverID: String?
    /// What Sarvam heard, once it is ready. Names opens with it.
    var heard: HeardMeeting?
    /// The name picked for each voice so far.
    var picks: [String: NamePick] = [:]
    /// "See the recap" was tapped: the names are final, and only make-recap is left.
    var namesDone = false

    /// Nobody talked: the recording is never sent, because the server would still count it.
    var isSilent: Bool { loudest < RecapRules.quietest }
}

/// Who a voice is, picked in Names.
nonisolated enum NamePick: Codable, Sendable, Hashable {
    /// The reader, as "You".
    case me
    case friend(UUID)
    /// A voice that is not a friend in the club.
    case someoneElse
}

/// Recap files on the phone, in Application Support/Recaps:
/// - each waiting recording: `<id>.m4a`, and `<id>.json` once it has stopped
/// - each club's recaps, so the tab shows them with no internet
/// - how long each finished recap's recording was, because the server doesn't keep that
///
/// Nothing here goes anywhere. The audio is deleted once its recap is ready.
actor RecapStore {
    private let folder: URL

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "Recaps", directoryHint: .isDirectory)) {
        self.folder = folder
    }

    /// Where a recording is made. The folder is made too, so the recorder can write to it.
    nonisolated func audioFile(for id: UUID) -> URL {
        folder.appending(path: "\(id.uuidString.lowercased()).m4a")
    }

    func prepareFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    // MARK: Waiting recordings

    /// The club's waiting recordings, newest first. A recording whose audio is gone is dropped.
    func pending(in clubID: UUID) -> [PendingMeeting] {
        allPending().filter { $0.clubID == clubID }.sorted { $0.recordedAt > $1.recordedAt }
    }

    func pending(id: UUID) -> PendingMeeting? {
        allPending().first { $0.id == id }
    }

    func save(_ meeting: PendingMeeting) throws {
        try prepareFolder()
        try JSONEncoder().encode(meeting).write(to: infoFile(for: meeting.id), options: .atomic)
    }

    func audio(for id: UUID) throws -> Data {
        try Data(contentsOf: audioFile(for: id))
    }

    /// Deletes the recording and what is known about it.
    func remove(_ id: UUID) throws {
        for file in [audioFile(for: id), infoFile(for: id)] where exists(file) {
            try FileManager.default.removeItem(at: file)
        }
    }

    /// The recap is ready: the recording is deleted, and its length is kept for the recap.
    func finish(_ id: UUID, recapID: Int64, seconds: Int) throws {
        var lengths = (try? read([Int64: Int].self, from: "lengths.json")) ?? [:]
        lengths[recapID] = seconds
        try write(lengths, to: "lengths.json")
        try remove(id)
    }

    /// Recordings that never stopped properly (the app was closed while recording) can't be played.
    func removeUnfinishedAudio() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension == "m4a" {
            let info = file.deletingPathExtension().appendingPathExtension("json")
            if !exists(info) { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// For sign out: deletes the whole Recaps folder, so no meeting audio is left for the next person.
    /// Only the phone's copies: the server's recaps are never touched.
    func removeAll() throws {
        guard exists(folder) else { return }
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: Recaps for the tab

    func recaps(in clubID: UUID) -> [MeetingRecap]? {
        guard var recaps = try? read([MeetingRecap].self, from: recapsFile(clubID)) else { return nil }
        let lengths = self.lengths()
        for index in recaps.indices where recaps[index].seconds == nil {
            recaps[index].seconds = lengths[recaps[index].id]
        }
        return recaps
    }

    func saveRecaps(_ recaps: [MeetingRecap], in clubID: UUID) throws {
        try write(recaps, to: recapsFile(clubID))
    }

    /// Adds the lengths this phone knows to recaps from the server.
    func withLengths(_ recaps: [MeetingRecap]) -> [MeetingRecap] {
        let lengths = self.lengths()
        return recaps.map { recap in
            var recap = recap
            if recap.seconds == nil { recap.seconds = lengths[recap.id] }
            return recap
        }
    }

    // MARK: Files

    private func lengths() -> [Int64: Int] {
        (try? read([Int64: Int].self, from: "lengths.json")) ?? [:]
    }

    private func allPending() -> [PendingMeeting] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        return files
            .filter { $0.pathExtension == "json" && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil }
            .compactMap { try? JSONDecoder().decode(PendingMeeting.self, from: Data(contentsOf: $0)) }
            .filter { exists(audioFile(for: $0.id)) }
    }

    private func infoFile(for id: UUID) -> URL {
        folder.appending(path: "\(id.uuidString.lowercased()).json")
    }

    private func recapsFile(_ clubID: UUID) -> String {
        "recaps-\(clubID.uuidString.lowercased()).cache"
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    private func read<T: Decodable>(_ type: T.Type, from name: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(contentsOf: folder.appending(path: name)))
    }

    private func write<T: Encodable>(_ value: T, to name: String) throws {
        try prepareFolder()
        try JSONEncoder().encode(value).write(to: folder.appending(path: name), options: .atomic)
    }
}
