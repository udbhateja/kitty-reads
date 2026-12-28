import Foundation
import NaturalLanguage
import PDFKit
import ReadiumShared
import ReadiumStreamer

/// Reads a book's text on the phone: an EPUB with Readium, a PDF with PDFKit.
/// Nothing goes to the internet.
///
/// Chapters are found the same way as in the reader (`BookChapters`, and `PDFBook` for a PDF),
/// so the chapter numbers here match the reader's `reachedChapter`.
nonisolated struct ReadiumBookTextLoader: BookTextLoader {
    enum LoadError: Error {
        case notAFile
        case notAnEPUB
        /// Protected with DRM, or a PDF locked with a password. We never try to unlock those.
        case protected
        /// The book has no text we can read.
        case noText
        /// A PDF with no page of words: every page is a picture (ticket 2.3.3).
        case scannedPDF
    }

    /// Takes a moment for a whole book, so it runs off the main actor.
    @concurrent
    func text(of file: URL) async throws -> BookText {
        if BookFormat(file: file) == .pdf {
            return try Self.pdfText(of: file)
        }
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

        let chapterTexts = BookText.chapters(from: paragraphs, chapters: chapters)
        guard !chapterTexts.isEmpty else { throw LoadError.noText }

        return BookText(
            title: publication.metadata.title ?? "",
            author: publication.metadata.authors.first?.name,
            language: Self.languageName(publication.metadata.languages.first),
            chapters: chapterTexts
        )
    }

    // MARK: PDFs (ticket 2.3.3)

    /// A PDF's text, from its pages with words, in the chapters the reader shows.
    /// Scanned pages are skipped: nothing goes to Document AI for the AI member.
    static func pdfText(of file: URL) throws -> BookText {
        guard let document = PDFDocument(url: file) else { throw LoadError.notAFile }
        guard !document.isLocked else { throw LoadError.protected }
        let pages = PDFBook.pageTexts(of: document)
        guard pages.contains(where: PDFText.hasWords) else { throw LoadError.scannedPDF }

        let chapters = PDFText.chapters(pages: pages, chapters: PDFBook.chapters(of: document))
        guard !chapters.isEmpty else { throw LoadError.noText }
        return BookText(
            title: PDFBook.title(of: document) ?? pickedName(of: file) ?? file.deletingPathExtension().lastPathComponent,
            author: PDFBook.author(of: document),
            language: languageName(language(of: chapters)),
            chapters: chapters
        )
    }

    /// The name of the file the reader picked, kept next to an own book with no title.
    private static func pickedName(of file: URL) -> String? {
        let id = file.deletingPathExtension().lastPathComponent
        // Only own books have one, so a missing file is normal.
        guard let data = try? Data(contentsOf: OwnBook.nameFile(for: id, in: file.deletingLastPathComponent())) else { return nil }
        let name = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// A PDF doesn't say its language, so it is told from the start of its text.
    /// translate-question puts each question into it, for the search.
    private static func language(of chapters: [ChapterText]) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(chapters.map(\.text).joined(separator: "\n\n").prefix(3000)))
        return recognizer.dominantLanguage?.rawValue
    }

    /// "en" becomes "English". English when the book doesn't say.
    static func languageName(_ code: String?) -> String {
        guard let code else { return "English" }
        return Locale(identifier: "en").localizedString(forLanguageCode: code) ?? "English"
    }
}
