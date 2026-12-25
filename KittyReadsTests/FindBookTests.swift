import Foundation
import Testing
@testable import KittyReads

/// A trimmed copy of a real Gutenberg OPDS search page (25 Dec 2026).
private let sampleFeed = """
<?xml version="1.0" encoding="utf-8"?>
<feed xmlns="http://www.w3.org/2005/Atom" xmlns:opds="http://opds-spec.org/2010/catalog">
<id>http://www.gutenberg.org/ebooks/search.opds/?query=doyle</id>
<title>Books: doyle</title>
<entry>
<id>https://www.gutenberg.org/ebooks/authors/search.opds/?query=doyle</id>
<title>Authors</title>
<content type="text">16 author names match your search.</content>
</entry>
<entry>
<id>https://www.gutenberg.org/ebooks/subjects/search.opds/?query=doyle</id>
<title>Subjects</title>
<content type="text">6 subject headings match your search.</content>
</entry>
<entry>
<id>https://www.gutenberg.org/ebooks/1661.opds</id>
<title>The Adventures of Sherlock Holmes</title>
<content type="text">Arthur Conan Doyle</content>
</entry>
<entry>
<id>https://www.gutenberg.org/ebooks/2852.opds</id>
<title>The Hound of the Baskervilles</title>
<content type="text">Arthur Conan Doyle</content>
</entry>
<entry>
<id>https://www.gutenberg.org/ebooks/2852.opds</id>
<title>The Hound of the Baskervilles</title>
<content type="text">Arthur Conan Doyle</content>
</entry>
<entry>
<id>https://www.gutenberg.org/ebooks/7.opds</id>
<title>The Mayflower Compact</title>
</entry>
</feed>
"""

struct OPDSSearchParserTests {
    @Test func readsBooksAndSkipsTheRest() throws {
        let books = try OPDSSearchParser.parse(Data(sampleFeed.utf8))
        #expect(books.map(\.id) == [1661, 2852, 7])
        #expect(books[0].title == "The Adventures of Sherlock Holmes")
        #expect(books[0].author == "Arthur Conan Doyle")
        #expect(books[2].author == nil)
    }

    @Test func brokenPageThrows() {
        #expect(throws: AppError.badReply) {
            try OPDSSearchParser.parse(Data("<feed><entry>".utf8))
        }
    }
}

@MainActor
private func makeModel(_ search: FakeBookSearch = FakeBookSearch()) -> FindBookModel {
    FindBookModel(bookSearch: search, downloads: BookDownloads(downloader: FakeBookDownloader()))
}

@MainActor
struct FindBookModelTests {
    @Test func startsEmpty() {
        let model = makeModel()
        #expect(model.phase == .start)
        #expect(!model.hasWords)
    }

    @Test func onlySpacesIsEmpty() {
        let model = makeModel()
        model.query = "   "
        #expect(!model.hasWords)
        model.submit()
        #expect(model.phase == .start)
    }

    @Test func showsResults() async {
        let model = makeModel()
        await model.search(for: "doyle")
        #expect(model.phase == .results(FakeBookSearch.sample))
    }

    @Test func showsNoResultsWithTheWords() async {
        let model = makeModel(FakeBookSearch(result: .success([])))
        await model.search(for: "zzqx")
        #expect(model.phase == .noResults(asked: "zzqx"))
    }

    @Test func showsOffline() async {
        let model = makeModel(FakeBookSearch(result: .failure(.noInternet)))
        await model.search(for: "doyle")
        #expect(model.phase == .offline)
    }

    @Test func showsFailed() async {
        let model = makeModel(FakeBookSearch(result: .failure(.server(status: 503))))
        await model.search(for: "doyle")
        #expect(model.phase == .failed)
    }

    @Test func submitShowsSearchingAtOnce() {
        let model = makeModel(FakeBookSearch(delay: .seconds(5)))
        model.query = " doyle "
        model.submit()
        #expect(model.isSearching)
        model.clear()
    }

    @Test func clearStopsTheSearch() async throws {
        let model = makeModel(FakeBookSearch(delay: .milliseconds(200)))
        model.query = "doyle"
        model.submit()
        model.clear()
        try await Task.sleep(for: .milliseconds(400))
        #expect(model.phase == .start)
        #expect(model.query.isEmpty)
    }

    @Test func readOpensTheReaderForABookOnThePhone() {
        let hound = FakeBookSearch.sample[0]
        let downloader = FakeBookDownloader(onPhone: [hound.id])
        let model = FindBookModel(bookSearch: FakeBookSearch(), downloads: BookDownloads(downloader: downloader))
        model.downloads.check([hound])

        model.read(hound)

        #expect(model.bookToRead == ReaderBook(id: "gutenberg-\(hound.id)", title: hound.title, file: downloader.fileURL(for: hound)))
    }

    @Test func readDoesNothingForABookNotOnThePhone() {
        let model = makeModel()
        model.downloads.check(FakeBookSearch.sample)
        model.read(FakeBookSearch.sample[0])
        #expect(model.bookToRead == nil)
    }
}

struct PaperCoverTests {
    @Test(arguments: [
        ("The Lost World", "L"),
        ("A Study in Scarlet", "S"),
        ("An Old Story", "O"),
        ("emma", "E"),
        ("\"Captains Courageous\"", "C"),
        ("The", "T"),
        ("Theodore", "T"),
    ])
    func letterSkipsSmallWords(title: String, letter: String) {
        #expect(PaperCover.letter(for: title) == letter)
    }
}
