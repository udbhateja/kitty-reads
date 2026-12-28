import Foundation
import Testing
@testable import KittyReads

/// Ticket 3.7: what the app's own Readium path makes of real Gutenberg books, so the
/// offline chapter runner (evals/chapters) can be checked against it. Off unless asked:
///
///     TEST_RUNNER_KITTY_CHAPTER_BOOKS=<folder of EPUBs> TEST_RUNNER_KITTY_CHAPTER_OUT=<folder> \
///     xcodebuild test … -only-testing:KittyReadsTests/ChapterMeasureTests
///
/// Writes `<book file name>.json`, the book's `BookChapters`, for each EPUB in the folder.
struct ChapterMeasureTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["KITTY_CHAPTER_BOOKS"] != nil))
    func writesTheChaptersOfEachBook() async throws {
        let environment = ProcessInfo.processInfo.environment
        let books = URL(filePath: try #require(environment["KITTY_CHAPTER_BOOKS"]), directoryHint: .isDirectory)
        let out = URL(filePath: try #require(environment["KITTY_CHAPTER_OUT"]), directoryHint: .isDirectory)
        let files = try FileManager.default.contentsOfDirectory(at: books, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "epub" }
        #expect(!files.isEmpty)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        for file in files {
            let opened = try await ReadiumBookOpener().open(file)
            let name = file.deletingPathExtension().lastPathComponent + ".json"
            try encoder.encode(opened.chapters).write(to: out.appending(path: name))
        }
    }

    /// Round 4 grading: for each book the rules aren't sure of, asks the live find-chapters (one
    /// Sarvam call each, or the server's saved answer) and writes `<book id>.plan.json` as the
    /// app saves it. Off unless asked, and it spends the signed-in user's daily find-chapters uses:
    ///
    ///     TEST_RUNNER_KITTY_CHAPTER_AI_BOOKS=<folder of EPUBs> TEST_RUNNER_KITTY_CHAPTER_OUT=<folder> \
    ///     xcodebuild test … -only-testing:KittyReadsTests/ChapterMeasureTests
    @Test(.enabled(if: ProcessInfo.processInfo.environment["KITTY_CHAPTER_AI_BOOKS"] != nil))
    func asksTheAIForBooksTheRulesArentSureOf() async throws {
        let environment = ProcessInfo.processInfo.environment
        let books = URL(filePath: try #require(environment["KITTY_CHAPTER_AI_BOOKS"]), directoryHint: .isDirectory)
        let out = URL(filePath: try #require(environment["KITTY_CHAPTER_OUT"]), directoryHint: .isDirectory)
        let files = try FileManager.default.contentsOfDirectory(at: books, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "epub" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        #expect(!files.isEmpty)

        // Plans go to `out`, never to the phone's own Shelf.
        let plans = ChapterPlanStore(folder: out)
        var opener = ReadiumBookOpener()
        opener.plans = plans
        let finder = ChapterFinder(server: SupabaseBackend.app, plans: plans)
        for file in files {
            let id = file.deletingPathExtension().lastPathComponent
            _ = try await opener.open(file)
            guard plans.saved(for: id)?.plan.source == .notSure else { continue }
            let found = await finder.find(for: id)
            print("find-chapters \(id): \(found.map { "\($0.picks.count) chapters" } ?? (plans.saved(for: id)?.plan.aiFailed == true ? "bad answer" : "no answer"))")
        }
    }
}
