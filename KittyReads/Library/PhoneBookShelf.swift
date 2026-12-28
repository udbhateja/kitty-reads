import Foundation
import OSLog
import ReadiumShared
import UIKit

/// What the shelf reads from a book file once, and then keeps.
nonisolated struct BookDetails: Codable, Sendable, Equatable {
    let title: String?
    let author: String?
    let chapters: BookChapters
    /// The chapter rules these were read with. Older saved details are read again.
    var rules: Int? = currentRules

    /// Goes up when `BookChapters` starts counting differently.
    /// 5: a PDF's chapters come from its outline, or blocks of 15 pages (ticket 2.3.3).
    static let currentRules = 5
}

/// Reads a book file's details and its cover picture, as PNG data.
protocol BookDetailsReader {
    func read(_ file: URL) async throws -> (details: BookDetails, cover: Data?)
}

/// Reads them with Readium, the same way the reader opens the book.
struct ReadiumBookDetailsReader: BookDetailsReader {
    func read(_ file: URL) async throws -> (details: BookDetails, cover: Data?) {
        let opened = try await ReadiumBookOpener().open(file)
        let details = BookDetails(
            title: opened.publication?.metadata.title,
            author: opened.publication?.metadata.authors.first?.name,
            chapters: opened.chapters
        )
        return (details, await Self.cover(of: file))
    }

    /// The cover, small, as PNG data. nil for a book with none: the row then
    /// shows the paper cover.
    ///
    /// Readium decodes the picture off the main actor, and a book opened on
    /// the main actor can't be handed over, so this opens the file again.
    @concurrent
    private nonisolated static func cover(of file: URL) async -> Data? {
        guard let url = FileURL(url: file) else { return nil }
        let (assetRetriever, opener) = ReadiumBookOpener.makeOpener()
        guard case .success(let asset) = await assetRetriever.retrieve(url: url),
              case .success(let publication) = await opener.open(asset: asset, allowUserInteraction: false),
              // 64 × 96 pt, at three pixels per point.
              case .success(let picture) = await publication.coverFitting(maxSize: CGSize(width: 192, height: 288))
        else { return nil }
        return picture?.pngData()
    }
}

/// The shelf: every book file in the books folder (see `BookFormat`), downloaded or
/// added from Files, with where the reader is in it.
///
/// Each book is read once. Its details and cover are then kept in
/// Application Support/Shelf, so Home opens fast and needs no internet.
final class PhoneBookShelf: BookShelf {
    private let booksFolder: URL
    private let detailsFolder: URL
    private let reader: any BookDetailsReader
    private let places: ReadingPlaceStore
    private let chapterStore: ChapterProgressStore
    /// Asks the AI for chapters the rules weren't sure of. nil: never.
    private let finder: ChapterFinder?
    /// Books the AI was asked about since the app started, so each is asked at most once a launch.
    private static var asked: Set<String> = []

    private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Home")

    init(
        booksFolder: URL = GutenbergDownloader.booksFolder,
        detailsFolder: URL = URL.applicationSupportDirectory.appending(path: "Shelf", directoryHint: .isDirectory),
        reader: any BookDetailsReader = ReadiumBookDetailsReader(),
        places: ReadingPlaceStore = ReadingPlaceStore(),
        chapterStore: ChapterProgressStore = ChapterProgressStore(),
        finder: ChapterFinder? = nil
    ) {
        self.finder = finder.map { ChapterFinder(server: $0.server, plans: ChapterPlanStore(folder: detailsFolder)) }
        self.booksFolder = booksFolder
        self.detailsFolder = detailsFolder
        self.reader = reader
        self.places = places
        self.chapterStore = chapterStore
    }

    func books() async throws -> [ShelfBook] {
        var found: [(book: ShelfBook, lastUsed: Date)] = []
        for name in try fileNames() {
            try Task.checkCancellation()
            let file = booksFolder.appending(path: name, directoryHint: .notDirectory)
            let id = file.deletingPathExtension().lastPathComponent
            found.append((await book(id: id, file: file), await lastUsed(id: id, file: file)))
        }
        return found.sorted { $0.lastUsed > $1.lastUsed }.map(\.book)
    }

    func remove(_ book: ShelfBook) async throws {
        // Only the book's file goes. Its details stay, so a club still hears how far
        // I am, and so do the reading place, the chapters and the chats.
        guard FileManager.default.fileExists(atPath: book.file.path(percentEncoded: false)) else { return }
        try FileManager.default.removeItem(at: book.file)
    }

    /// Only looks at the file names, so it is fast and never opens a book.
    func bookIDs() async throws -> [String] {
        try fileNames().map { ($0 as NSString).deletingPathExtension }
    }

    // MARK: Files

    private func fileNames() throws -> [String] {
        // No folder yet means nothing was downloaded.
        let path = booksFolder.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: path)
            .filter { name in BookFormat.allCases.contains { name.hasSuffix(".\($0.fileExtension)") } }
            .sorted()
    }

    /// When the book was last read or added to the phone, whichever is later.
    /// So a book that was removed and got again comes first.
    private func lastUsed(id: String, file: URL) async -> Date {
        do {
            let read = try await places.savedDate(for: id) ?? .distantPast
            return max(read, modified(file) ?? .distantPast)
        } catch {
            Self.log.error("No date for \(id, privacy: .public): \(error)")
            return .distantPast
        }
    }

    private func book(id: String, file: URL) async -> ShelfBook {
        var book = ShelfBook(id: id, title: id, author: nil, file: file)
        guard let details = await details(id: id, file: file) else {
            // Still on the shelf. Tapping it shows "This book didn't open."
            return book
        }

        let cover = coverFile(id)
        book = ShelfBook(
            id: id,
            title: details.title.flatMap { $0.isEmpty ? nil : $0 } ?? pickedName(id) ?? id,
            author: details.author,
            file: file,
            cover: FileManager.default.fileExists(atPath: cover.path(percentEncoded: false)) ? cover : nil
        )

        let chapters = details.chapters
        let isPDF = BookFormat(file: file) == .pdf
        // A short PDF is one chapter (ticket 2.3.3): "Chapter 1 of 1" would say nothing.
        guard chapters.count > (isPDF ? 1 : 0) else { return book }
        let progress = await progress(id: id)
        let chapter = min(max(progress.open, 1), chapters.count)
        var fraction = 0.0
        // The place can lag behind a jump from the chapter list. Then count the chapter's start.
        if let place = await place(id: id) {
            // A PDF's place is a page. As in the reader, the page on screen counts as read.
            let spot = isPDF ? place.page.map { (PDFChapters.pageHref($0), 1.0) } : (place.href, place.progression ?? 0)
            if let spot, chapters.chapter(at: spot.0) == chapter {
                fraction = chapters.fraction(at: spot.0, progression: spot.1)
            }
        }
        // Home shows the chapter as the book counts it, like the reader's header (ticket 3.7).
        let listedCount = chapters.listed.count
        book.chapter = min(max(progress.listedOpen ?? chapters.listedReached(byChapter: chapter), 1), listedCount)
        book.chapterCount = listedCount
        book.progress = chapters.bookProgress(chapter: chapter, fraction: fraction)
        return book
    }

    /// The name of the file the reader picked, for an own book whose file has no title.
    private func pickedName(_ id: String) -> String? {
        // Only own books have one, so a missing file is normal.
        let data = try? Data(contentsOf: OwnBook.nameFile(for: id, in: booksFolder))
        return data.map { String(decoding: $0, as: UTF8.self) }
    }

    // A saved file that can't be read is not worth an error on screen,
    // like in the reader: the book just counts from its start.

    private func progress(id: String) async -> ChapterProgress {
        do {
            return try await chapterStore.progress(for: id) ?? ChapterProgress()
        } catch {
            Self.log.error("Chapter progress for \(id, privacy: .public) can't be read: \(error)")
            return ChapterProgress()
        }
    }

    private func place(id: String) async -> ReadingPlace? {
        do {
            return try await places.place(for: id)
        } catch {
            Self.log.error("Saved place for \(id, privacy: .public) can't be read: \(error)")
            return nil
        }
    }

    func findChapters() async -> Bool {
        guard let finder else { return false }
        var found = false
        for id in (try? await bookIDs()) ?? [] where !Self.asked.contains(id) {
            let plan = await finder.find(for: id)
            if Task.isCancelled { return found } // Home went away: asked again when it comes back.
            Self.asked.insert(id)
            guard plan != nil else { continue }
            found = true
            do {
                if var progress = try await chapterStore.progress(for: id) {
                    progress.forgetListed()
                    try await chapterStore.save(progress, for: id)
                }
            } catch {
                Self.log.error("Listed chapter for \(id, privacy: .public) not reset: \(error)")
            }
        }
        return found
    }

    // MARK: Details

    private func detailsFile(_ id: String) -> URL {
        detailsFolder.appending(path: "\(id).json", directoryHint: .notDirectory)
    }

    private func coverFile(_ id: String) -> URL {
        detailsFolder.appending(path: "\(id).png", directoryHint: .notDirectory)
    }

    /// nil when there is no such file.
    private func modified(_ file: URL) -> Date? {
        // A missing file is normal, so there is no error to show.
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))
        return attributes?[.modificationDate] as? Date
    }

    /// The saved details, or nil when the book can't be read.
    private func details(id: String, file: URL) async -> BookDetails? {
        // A missing or old saved copy, a book got again since, or new chapters from the
        // AI since (ticket 3.7): read the book again.
        let savedAt = modified(detailsFile(id)) ?? .distantPast
        if let data = try? Data(contentsOf: detailsFile(id)),
           let saved = try? JSONDecoder().decode(BookDetails.self, from: data),
           saved.rules == BookDetails.currentRules,
           (modified(file) ?? .distantPast) <= savedAt,
           (ChapterPlanStore(folder: detailsFolder).saved(id) ?? .distantPast) <= savedAt {
            return saved
        }

        let read: (details: BookDetails, cover: Data?)
        do {
            read = try await reader.read(file)
        } catch {
            Self.log.error("Book \(id, privacy: .public) can't be read: \(error)")
            return nil
        }
        do {
            try FileManager.default.createDirectory(at: detailsFolder, withIntermediateDirectories: true)
            try read.cover?.write(to: coverFile(id), options: .atomic)
            // Written last, so a saved copy always has its cover.
            try JSONEncoder().encode(read.details).write(to: detailsFile(id), options: .atomic)
        } catch {
            Self.log.error("Details for \(id, privacy: .public) not saved: \(error)")
        }
        return read.details
    }
}

/// The furthest place I reached in a book: the chapter, and how far into it.
nonisolated struct FurthestPlace: Sendable, Equatable {
    let chapter: Int
    /// 0 is the chapter's start, 1 its end.
    let progress: Double
}

/// Where I am in a book, as the reader saved it on the phone.
/// A club sends this to my friends.
protocol ReadingPlaces {
    /// nil when the book was never opened on this phone.
    /// - Parameter id: the reader's book ID, such as "gutenberg-2852".
    func furthestPlace(inBook id: String) async -> FurthestPlace?
}

extension PhoneBookShelf: ReadingPlaces {
    /// The furthest chapter is the one the reader reached, even after going back.
    /// How far into it is known only while that chapter is the one open;
    /// after going back it counts from the chapter's start.
    func furthestPlace(inBook id: String) async -> FurthestPlace? {
        let saved: ChapterProgress?
        do {
            saved = try await chapterStore.progress(for: id)
        } catch {
            Self.log.error("Chapter progress for \(id, privacy: .public) can't be read: \(error)")
            return nil
        }
        guard let saved else { return nil }

        let file = booksFolder.appending(path: "\(id).epub", directoryHint: .notDirectory)
        var fraction = 0.0
        if saved.open == saved.reached,
           let chapters = await details(id: id, file: file)?.chapters,
           let place = await place(id: id),
           chapters.chapter(at: place.href) == saved.reached {
            fraction = chapters.fraction(at: place.href, progression: place.progression ?? 0)
        }
        return FurthestPlace(chapter: saved.reached, progress: fraction)
    }
}
