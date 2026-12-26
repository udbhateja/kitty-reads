import Foundation
import PDFKit
import ReadiumShared
import ReadiumStreamer
import Synchronization

/// Opens an EPUB or a PDF on the phone with Readium. Nothing goes to the internet.
struct ReadiumBookOpener: BookOpener {
    enum OpenError: Error {
        case notAFile
        case notAnEPUB
        /// Protected with DRM, or a PDF locked with a password. We never try to unlock those.
        case protected
    }

    func open(_ file: URL) async throws -> OpenedBook {
        guard let url = FileURL(url: file) else { throw OpenError.notAFile }
        // Readium only says it didn't open. Ask PDFKit, so the reader hears why.
        if BookFormat(file: file) == .pdf, PDFDocument(url: file)?.isLocked == true {
            throw OpenError.protected
        }

        let (assetRetriever, opener) = Self.makeOpener()
        let asset = try await assetRetriever.retrieve(url: url).get()
        let found = FoundChapters()
        let publication = try await opener.open(
            asset: asset,
            allowUserInteraction: false,
            onCreatePublication: BookPages.prepare(found: found)
        ).get()
        let format: BookFormat
        if publication.conforms(to: .epub) {
            format = .epub
        } else if publication.conforms(to: .pdf) {
            format = .pdf
        } else {
            throw OpenError.notAnEPUB
        }
        guard !publication.readingOrder.isEmpty else { throw OpenError.notAnEPUB }
        guard !publication.isRestricted else { throw OpenError.protected }
        guard let chapters = found.chapters.withLock({ $0 }) else { throw OpenError.notAnEPUB }

        return OpenedBook(
            chapters: chapters,
            publication: publication,
            scene: BookScene(subjects: publication.metadata.subjects.map(\.name)),
            format: format,
            pageCount: format == .pdf ? publication.metadata.numberOfPages : nil
        )
    }

    /// Readium's two pieces for opening a file. Home uses them too, for covers.
    nonisolated static func makeOpener() -> (AssetRetriever, PublicationOpener) {
        let httpClient = DefaultHTTPClient()
        let assetRetriever = AssetRetriever(httpClient: httpClient)
        let opener = PublicationOpener(parser: DefaultPublicationParser(
            httpClient: httpClient,
            assetRetriever: assetRetriever,
            pdfFactory: DefaultPDFDocumentFactory()
        ))
        return (assetRetriever, opener)
    }

    /// One way to write an href, so the reading order, the table of contents
    /// and the reader's place can be compared.
    nonisolated static func href(_ url: AnyURL) -> String {
        url.normalized.string
    }
}

/// The chapters `BookPages.prepare` found while Readium built the book.
private nonisolated final class FoundChapters: Sendable {
    let chapters = Mutex<BookChapters?>(nil)
}

/// Changes the book as Readium builds it, before the reader shows a page.
/// The EPUB file on the phone stays as it is.
private nonisolated enum BookPages {
    static func prepare(found: FoundChapters) -> Publication.Builder.Transform {
        { manifest, container, _ in
            // A PDF is one file of pages. Until Uday decides how a PDF gets chapters,
            // it is one chapter, whatever its outline says, and stays as it is.
            if manifest.metadata.conformsTo.contains(.pdf) {
                let pages = BookChapters(
                    readingOrder: manifest.readingOrder.map { ReadiumBookOpener.href($0.url()) },
                    tableOfContents: [],
                    bookTitle: manifest.metadata.title
                )
                found.chapters.withLock { $0 = pages }
                return
            }

            let chapters = BookChapters(
                readingOrder: manifest.readingOrder.map { ReadiumBookOpener.href($0.url()) },
                tableOfContents: manifest.tableOfContents.map {
                    BookChapters.Entry(title: $0.title ?? "", href: ReadiumBookOpener.href($0.url()))
                },
                bookTitle: manifest.metadata.title
            )
            found.chapters.withLock { $0 = chapters }

            // The book's own "Contents" page is left out of the pages, so paging
            // and jumps never land on it. It stays in the book's files.
            let hidden = chapters.hiddenFiles
            let isHidden = { (link: Link) in hidden.contains(ReadiumBookOpener.href(link.url())) }
            manifest.resources += manifest.readingOrder.filter(isHidden)
            manifest.readingOrder.removeAll(where: isHidden)

            // The book's own heading at the top of each chapter, under our big header.
            let starts = chapters.startFiles
            container = container.map { url, resource in
                guard starts.contains(ReadiumBookOpener.href(url)) else { return resource }
                return resource.map { BookHeading.hide(in: $0) }
            }
        }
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
