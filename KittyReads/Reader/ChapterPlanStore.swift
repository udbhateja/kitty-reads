import Foundation

/// What the planner needs from a book, kept from when Readium opened it (ticket 3.7):
/// the reading order before "Contents" is left out, and the whole table of contents.
nonisolated struct BookContents: Sendable, Equatable {
    let readingOrder: [String]
    let tableOfContents: [BookChapters.Entry]
    let title: String?

    /// Tells this book's contents apart from another edition's: a plan saved for one
    /// is never used for another.
    var key: String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325 // FNV-1a, the same on every launch
        func add(_ text: String) {
            for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
            hash = (hash ^ 0x1f) &* 0x100_0000_01b3
        }
        readingOrder.forEach(add)
        func walk(_ entries: [BookChapters.Entry], _ depth: Int) {
            for e in entries { add("\(depth)|\(e.title)|\(e.href)"); walk(e.children ?? [], depth + 1) }
        }
        walk(tableOfContents, 0)
        return String(hash, radix: 16)
    }
}

/// Each book's `ChapterPlan`, saved on the phone in Application Support/Shelf/<id>.plan.json,
/// so a book is planned once and the AI is asked at most once for it.
///
/// A plan from the AI is kept for good. One from the rules is planned again when
/// `ChapterPlanner.version` goes up, since that is free.
nonisolated struct ChapterPlanStore: Sendable {
    nonisolated struct Saved: Codable, Sendable, Equatable {
        let plan: ChapterPlan
        /// `BookContents.key` of the book it was made for.
        let contentsKey: String
        /// `ChapterPlanner.version` it was made with.
        let planner: Int
    }

    let folder: URL

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "Shelf", directoryHint: .isDirectory)) {
        self.folder = folder
    }

    /// The saved plan for this book, if it still fits it.
    func plan(for id: String, contents: BookContents) -> ChapterPlan? {
        guard let data = try? Data(contentsOf: file(id)),
              let saved = try? JSONDecoder().decode(Saved.self, from: data),
              saved.contentsKey == contents.key
        else { return nil }
        if saved.plan.source != .ai && saved.planner != ChapterPlanner.version { return nil }
        return saved.plan
    }

    func save(_ plan: ChapterPlan, for id: String, contents: BookContents) throws {
        try save(plan, for: id, contentsKey: contents.key)
    }

    func save(_ plan: ChapterPlan, for id: String, contentsKey: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let saved = Saved(plan: plan, contentsKey: contentsKey, planner: ChapterPlanner.version)
        try JSONEncoder().encode(saved).write(to: file(id), options: .atomic)
    }

    /// What is saved for a book, whatever contents it was made for. nil when nothing is.
    func saved(for id: String) -> Saved? {
        guard let data = try? Data(contentsOf: file(id)) else { return nil }
        return try? JSONDecoder().decode(Saved.self, from: data)
    }

    /// When the plan was last saved: Home reads a book again after a newer plan.
    func saved(_ id: String) -> Date? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file(id).path(percentEncoded: false))
        return attributes?[.modificationDate] as? Date
    }

    private func file(_ id: String) -> URL {
        folder.appending(path: "\(id).plan.json", directoryHint: .notDirectory)
    }
}
