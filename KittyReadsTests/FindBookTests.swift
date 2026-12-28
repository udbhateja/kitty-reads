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

/// The speaker icon Gutenberg puts on audiobooks, copied from a real search page (25 Dec 2026).
private let speakerIcon = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABGdBTUEAAK/INwWK6QAAAAZiS0dEAP8A/wD/oL2nkwAAAAlwSFlzAAAASAAAAEgARslrPgAABNtJREFUeNq1lUtsXFcZx3/n3HMfc+dhz9gZ221tx00ndjMpad00pkJASUBJhITaRm0WrYooRQJVapUNRSKqWFRiw2vRIIEEEhISDwkFdQGqgkhoQlqJGpOkSWgaT1rnMZ5x/Zj33Ln3nsPCuCBV1Gz6rc7R9z+/xf97HGGM4eMIValUmJub21xpJcAfB+QkuhvSuVHCRGD0h6TDw8Nw/PjxzaHShYmvYk9/7+kDX365sW3/yyuk7/4syPW8bWNNFbESaQAOHz68kflIKgwfRPrje780bR3bWyR15NBwNjn6hZfwPEcVdqDG7hR23+DUyPQXpe1lNl5tErk9kCpMfv3w7l9u7W94tq0YzjnMTO94ADdXcAZGxkbGHzSelfQ8P/f85CefQrn+JuDkNui/d3BssvirR/aOjSTciLGxPFJKPrVryMUbud9Vya0pO3doKLXtnJLOeC63/aGtUwc/AuwMQu6BRDI//pNvvfD4feWFKyhbopRFJpOkMJ5G4e9ibfWvtuUevC09NWpL5xdKqKP96dH/AbZ8yO2WKj30nQPPPPPIyIDHe+9eQwgBgO8nGMr5+InMaLh4I1bSftW3M0/nErdfEkLmbelu/y+wXAe6Q9C/C+nlvrLnyWePNNWgWFszlG/d/EBp24qU75BI+gNhuyYd4Z2VQn0+4+ZDIcQ5KeTnJJa34SVkpyWZuzPYfY/tePQbP+y7o2CfvgD9Cc3qSpPLl+fRWmNZFo6j8D07HYddyzJiRQhpp5zcsEBeAVlUSNfCHXjY3bLt06nxXTMDEzt3Tt6zM5UfHeO1y5DPQdqDQmEH0/dNMTt7lomJCUDgKhxjtFCoQCAajvIHLWEvAZMKHT/4mW//+rdbRiekBWgNrgVvlyHfD5YEAfR6MdlsnkqlCrDutw43xk4DoUDYCLqApUA79477XI+gp0EIMAay6fWzEBAZaDRbzM//x2etNUHQ7AohNEJYgK9N3DbGpIGeIu7dLCarcSscko3e+kLSsSbhWsD6vRWCNoarV0uk0ymMgTCMaTfXVqW041jolDHG70aNsjbhbcAtCZSunDu31Cd79JpdgnqHVrVO1AkI2wG9ZpflhqbRanL+/GlmZmbQWtNstenWl8u2lzIh4e2GeKkevF8zxhQN+k2FIPzj73938qnC/ifeuFhDhzFBq0vmjgEkhjjSvOelcdM+948VcV2HKIqpLq3Sbi6/428Zohd39ke695tadzHt231TWsenFCbm0t9e/f6Pvvlofq0Rx1pHba2jtpW9666BwhN7PJ2Uf1/OUhy9E9m7BkAQBMyX3tWh7vzDGhlNRTos1oOlI7Wgus9T6ZO9uL2swEDcnVucP3Pg33UxgIlW5vxbN08/b2UffuH9C/f0feLobky1tO55s8Obs7PLOPKt2JYP9eLODxZq53u+nT0UxsHR8uLcxkibjZbRH1QM2nQXvxuXf7qvXjv2+uVrq6YbOdTrLZZXa7xx9i9nMLoSRK0TK91b/1zrVvaFuvezhdKfry9ee/3/2cd6lvalfX/6+ddefKu01i6XVzlx4kS7urhwjKAbBfOXgqWLpwjizul65Z3Xrl/4A8ZolJQS13U3o3eiVvWlk6/8+MzCxe3PlUpXX3Ec+xQAjRoohazcaDWrFRzHxrZtxMf1mf4LoBYNvnh+5S0AAAAZdEVYdFNvZnR3YXJlAEFkb2JlIEltYWdlUmVhZHlxyWU8AAAAAElFTkSuQmCC"

/// Trimmed from real search pages for "study in scarlet" and "alice wonderland" (25 Dec 2026).
private let feedWithAudiobooks = """
<?xml version="1.0" encoding="utf-8"?>
<feed xmlns="http://www.w3.org/2005/Atom" xmlns:opds="http://opds-spec.org/2010/catalog">
<entry>
<id>https://www.gutenberg.org/ebooks/244.opds</id>
<title>A Study in Scarlet</title>
<content type="text">Arthur Conan Doyle</content>
<link type="application/atom+xml;profile=opds-catalog" rel="subsection" href="/ebooks/244.opds"/>
<link type="image/png" rel="http://opds-spec.org/image/thumbnail" href="data:image/png;base64,iVBORw0KGgo="/>
</entry>
<entry>
<id>https://www.gutenberg.org/ebooks/9556.opds</id>
<title>A Study in Scarlet</title>
<content type="text">Arthur Conan Doyle</content>
<link type="application/atom+xml;profile=opds-catalog" rel="subsection" href="/ebooks/9556.opds"/>
<link type="image/png" rel="http://opds-spec.org/image/thumbnail" href="\(speakerIcon)"/>
</entry>
<entry>
<id>https://www.gutenberg.org/ebooks/77812.opds</id>
<title>Master tales of mystery, Volume 2 (of 3)</title>
<content type="text">234 downloads</content>
</entry>
<entry>
<id>https://www.gutenberg.org/ebooks/10643.opds</id>
<title>The World's Greatest Books — Volume 02 — Fiction</title>
<content type="text">1,081 downloads</content>
</entry>
<entry>
<id>https://www.gutenberg.org/ebooks/90001.opds</id>
<title>A Little Known Book</title>
<content type="text">1 download</content>
</entry>
</feed>
"""

struct OPDSSearchParserTests {
    @Test func skipsAudiobooks() throws {
        let books = try OPDSSearchParser.parse(Data(feedWithAudiobooks.utf8))
        #expect(books.map(\.id) == [244, 77812, 10643, 90001])
    }

    @Test func downloadCountIsNotAnAuthor() throws {
        let books = try OPDSSearchParser.parse(Data(feedWithAudiobooks.utf8))
        #expect(books[0].author == "Arthur Conan Doyle")
        #expect(books.dropFirst().allSatisfy { $0.author == nil })
    }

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

    /// "Try “Jane Austen”…": a tapped example goes in the field and runs its search (ticket 3.9).
    @Test func aTappedExampleSearchesForIt() async throws {
        let model = makeModel(FakeBookSearch(delay: .milliseconds(100)))
        model.search(example: "Jane Austen")
        #expect(model.query == "Jane Austen")
        #expect(model.isSearching)
        for _ in 0..<100 where model.isSearching {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(model.phase == .results(FakeBookSearch.sample))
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

        #expect(model.bookToRead == ReaderBook(id: "gutenberg-\(hound.id)", title: hound.title, file: downloader.fileURL(for: hound), author: hound.author))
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

/// The examples before a search are links that run their search (ticket 3.9).
struct SearchExampleTests {
    @Test func theHintReadsAsBefore() {
        #expect(String(SearchExample.hint.characters)
            == "Try “Jane Austen” or “Sherlock Holmes”. Books come from Project Gutenberg.")
    }

    @Test func eachExampleIsALinkToItsSearch() throws {
        let links = SearchExample.hint.runs.compactMap { run -> (String, URL)? in
            guard let url = run.link else { return nil }
            return (String(SearchExample.hint[run.range].characters), url)
        }
        #expect(links.map(\.0) == ["Jane Austen", "Sherlock Holmes"])
        for (words, url) in links {
            #expect(SearchExample.words(in: url) == words)
        }
    }

    @Test func otherLinksAreNotExamples() throws {
        #expect(SearchExample.words(in: try #require(URL(string: "https://www.gutenberg.org"))) == nil)
        #expect(SearchExample.words(in: try #require(SearchExample.url(for: "Dracula"))) == nil)
    }
}
