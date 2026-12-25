import Foundation
import ReadiumShared
import ReadiumStreamer

/// Reads a downloaded EPUB's text with Readium, on the phone. Nothing goes to the internet.
///
/// Chapters are found the same way as in the reader (`BookChapters`), so the
/// chapter numbers here match the reader's `reachedChapter`.
nonisolated struct ReadiumBookTextLoader: BookTextLoader {
    enum LoadError: Error {
        case notAFile
        case notAnEPUB
        /// Protected with DRM. We never try to unlock those.
        case protected
        /// The book has no text we can read.
        case noText
    }

    /// Takes a moment for a whole book, so it runs off the main actor.
    @concurrent
    func text(of file: URL) async throws -> BookText {
        guard let url = FileURL(url: file) else { throw LoadError.notAFile }

        let httpClient = DefaultHTTPClient()
        let assetRetriever = AssetRetriever(httpClient: httpClient)
        let opener = PublicationOpener(parser: DefaultPublicationParser(
            httpClient: httpClient,
            assetRetriever: assetRetriever,
            pdfFactory: DefaultPDFDocumentFactory()
        ))
        let asset = try await assetRetriever.retrieve(url: url).get()
        let publication = try await opener.open(asset: asset, allowUserInteraction: false).get()
        guard publication.conforms(to: .epub), !publication.readingOrder.isEmpty else { throw LoadError.notAnEPUB }
        guard !publication.isRestricted else { throw LoadError.protected }

        // Hrefs written the same way as `ReadiumBookOpener.href(_:)`.
        let readingOrder = publication.readingOrder.map { $0.url().normalized.string }
        let contents = try await publication.tableOfContents().get()
        let chapters = BookChapters(
            readingOrder: readingOrder,
            tableOfContents: contents.map { BookChapters.Entry(title: $0.title ?? "", href: $0.url().normalized.string) },
            bookTitle: publication.metadata.title
        )

        // Readium gives the text one block at a time: a paragraph, a heading, a line of a poem.
        guard let content = publication.content() else { throw LoadError.noText }
        let iterator = content.iterator()
        var paragraphs: [BookText.Paragraph] = []
        while let element = try await iterator.next() {
            try Task.checkCancellation()
            guard let element = element as? TextContentElement, let text = element.text, !text.isEmpty else { continue }
            paragraphs.append(BookText.Paragraph(
                file: element.locator.href.normalized.string,
                text: text,
                selector: element.locator.locations.cssSelector
            ))
        }

        let chapterTexts = BookText.chapters(from: paragraphs, readingOrder: readingOrder, chapters: chapters)
        guard !chapterTexts.isEmpty else { throw LoadError.noText }

        return BookText(
            title: publication.metadata.title ?? "",
            author: publication.metadata.authors.first?.name,
            language: Self.languageName(publication.metadata.languages.first),
            chapters: chapterTexts
        )
    }

    /// "en" becomes "English". English when the book doesn't say.
    static func languageName(_ code: String?) -> String {
        guard let code else { return "English" }
        return Locale(identifier: "en").localizedString(forLanguageCode: code) ?? "English"
    }
}
