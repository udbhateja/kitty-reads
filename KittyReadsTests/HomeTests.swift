import Foundation
import Testing
@testable import KittyReads

private nonisolated final class TestFiles {}

/// Folders for one test, with a books folder like the app's.
private struct Phone {
    let root = URL.temporaryDirectory.appending(path: "home-\(UUID().uuidString)", directoryHint: .isDirectory)
    var books: URL { root.appending(path: "Books", directoryHint: .isDirectory) }
    var details: URL { root.appending(path: "Shelf", directoryHint: .isDirectory) }
    var reading: URL { root.appending(path: "Reading", directoryHint: .isDirectory) }
    var places: ReadingPlaceStore { ReadingPlaceStore(folder: reading) }
    var chapters: ChapterProgressStore { ChapterProgressStore(folder: reading) }

    /// Puts an empty "downloaded" book on the phone, with the date it came.
    func add(_ id: String, downloaded: Date) throws {
        try FileManager.default.createDirectory(at: books, withIntermediateDirectories: true)
        let file = books.appending(path: "\(id).epub")
        try Data("PK".utf8).write(to: file)
        try FileManager.default.setAttributes(
            [.modificationDate: downloaded], ofItemAtPath: file.path(percentEncoded: false))
    }

    func shelf(_ reader: any BookDetailsReader) -> PhoneBookShelf {
        PhoneBookShelf(booksFolder: books, detailsFolder: details, reader: reader, places: places, chapterStore: chapters)
    }
}

/// Every book is the three-chapter sample book, with its file name in the title.
private final class FakeDetailsReader: BookDetailsReader {
    var cover: Data?
    /// Books that can't be opened, by ID.
    var broken: Set<String> = []
    private(set) var reads: [String] = []

    func read(_ file: URL) async throws -> (details: BookDetails, cover: Data?) {
        let id = file.deletingPathExtension().lastPathComponent
        reads.append(id)
        if broken.contains(id) { throw FakeBookOpener.Failed() }
        let details = BookDetails(title: "Title of \(id)", author: "An Author", chapters: FakeBookOpener.sampleChapters)
        return (details, cover)
    }
}

private func place(_ href: String, progression: Double) -> ReadingPlace {
    ReadingPlace(href: href, locator: #"{"locations":{"progression":\#(progression)}}"#)
}

struct BookShelfTests {
    @Test func theClubGetsTheFurthestChapterAndHowFarIntoIt() async throws {
        let phone = Phone()
        try phone.add("gutenberg-1", downloaded: .now)
        try await phone.chapters.save(ChapterProgress(reached: 2, open: 2), for: "gutenberg-1")
        try await phone.places.save(place("ch2.xhtml", progression: 0.4), for: "gutenberg-1")

        let found = try #require(await phone.shelf(FakeDetailsReader()).furthestPlace(inBook: "gutenberg-1"))

        #expect(found.chapter == 2)
        #expect(abs(found.progress - 0.4) < 0.0001)
    }

    @Test func goingBackStillGivesTheClubTheFurthestChapter() async throws {
        let phone = Phone()
        try phone.add("gutenberg-1", downloaded: .now)
        try await phone.chapters.save(ChapterProgress(reached: 3, open: 1), for: "gutenberg-1")
        try await phone.places.save(place("ch1.xhtml", progression: 0.7), for: "gutenberg-1")

        let found = try #require(await phone.shelf(FakeDetailsReader()).furthestPlace(inBook: "gutenberg-1"))

        #expect(found == FurthestPlace(chapter: 3, progress: 0))
    }

    @Test func aBookNeverOpenedGivesTheClubNothing() async throws {
        let phone = Phone()
        try phone.add("gutenberg-1", downloaded: .now)

        #expect(await phone.shelf(FakeDetailsReader()).furthestPlace(inBook: "gutenberg-1") == nil)
    }

    @Test func noBooksFolderMeansAnEmptyShelf() async throws {
        let shelf = Phone().shelf(FakeDetailsReader())
        #expect(try await shelf.books().isEmpty)
    }

    @Test func aNewBookStartsOnChapterOne() async throws {
        let phone = Phone()
        try phone.add("gutenberg-2852", downloaded: .now)

        let book = try #require(try await phone.shelf(FakeDetailsReader()).books().first)

        #expect(book.id == "gutenberg-2852")
        #expect(book.title == "Title of gutenberg-2852")
        #expect(book.author == "An Author")
        #expect(book.chapterText == "Chapter 1 of 3")
        #expect(book.progress == 0)
        #expect(book.coverID == 2852)
        #expect(book.cover == nil)
        #expect(book.readerBook.file == book.file)
    }

    @Test func theRowShowsWhereTheReaderIs() async throws {
        let phone = Phone()
        try phone.add("gutenberg-1", downloaded: .now)
        try await phone.chapters.save(ChapterProgress(reached: 3, open: 2), for: "gutenberg-1")
        try await phone.places.save(place("ch2.xhtml", progression: 0.5), for: "gutenberg-1")

        let book = try #require(try await phone.shelf(FakeDetailsReader()).books().first)

        #expect(book.chapterText == "Chapter 2 of 3")
        // One whole chapter and half of the second, out of three.
        #expect(abs(book.progress - 0.5) < 0.0001)
    }

    @Test func aPlaceInAnotherChapterCountsFromTheChapterStart() async throws {
        let phone = Phone()
        try phone.add("gutenberg-1", downloaded: .now)
        // Jumped to Chapter 3 from the list, and the page's place isn't saved yet.
        try await phone.chapters.save(ChapterProgress(reached: 3, open: 3), for: "gutenberg-1")
        try await phone.places.save(place("ch1.xhtml", progression: 0.9), for: "gutenberg-1")

        let book = try #require(try await phone.shelf(FakeDetailsReader()).books().first)

        #expect(abs(book.progress - 2.0 / 3) < 0.0001)
    }

    @Test func theBookReadOrAddedLastComesFirst() async throws {
        let phone = Phone()
        let yesterday = Date.now.addingTimeInterval(-86_400)
        try phone.add("gutenberg-1", downloaded: yesterday.addingTimeInterval(-20))
        try phone.add("gutenberg-2", downloaded: yesterday.addingTimeInterval(-10))
        try phone.add("gutenberg-3", downloaded: yesterday)
        let shelf = phone.shelf(FakeDetailsReader())
        #expect(try await shelf.books().map(\.id) == ["gutenberg-3", "gutenberg-2", "gutenberg-1"])

        // Reading the oldest one moves it to the top.
        try await phone.places.save(place("ch1.xhtml", progression: 0), for: "gutenberg-1")

        #expect(try await shelf.books().map(\.id) == ["gutenberg-1", "gutenberg-3", "gutenberg-2"])
    }

    @Test func eachBookIsReadOnlyOnce() async throws {
        let phone = Phone()
        try phone.add("gutenberg-1", downloaded: .now)
        let reader = FakeDetailsReader()
        reader.cover = Data("a picture".utf8)

        let first = try await phone.shelf(reader).books()
        // A new shelf, like after the app is closed.
        let second = try await phone.shelf(reader).books()

        #expect(reader.reads == ["gutenberg-1"])
        #expect(first == second)
        let cover = try #require(second.first?.cover)
        #expect(try Data(contentsOf: cover) == Data("a picture".utf8))
    }

    /// Details saved before the chapter rules changed count chapters the old way.
    @Test func detailsFromOlderRulesAreReadAgain() async throws {
        let phone = Phone()
        try phone.add("gutenberg-1", downloaded: .now)
        let old = BookDetails(title: "Old title", author: nil, chapters: FakeBookOpener.sampleChapters, rules: nil)
        try FileManager.default.createDirectory(at: phone.details, withIntermediateDirectories: true)
        try JSONEncoder().encode(old).write(to: phone.details.appending(path: "gutenberg-1.json"))
        let reader = FakeDetailsReader()

        let book = try #require(try await phone.shelf(reader).books().first)

        #expect(reader.reads == ["gutenberg-1"])
        #expect(book.title == "Title of gutenberg-1")
    }

    @Test func aRemovedBookKeepsItsPlaceForNextTime() async throws {
        let phone = Phone()
        try phone.add("gutenberg-1", downloaded: .now)
        try await phone.chapters.save(ChapterProgress(reached: 2, open: 2, finished: 1), for: "gutenberg-1")
        try await phone.places.save(place("ch2.xhtml", progression: 0.4), for: "gutenberg-1")
        let shelf = phone.shelf(FakeDetailsReader())
        let book = try #require(try await shelf.books().first)

        try await shelf.remove(book)

        #expect(try await shelf.books().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: book.file.path(percentEncoded: false)))
        #expect(try await phone.places.place(for: "gutenberg-1") == place("ch2.xhtml", progression: 0.4))
        #expect(try await phone.chapters.progress(for: "gutenberg-1") == ChapterProgress(reached: 2, open: 2, finished: 1))
        // The club still hears how far I am.
        let furthest = try #require(await shelf.furthestPlace(inBook: "gutenberg-1"))
        #expect(furthest.chapter == 2)
        #expect(abs(furthest.progress - 0.4) < 0.0001)

        // Getting it again puts me back where I was.
        try phone.add("gutenberg-1", downloaded: .now)
        let again = try #require(try await shelf.books().first)
        #expect(again.chapter == 2)
        #expect(again.progress == book.progress)
    }

    @Test func aBookGotAgainIsReadAgainAndComesFirst() async throws {
        let phone = Phone()
        try phone.add("gutenberg-1", downloaded: .distantPast)
        try phone.add("gutenberg-2", downloaded: Date(timeIntervalSinceNow: -60))
        try await phone.places.save(place("ch1.xhtml", progression: 0.1), for: "gutenberg-1")
        let reader = FakeDetailsReader()
        let shelf = phone.shelf(reader)
        _ = try await shelf.books()

        // A new file, later than what was saved about the old one.
        try phone.add("gutenberg-1", downloaded: Date(timeIntervalSinceNow: 60))
        let books = try await shelf.books()

        #expect(books.map(\.id) == ["gutenberg-1", "gutenberg-2"])
        #expect(reader.reads.filter { $0 == "gutenberg-1" }.count == 2)
        #expect(reader.reads.filter { $0 == "gutenberg-2" }.count == 1)
    }

    @Test func removingABookThatIsAlreadyGoneDoesNothing() async throws {
        let phone = Phone()
        let gone = ShelfBook(id: "gutenberg-1", title: "Gone", author: nil, file: phone.books.appending(path: "gutenberg-1.epub"))

        try await phone.shelf(FakeDetailsReader()).remove(gone)
    }

    @Test func aBookThatCantBeReadStaysOnTheShelf() async throws {
        let phone = Phone()
        try phone.add("gutenberg-1", downloaded: .now)
        let reader = FakeDetailsReader()
        reader.broken = ["gutenberg-1"]

        let book = try #require(try await phone.shelf(reader).books().first)

        #expect(book.title == "gutenberg-1")
        #expect(book.chapterText == nil)

        // It is tried again next time, not saved as broken.
        reader.broken = []
        #expect(try await phone.shelf(reader).books().first?.title == "Title of gutenberg-1")
    }

    @Test func readiumReadsTheTestBook() async throws {
        let file = try #require(Bundle(for: TestFiles.self).url(forResource: "three-chapter-book", withExtension: "epub"))

        let read = try await ReadiumBookDetailsReader().read(file)

        #expect(read.details.title == "The Three Rooms")
        #expect(read.details.author == "Test Author")
        #expect(read.details.chapters.count == 3)
        #expect(read.cover == nil)
        // What the shelf saves gives the same chapters back.
        let saved = try JSONEncoder().encode(read.details)
        #expect(try JSONDecoder().decode(BookDetails.self, from: saved) == read.details)
    }
}

// MARK: - Home

private struct FailingShelf: BookShelf {
    func books() async throws -> [ShelfBook] { throw CocoaError(.fileReadNoPermission) }
    func remove(_ book: ShelfBook) async throws {}
}

private final class ListShelf: BookShelf {
    var list: [ShelfBook] = []
    var removeFails = false

    init(list: [ShelfBook] = []) {
        self.list = list
    }

    func books() async throws -> [ShelfBook] { list }

    func remove(_ book: ShelfBook) async throws {
        if removeFails { throw CocoaError(.fileWriteNoPermission) }
        list.removeAll { $0.id == book.id }
    }
}

private func club(_ name: String) -> Club {
    Club(id: UUID(), name: name, inviteCode: "ABC234", bookTitle: "Emma",
         gutenbergID: 158, createdAt: Date(timeIntervalSince1970: 0))
}

private func members(_ count: Int) -> [ClubMember] {
    (0..<count).map { _ in
        ClubMember(userID: UUID(), name: "Asha", currentChapter: 1, chapterProgress: 0,
                   joinedAt: Date(timeIntervalSince1970: 0))
    }
}

private func cache() -> ClubCache {
    ClubCache(folder: URL.temporaryDirectory.appending(path: "home-clubs-\(UUID().uuidString)"))
}

struct HomeModelTests {
    private func home(
        shelf: any BookShelf = ListShelf(),
        service: FakeClubService = FakeClubService(myUserID: UUID()),
        cache: ClubCache = cache(),
        isOnline: Bool = true
    ) -> HomeModel {
        HomeModel(
            shelf: shelf,
            clubs: MyClubs(service: service, cache: cache),
            network: FakeNetworkStatus(isOnline: isOnline)
        )
    }

    @Test func showsTheBooksOnTheShelf() async {
        let book = ShelfBook(id: "gutenberg-158", title: "Emma", author: nil, file: URL.temporaryDirectory)
        let model = home(shelf: ListShelf(list: [book]))
        #expect(model.books == nil)

        await model.loadBooks()

        #expect(model.books == [book])
        #expect(!model.booksFailed)
    }

    @Test func removeItTakesTheBookOffHome() async {
        let book = ShelfBook(id: "gutenberg-1", title: "Emma", author: nil, file: URL.temporaryDirectory)
        let model = home(shelf: ListShelf(list: [book]))
        await model.loadBooks()

        await model.remove(book)

        #expect(model.books == [])
        #expect(!model.removeFailed)
    }

    @Test func saysWhenABookCantBeRemoved() async {
        let book = ShelfBook(id: "gutenberg-1", title: "Emma", author: nil, file: URL.temporaryDirectory)
        let shelf = ListShelf(list: [book])
        shelf.removeFails = true
        let model = home(shelf: shelf)
        await model.loadBooks()

        await model.remove(book)

        #expect(model.books == [book])
        #expect(model.removeFailed)
    }

    /// Ticket 4.10: the strip doesn't wait for the next remove to go away.
    @Test func leavingHomeClearsTheRemoveError() async {
        let book = ShelfBook(id: "gutenberg-1", title: "Emma", author: nil, file: URL.temporaryDirectory)
        let shelf = ListShelf(list: [book])
        shelf.removeFails = true
        let model = home(shelf: shelf)
        await model.loadBooks()
        await model.remove(book)

        model.leave()

        #expect(!model.removeFailed)
        #expect(model.books == [book])
    }

    @Test func theRemoveMessageNamesTheClubOnlyForItsBook() {
        #expect(!RemoveWords.text(clubBook: false).contains("Get the book"))
        #expect(RemoveWords.text(clubBook: true).hasSuffix("Your club will show “Get the book” again."))
    }

    @Test func saysWhenTheShelfCantBeRead() async {
        let model = home(shelf: FailingShelf())

        await model.loadBooks()

        #expect(model.booksFailed)
    }

    @Test func showsMyClubsWithTheirMemberCounts() async {
        let sunday = club("Sunday Kitty")
        let service = FakeClubService(myUserID: UUID(), clubs: [sunday], members: members(5))
        let model = home(service: service)

        await model.loadClubs()

        #expect(model.clubs.clubs == [sunday])
        #expect(model.clubs.memberCounts[sunday.id] == 5)
        #expect(!model.showsOfflineStrip)
        #expect(!model.showsClubsError)
    }

    @Test func offlineKeepsTheClubsFromLastTime() async {
        let sunday = club("Sunday Kitty")
        let saved = cache()
        let online = FakeClubService(myUserID: UUID(), clubs: [sunday], members: members(5))
        await home(service: online, cache: saved).loadClubs()

        let model = home(service: FakeClubService(myUserID: UUID(), error: .noInternet), cache: saved)
        await model.loadClubs()

        #expect(model.clubs.clubs == [sunday])
        #expect(model.clubs.memberCounts[sunday.id] == 5)
        #expect(model.showsOfflineStrip)
        #expect(!model.showsClubsError)
    }

    @Test func theOfflineStripShowsAsSoonAsThePhoneIsOffline() {
        #expect(home(isOnline: false).showsOfflineStrip)
    }

    @Test func otherProblemsSayThatDidntWorkAndCanBeTriedAgain() async {
        let service = FakeClubService(myUserID: UUID(), error: .server(status: 500))
        let model = home(service: service)

        await model.loadClubs()

        #expect(model.showsClubsError)
        #expect(!model.showsOfflineStrip)

        await service.setError(nil)
        await model.loadClubs()

        #expect(!model.showsClubsError)
    }

    @Test func leavingHomeWhileLoadingShowsNoProblem() async {
        let model = home(service: FakeClubService(myUserID: UUID(), error: .server(status: nil)))

        let task = Task { await model.loadClubs() }
        task.cancel()
        await task.value

        #expect(!model.showsClubsError)
    }
}

// MARK: - Swiping a book row

struct RowSwipeTests {
    @Test(arguments: [
        (false, -20.0, -20.0, false), // barely moved: closes again
        (false, -60.0, -60.0, true),
        (false, -500.0, -84.0, true), // a long swipe stops at "Remove"
        (false, 40.0, 0.0, false), // never to the right
        (true, 30.0, -54.0, true),
        (true, 60.0, -24.0, false), // swiped back
    ])
    func rowFollowsTheFingerAndSettles(isOpen: Bool, drag: CGFloat, offset: CGFloat, stays: Bool) {
        #expect(RowSwipe.offset(isOpen: isOpen, drag: drag) == offset)
        #expect(RowSwipe.staysOpen(isOpen: isOpen, drag: drag) == stays)
    }
}
