import Foundation
import PDFKit
import Testing
import UIKit
@testable import KittyReads

private nonisolated final class TestFiles {}

/// Opens nothing: throws the error it is given.
private struct ThrowingOpener: BookOpener {
    let error: any Error
    func open(_ file: URL) async throws -> OpenedBook { throw error }
}

/// A books folder of its own for each test.
private func booksFolder() -> URL {
    URL.temporaryDirectory.appending(path: "import-\(UUID().uuidString)/Books", directoryHint: .isDirectory)
}

/// The test book, copied to a file with this name, like a file in Files.
private func picked(as name: String) throws -> URL {
    let book = try #require(Bundle(for: TestFiles.self).url(forResource: "three-chapter-book", withExtension: "epub"))
    let folder = URL.temporaryDirectory.appending(path: "picked-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: name)
    try FileManager.default.copyItem(at: book, to: file)
    return file
}

struct PhoneBookImporterTests {
    @Test func anEPUBGoesOnTheShelf() async throws {
        let folder = booksFolder()
        let book = try await PhoneBookImporter(booksFolder: folder).importBook(from: try picked(as: "rooms.epub"))

        #expect(book.id.hasPrefix("own-"))
        #expect(book.title == "The Three Rooms")
        #expect(book.author == "Test Author")
        #expect(book.file == folder.appending(path: "\(book.id).epub"))
        #expect(FileManager.default.fileExists(atPath: book.file.path(percentEncoded: false)))
        // It opens in the reader like a downloaded book.
        #expect(try await ReadiumBookOpener().open(book.file).chapters.count == 3)
    }

    /// Known by what is in the file, so removing it and adding it again keeps the place.
    @Test func theSameBookUnderAnotherNameIsTheSameBook() async throws {
        let folder = booksFolder()
        let importer = PhoneBookImporter(booksFolder: folder)
        let first = try await importer.importBook(from: try picked(as: "rooms.epub"))
        let again = try await importer.importBook(from: try picked(as: "Copy of rooms.EPUB"))

        #expect(again.id == first.id)
        let books = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
            .filter { $0.hasSuffix(".epub") }
        #expect(books.count == 1)
    }

    @Test func aFileThatIsNotABookDoesNotOpen() async throws {
        let folder = booksFolder()
        let notes = URL.temporaryDirectory.appending(path: "notes-\(UUID().uuidString).txt")
        try Data("Just notes".utf8).write(to: notes)
        await #expect(throws: ImportError.didntOpen) {
            try await PhoneBookImporter(booksFolder: folder).importBook(from: notes)
        }

        let broken = URL.temporaryDirectory.appending(path: "broken-\(UUID().uuidString).epub")
        try Data("PK not really".utf8).write(to: broken)
        await #expect(throws: ImportError.didntOpen) {
            try await PhoneBookImporter(booksFolder: folder).importBook(from: broken)
        }
        // Nothing went on the shelf.
        #expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
    }

    @Test func aProtectedBookIsNeverUnlocked() async throws {
        let folder = booksFolder()
        let importer = PhoneBookImporter(booksFolder: folder, opener: ThrowingOpener(error: ReadiumBookOpener.OpenError.protected))
        await #expect(throws: ImportError.protected) {
            try await importer.importBook(from: try picked(as: "locked.epub"))
        }
        #expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
    }
}

/// A PDF of `pages` pages with a line of text on each, and no title.
private func makePDF(pages: Int, name: String = "Notes.pdf", password: String? = nil) throws -> URL {
    let folder = URL.temporaryDirectory.appending(path: "pdf-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: name)
    let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 420, height: 595)).pdfData { context in
        for page in 1...pages {
            context.beginPage()
            ("Page \(page) of the notes." as NSString).draw(at: CGPoint(x: 40, y: 40), withAttributes: nil)
        }
    }
    if let password {
        let document = try #require(PDFDocument(data: data))
        #expect(document.write(to: file, withOptions: [.userPasswordOption: password, .ownerPasswordOption: password]))
    } else {
        try data.write(to: file)
    }
    return file
}

struct PDFImportTests {
    /// A short PDF with no outline is one block of pages: one chapter (ticket 2.3.3).
    @Test func aPDFGoesOnTheShelfAsOneChapter() async throws {
        let folder = booksFolder()
        let book = try await PhoneBookImporter(booksFolder: folder).importBook(from: try makePDF(pages: 4, name: "Class notes.pdf"))

        #expect(book.id.hasPrefix("own-"))
        #expect(book.file.pathExtension == "pdf")
        // No title in the file: the picked file's name.
        #expect(book.title == "Class notes")

        let opened = try await ReadiumBookOpener().open(book.file)
        #expect(opened.format == .pdf)
        #expect(opened.pageCount == 4)
        #expect(opened.chapters.count == 1)
    }

    @Test func aLockedPDFIsNeverUnlocked() async throws {
        let folder = booksFolder()
        let locked = try makePDF(pages: 2, password: "secret")
        await #expect(throws: ImportError.protected) {
            try await PhoneBookImporter(booksFolder: folder).importBook(from: locked)
        }
        #expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
    }

    @Test func homeShowsThePickedNameAndNoChapter() async throws {
        let root = URL.temporaryDirectory.appending(path: "pdfshelf-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = root.appending(path: "Books", directoryHint: .isDirectory)
        _ = try await PhoneBookImporter(booksFolder: folder).importBook(from: try makePDF(pages: 3, name: "Class notes.pdf"))
        let shelf = PhoneBookShelf(
            booksFolder: folder,
            detailsFolder: root.appending(path: "Shelf", directoryHint: .isDirectory),
            places: ReadingPlaceStore(folder: root.appending(path: "Reading")),
            chapterStore: ChapterProgressStore(folder: root.appending(path: "Reading"))
        )
        let book = try #require(try await shelf.books().first)
        #expect(book.title == "Class notes")
        #expect(book.chapterText == nil)
        #expect(try await shelf.bookIDs() == [book.id])
    }
}

/// Opens a made-up PDF of 10 pages, with no outline.
private struct FakePDFOpener: BookOpener {
    func open(_ file: URL) async throws -> OpenedBook {
        OpenedBook(
            chapters: PDFChapters.chapters(outline: [], pageCount: 10),
            publication: nil,
            format: .pdf,
            pageCount: 10
        )
    }
}

@MainActor
struct PDFReaderModelTests {
    @Test func aPDFShowsItsPageAndChapter() async {
        let folder = URL.temporaryDirectory.appending(path: "pdfreader-\(UUID().uuidString)", directoryHint: .isDirectory)
        let reader = ReaderModel(
            book: FakeBookImporter.sampleBook,
            opener: FakePDFOpener(),
            places: ReadingPlaceStore(folder: folder),
            chapterStore: ChapterProgressStore(folder: folder)
        )
        await reader.open()
        #expect(reader.isPDF)
        #expect(reader.pageText == nil)

        reader.showedPage(3)
        reader.moved(to: ReadingPlace(
            href: "notes.pdf",
            locator: #"{"href":"notes.pdf","type":"application/pdf","locations":{"position":3,"progression":0.25}}"#
        ))
        #expect(reader.pageText == "Page 3 of 10")
        // One block, "Pages 1–10", and page 3 on screen counts as read (ticket 2.3.3).
        #expect(reader.chapterText == "Chapter 1 of 1")
        #expect(reader.bookProgress == 0.3)
        #expect(reader.reachedChapter == 1)
    }
}

struct OwnBookShelfTests {
    @Test func ownBooksCountTowardTheThree() {
        let two: Set<String> = ["gutenberg-2852", "own-3f9c0a1b2c3d4e5f"]
        #expect(!ShelfRule.isFullForOwnBook(onShelf: two, clubBooks: []))
        #expect(ShelfRule.isFullForOwnBook(onShelf: two.union(["gutenberg-244"]), clubBooks: []))
        // A club's book still doesn't count.
        #expect(!ShelfRule.isFullForOwnBook(onShelf: two.union(["gutenberg-244"]), clubBooks: ["gutenberg-244"]))
    }

    @Test func anOwnBookIsNotAClubBook() {
        let own = ShelfBook(id: "own-3f9c0a1b2c3d4e5f", title: "Mine", author: nil, file: .temporaryDirectory)
        #expect(own.isOwnBook)
        #expect(own.gutenbergID == nil)
        #expect(ClubBookChoice(own) == nil)
        #expect(own.coverID == 0x3f9c0a1b)
    }

    @Test func removingAnOwnBookSaysAddItAgain() {
        #expect(RemoveWords.text(clubBook: false, ownBook: true)
            == "It comes off this phone. Your place is saved, so you can add it again and carry on.")
    }
}

/// Says yes or no to adding a book, by how many books the shelf has.
private final class CountShelf: BookShelf {
    let ids: [String]
    init(_ ids: [String]) { self.ids = ids }
    func books() async throws -> [ShelfBook] { [] }
    func remove(_ book: ShelfBook) async throws {}
    func bookIDs() async throws -> [String] { ids }
}

@MainActor
struct FindBookOwnBookTests {
    private let full = ["gutenberg-2852", "gutenberg-1661", "own-3f9c0a1b2c3d4e5f"]

    private func model(
        shelf: [String] = [],
        importer: any BookImporter = FakeBookImporter()
    ) -> FindBookModel {
        let network = FakeNetworkStatus(isOnline: true)
        return FindBookModel(
            bookSearch: FakeBookSearch(),
            downloads: BookDownloads(downloader: FakeBookDownloader()),
            importer: importer,
            limit: ShelfLimit(
                membership: Membership(
                    store: FakeMembershipStore(),
                    defaults: UserDefaults(suiteName: "import-tests-\(UUID().uuidString)") ?? .standard
                ),
                shelf: CountShelf(shelf),
                network: network,
                clubBooks: { [] }
            )
        )
    }

    @Test func addOpensFilesWhenThereIsRoom() async {
        let model = model(shelf: ["gutenberg-2852"])
        await model.addOwnBook()
        #expect(model.isPickingFile)
        #expect(model.paywall == nil)
    }

    @Test func aFullShelfOpensThePaywallInstead() async throws {
        let model = model(shelf: full)
        await model.addOwnBook()
        #expect(!model.isPickingFile)
        let paywall = try #require(model.paywall)
        #expect(paywall.reason == .ownBook)
        #expect(paywall.showsRoomLine)

        model.closePaywall()
        #expect(!model.isPickingFile)
    }

    @Test func afterBuyingFilesOpens() async throws {
        let model = model(shelf: full)
        await model.addOwnBook()
        let paywall = try #require(model.paywall)
        await paywall.loadPrices()
        await paywall.buy()
        #expect(paywall.backTitle == "Back to Find a book")

        model.closePaywall()
        #expect(model.isPickingFile)
    }

    @Test func aPickedBookOpensInTheReader() async {
        let model = model()
        await model.picked(.success(URL(filePath: "/tmp/mine.epub")))
        #expect(model.bookToRead == FakeBookImporter.sampleBook)
        #expect(model.importFailure == nil)
    }

    @Test func aFileThatDidntOpenSaysSo() async {
        let model = model(importer: FakeBookImporter(result: .failure(.protected)))
        await model.picked(.success(URL(filePath: "/tmp/locked.epub")))
        #expect(model.bookToRead == nil)
        #expect(model.importFailure == .protected)

        // It goes away with the next try.
        await model.addOwnBook()
        #expect(model.importFailure == nil)
    }
}
