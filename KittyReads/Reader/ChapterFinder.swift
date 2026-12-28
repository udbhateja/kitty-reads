import Foundation
import OSLog

/// Asks find-chapters for a book's chapters when `ChapterPlanner` wasn't sure (ticket 3.7).
/// Only the contents entries and the book's printed "Contents" page go to our server, never
/// the rest of the book's text (Uday, 28 Dec). Our server asks Sarvam,
/// and keeps a Gutenberg book's answer, so each such book is asked once for everyone.
nonisolated struct ChapterFinder: Sendable {
    let server: any EdgeFunctionService
    var plans = ChapterPlanStore()

    private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Chapters")

    /// The AI's chapters for the book, saved for good. nil when the book doesn't need them, or
    /// they can't come now (no internet, the day's limit): then the list shows `ChapterPlan.shown`.
    /// A bad or refused answer is not asked again.
    func find(for id: String) async -> ChapterPlan? {
        // A plan from an older planner has no draft: it is made again when the book opens.
        guard let saved = plans.saved(for: id), saved.planner == ChapterPlanner.version,
              saved.plan.source == .notSure, saved.plan.aiFailed != true,
              let lines = saved.plan.lines, let hrefs = saved.plan.hrefs,
              !lines.isEmpty, lines.count == hrefs.count, lines.count <= ServerLimits.chapterEntries
        else { return nil }
        let request = FindChaptersRequest(
            book: id.hasPrefix("gutenberg-") ? id : nil,
            title: saved.plan.bookTitle.map { String($0.prefix(ServerLimits.bookTitle)) }.flatMap { $0.isEmpty ? nil : $0 },
            entries: lines,
            printed: saved.plan.printedContents.flatMap { $0.isEmpty ? nil : $0 }
        )
        let reply: ChapterReply
        do {
            reply = try await server.call("find-chapters", body: request, as: ChapterReply.self)
        } catch AppError.badReply {
            fail(id, saved, because: "the AI's answer was bad twice", refused: false)
            return nil
        } catch {
            Self.log.error("No chapters for \(id, privacy: .public) from the AI now: \(error)")
            return nil
        }
        // The answer is read against the planner's own draft: the AI only settles what is open.
        // One that doesn't fit (it disagrees with most of the draft) leaves the files: with the two
        // witnesses apart, the old view is the one that is never worse than before.
        guard let plan = ChapterPlan(ai: reply.chapters, lines: lines, hrefs: hrefs, draft: saved.plan.draft) else {
            fail(id, saved, because: "the AI's answer disagreed with the planner's list", refused: true)
            return nil
        }
        do {
            try plans.save(plan, for: id, contentsKey: saved.contentsKey)
        } catch {
            Self.log.error("Chapters for \(id, privacy: .public) not saved: \(error)")
        }
        return plan
    }

    /// - Parameter refused: the answer came but disagreed with the planner's list: the files show.
    ///   Else the planner's own list shows, if it can stand alone (`ChapterPlan.shown`).
    private func fail(_ id: String, _ saved: ChapterPlanStore.Saved, because reason: String, refused: Bool) {
        Self.log.error("Chapters for \(id, privacy: .public): no AI answer used: \(reason, privacy: .public)")
        var plan = saved.plan
        plan.aiFailed = true
        if refused { plan.aiRefused = true }
        try? plans.save(plan, for: id, contentsKey: saved.contentsKey) // Only means it's asked again.
    }
}

// Field names match `supabase/functions/find-chapters/index.ts`. Don't change one side without the other.

private nonisolated struct FindChaptersRequest: Encodable, Sendable {
    /// "gutenberg-1342", or nil for a reader's own book: the server keeps only Gutenberg answers.
    let book: String?
    let title: String?
    let entries: [ChapterPlanner.Line]
    /// The book's printed "Contents" page as text, at most `ServerLimits.printedContents`.
    let printed: String?
}

/// What find-chapters returns: the entries where chapters start, in book order, with names.
nonisolated struct ChapterReply: CheckedReply {
    nonisolated struct Chapter: Decodable, Sendable, Equatable {
        let id: Int
        let name: String
    }

    let chapters: [Chapter]

    func check() throws {
        if chapters.isEmpty { throw ReplyCheckError(reason: "no chapters") }
    }
}
