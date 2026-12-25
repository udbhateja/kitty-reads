import Foundation
import Synchronization
import Testing
@testable import KittyReads

private let hound = FakeBookSearch.sample[0]
private let holmes = FakeBookSearch.sample[1]
private let scarlet = FakeBookSearch.sample[2]

@MainActor
struct BookDownloadsTests {
    @Test func checkFindsBooksOnThePhone() {
        let downloads = BookDownloads(downloader: FakeBookDownloader(onPhone: [scarlet.id]))
        downloads.check(FakeBookSearch.sample)
        #expect(downloads.state(of: scarlet) == .onPhone)
        #expect(downloads.state(of: hound) == .notOnPhone)
        #expect(downloads.fileURL(for: scarlet) != nil)
        #expect(downloads.fileURL(for: hound) == nil)
    }

    @Test func aBookRemovedOnHomeCanBeGotAgain() {
        let downloads = BookDownloads(downloader: FakeBookDownloader(onPhone: [scarlet.id]))
        downloads.check(FakeBookSearch.sample)

        downloads.removed(scarlet.id)

        #expect(downloads.state(of: scarlet) == .notOnPhone)
        #expect(downloads.fileURL(for: scarlet) == nil)
    }

    @Test func downloadEndsOnThePhone() async {
        let downloads = BookDownloads(downloader: FakeBookDownloader())
        await downloads.download(hound)
        #expect(downloads.state(of: hound) == .onPhone)
        #expect(downloads.fileURL(for: hound) != nil)
    }

    @Test func startShowsDownloadingAtOnce() {
        let downloads = BookDownloads(downloader: FakeBookDownloader(steps: [], delay: .seconds(5)))
        downloads.start(hound)
        #expect(downloads.state(of: hound) == .downloading(0))
        #expect(downloads.state(of: holmes) == .notOnPhone)
    }

    @Test func showsProgress() async throws {
        let downloads = BookDownloads(downloader: FakeBookDownloader(steps: [0.45], delay: .seconds(5)))
        downloads.start(hound)
        try await Task.sleep(for: .milliseconds(100))
        #expect(downloads.state(of: hound) == .downloading(0.45))
    }

    @Test func secondTapWhileDownloadingDoesNothing() async throws {
        let downloads = BookDownloads(downloader: FakeBookDownloader(steps: [0.45], delay: .seconds(5)))
        downloads.start(hound)
        try await Task.sleep(for: .milliseconds(100))
        downloads.start(hound)
        #expect(downloads.state(of: hound) == .downloading(0.45))
    }

    @Test func failureShowsFailed() async {
        let downloads = BookDownloads(downloader: FakeBookDownloader(error: .downloadFailed))
        await downloads.download(holmes)
        #expect(downloads.state(of: holmes) == .failed)
        #expect(downloads.fileURL(for: holmes) == nil)
    }

    @Test func offlineShowsFailedToo() async {
        let downloads = BookDownloads(downloader: FakeBookDownloader(error: .noInternet))
        await downloads.download(holmes)
        #expect(downloads.state(of: holmes) == .failed)
    }

    @Test func newSearchClearsTheFailure() async {
        let downloads = BookDownloads(downloader: FakeBookDownloader(error: .downloadFailed))
        await downloads.download(holmes)
        downloads.check([holmes])
        #expect(downloads.state(of: holmes) == .notOnPhone)
    }

    @Test func searchResultsShowWhatIsOnThePhone() async {
        let model = FindBookModel(
            bookSearch: FakeBookSearch(),
            downloads: BookDownloads(downloader: FakeBookDownloader(onPhone: [scarlet.id]))
        )
        await model.search(for: "doyle")
        #expect(model.downloads.state(of: scarlet) == .onPhone)
        #expect(model.downloads.state(of: hound) == .notOnPhone)
    }
}

/// Runs the real downloader against made-up answers. Never touches the internet.
struct GutenbergDownloaderTests {
    private let folder = URL.temporaryDirectory
        .appending(path: "BookTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func downloader() -> GutenbergDownloader {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return GutenbergDownloader(session: URLSession(configuration: configuration), folder: folder)
    }

    private func book(_ id: Int) -> GutenbergBook {
        GutenbergBook(id: id, title: "Test book \(id)", author: nil)
    }

    @Test func savesTheBook() async throws {
        let book = book(90_001)
        StubProtocol.answer(book, with: .ok(Data("PK\u{3}\u{4}fake epub".utf8)))
        let downloader = downloader()
        let progress = Mutex<[Double]>([])

        let saved = try await downloader.download(book) { value in progress.withLock { $0.append(value) } }

        #expect(saved == downloader.fileURL(for: book))
        #expect(downloader.isOnPhone(book))
        #expect(try Data(contentsOf: saved).prefix(2) == Data("PK".utf8))
        #expect(progress.withLock { $0.last } == 1)
        let backup = try folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(backup.isExcludedFromBackup == true)
    }

    @Test func reportsProgressAsItGoes() async throws {
        let book = book(90_006)
        let epub = Data("PK\u{3}\u{4}".utf8) + Data(repeating: 7, count: 40_000)
        StubProtocol.answer(book, with: .slow(epub, chunks: 4))
        let progress = Mutex<[Double]>([])

        _ = try await downloader().download(book) { value in progress.withLock { $0.append(value) } }

        let values = progress.withLock { $0 }
        #expect(values.first == 0)
        #expect(values.last == 1)
        #expect(values.contains { $0 > 0 && $0 < 1 })
    }

    @Test func refusesAnErrorPage() async {
        let book = book(90_002)
        StubProtocol.answer(book, with: .ok(Data("<html>Too many requests</html>".utf8)))
        let downloader = downloader()
        await #expect(throws: AppError.downloadFailed) {
            try await downloader.download(book) { _ in }
        }
        #expect(!downloader.isOnPhone(book))
    }

    @Test func refusesNotFound() async {
        let book = book(90_003)
        StubProtocol.answer(book, with: .status(404))
        let downloader = downloader()
        await #expect(throws: AppError.downloadFailed) {
            try await downloader.download(book) { _ in }
        }
        #expect(!downloader.isOnPhone(book))
    }

    @Test func offlineSaysNoInternet() async {
        let book = book(90_004)
        StubProtocol.answer(book, with: .fail(URLError(.notConnectedToInternet)))
        let downloader = downloader()
        await #expect(throws: AppError.noInternet) {
            try await downloader.download(book) { _ in }
        }
        #expect(!downloader.isOnPhone(book))
    }

    @Test func bookOnThePhoneNeedsNoInternet() async throws {
        let book = book(90_005)
        // No answer is set up, so any request would fail.
        let downloader = downloader()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("PK".utf8).write(to: downloader.fileURL(for: book))

        let saved = try await downloader.download(book) { _ in }
        #expect(saved == downloader.fileURL(for: book))
    }

    /// Ticket 2.2's "Done when": a downloaded book opens with no internet.
    @Test func downloadedBookOpensWithNoInternet() async throws {
        let book = book(90_007)
        // No answer is set up, so any request to Gutenberg fails as if offline.
        let downloader = downloader()
        let tinyBook = try #require(Bundle(for: StubProtocol.self).url(forResource: "tiny-book", withExtension: "epub"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: tinyBook, to: downloader.fileURL(for: book))

        let file = try await downloader.download(book) { _ in }
        let opened = try await ReadiumBookOpener().open(file)

        #expect(opened.publication != nil)
        #expect(opened.chapters.chapters.map(\.title) == ["Chapter One", "Chapter Two"])
    }
}

/// Answers requests with a made-up reply, picked by the book's address.
private nonisolated final class StubProtocol: URLProtocol {
    enum Reply: Sendable {
        case ok(Data)
        /// Sends the data in parts, with a short wait between them.
        case slow(Data, chunks: Int)
        case status(Int)
        case fail(URLError)
    }

    private static let replies = Mutex<[String: Reply]>([:])

    static func answer(_ book: GutenbergBook, with reply: Reply) {
        guard let url = book.epubURL else { return }
        replies.withLock { $0[url.absoluteString] = reply }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              let reply = Self.replies.withLock({ $0[url.absoluteString] })
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        switch reply {
        case .ok(let data):
            send(status: 200, data: data, url: url)
        case .slow(let data, let chunks):
            send(status: 200, data: data, url: url, chunks: chunks)
        case .status(let code):
            send(status: code, data: Data(), url: url)
        case .fail(let error):
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private func send(status: Int, data: Data, url: URL, chunks: Int = 1) {
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Length": "\(data.count)",
        ]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let size = max(1, data.count / max(1, chunks))
        var start = data.startIndex
        while start < data.endIndex {
            let end = min(start + size, data.endIndex)
            client?.urlProtocol(self, didLoad: data[start..<end])
            start = end
            if chunks > 1 { Thread.sleep(forTimeInterval: 0.05) }
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}
