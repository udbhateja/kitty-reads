import Foundation
import ReadiumShared
import ReadiumStreamer

/// Opens an EPUB on the phone with Readium. Nothing goes to the internet.
struct ReadiumBookOpener: BookOpener {
    enum OpenError: Error {
        case notAFile
        case notAnEPUB
        /// Protected with DRM. We never try to unlock those.
        case protected
    }

    func open(_ file: URL) async throws -> OpenedBook {
        guard let url = FileURL(url: file) else { throw OpenError.notAFile }

        let httpClient = DefaultHTTPClient()
        let assetRetriever = AssetRetriever(httpClient: httpClient)
        let opener = PublicationOpener(parser: DefaultPublicationParser(
            httpClient: httpClient,
            assetRetriever: assetRetriever,
            pdfFactory: DefaultPDFDocumentFactory()
        ))

        let asset = try await assetRetriever.retrieve(url: url).get()
        let publication = try await opener.open(asset: asset, allowUserInteraction: false).get()
        guard publication.conforms(to: .epub), !publication.readingOrder.isEmpty else { throw OpenError.notAnEPUB }
        guard !publication.isRestricted else { throw OpenError.protected }

        let contents = try await publication.tableOfContents().get()
        let chapters = BookChapters(
            readingOrder: publication.readingOrder.map { Self.href($0.url()) },
            tableOfContents: contents.map { BookChapters.Entry(title: $0.title ?? "", href: Self.href($0.url())) },
            bookTitle: publication.metadata.title
        )
        return OpenedBook(chapters: chapters, publication: publication)
    }

    /// One way to write an href, so the reading order, the table of contents
    /// and the reader's place can be compared.
    static func href(_ url: AnyURL) -> String {
        url.normalized.string
    }
}

extension ReadingPlace {
    /// nil if Readium can't write the locator as JSON.
    init?(_ locator: Locator) {
        guard let json = try? locator.jsonString() else { return nil } // Only skips one save; the next page turn saves again.
        self.init(href: ReadiumBookOpener.href(locator.href), locator: json)
    }

    /// nil if the saved JSON is broken. The book then opens at the beginning.
    var readiumLocator: Locator? {
        try? Locator(jsonString: locator) // A broken place is not worth an error on screen.
    }
}
