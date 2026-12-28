import Foundation
import OSLog
import PDFKit
import ReadiumShared
import ReadiumStreamer
import Synchronization

/// Opens an EPUB or a PDF on the phone with Readium. Nothing goes to the internet.
struct ReadiumBookOpener: BookOpener {
    /// Each book's chapters, planned once (ticket 3.7).
    var plans = ChapterPlanStore()

    enum OpenError: Error {
        case notAFile
        case notAnEPUB
        /// Protected with DRM, or a PDF locked with a password. We never try to unlock those.
        case protected
    }

    func open(_ file: URL) async throws -> OpenedBook {
        guard let url = FileURL(url: file) else { throw OpenError.notAFile }
        // Readium only says it didn't open. Ask PDFKit, so the reader hears why.
        let pdf = BookFormat(file: file) == .pdf ? PDFDocument(url: file) : nil
        if pdf?.isLocked == true {
            throw OpenError.protected
        }

        let (assetRetriever, opener) = Self.makeOpener()
        let found = FoundChapters()
        var publication = try await opener.open(
            asset: assetRetriever.retrieve(url: url).get(),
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
        guard var chapters = found.chapters.withLock({ $0 }) else { throw OpenError.notAnEPUB }
        // A PDF's chapters come from its outline, or blocks of 15 pages (ticket 2.3.3).
        if format == .pdf, let pdf {
            chapters = PDFBook.chapters(of: pdf)
        }
        if format == .epub, let contents = found.contents.withLock({ $0 }) {
            let plan = await plan(for: file.deletingPathExtension().lastPathComponent, contents, file: file)
            let planned = BookChapters(readingOrder: contents.readingOrder, tableOfContents: contents.tableOfContents,
                                       bookTitle: contents.title, plan: plan.shown)
            // The plan can keep the "Contents" file in the reader, when a listed chapter starts
            // in it. Readium's pages were built without it, so build them again with it: the app
            // and Readium must count the same files (PR #6 review). Only such books pay for this.
            if planned.hiddenFiles != chapters.hiddenFiles {
                publication = try await opener.open(
                    asset: assetRetriever.retrieve(url: url).get(),
                    allowUserInteraction: false,
                    onCreatePublication: BookPages.prepare(found: FoundChapters(), hiding: planned.hiddenFiles)
                ).get()
            }
            chapters = planned
        }
        let pages = publication.readingOrder.map { Self.href($0.url()) }
        if format == .epub, pages != chapters.readerFiles {
            Self.log.fault("Readium's pages and the chapters count different files: \(pages.count) and \(chapters.readerFiles.count)")
        }

        return OpenedBook(
            chapters: chapters,
            publication: publication,
            scene: BookScene(subjects: publication.metadata.subjects.map(\.name)),
            format: format,
            pageCount: format == .pdf ? publication.metadata.numberOfPages : nil
        )
    }

    /// The book's saved plan, or a new one from its contents and pages, saved for next time.
    /// - Parameter id: the book's ID, its file's name, like "gutenberg-2852".
    private func plan(for id: String, _ contents: BookContents, file: URL) async -> ChapterPlan {
        if let saved = plans.plan(for: id, contents: contents) { return saved }
        let plan = await Self.plan(contents, file: file)
        do {
            try plans.save(plan, for: id, contents: contents)
        } catch {
            Self.log.error("Chapter plan for \(id, privacy: .public) not saved: \(error)")
        }
        return plan
    }

    /// Reads every page and counts its letters: a moment for a long book, so not on the main
    /// actor. A book opened on the main actor can't be handed over, so this opens it again.
    @concurrent
    private nonisolated static func plan(_ contents: BookContents, file: URL) async -> ChapterPlan {
        var pages: [String: PageText] = [:]
        var printed: String? // the book's own "Contents" page, the first in reading order
        let (assetRetriever, opener) = makeOpener()
        if let url = FileURL(url: file),
           case .success(let asset) = await assetRetriever.retrieve(url: url),
           case .success(let publication) = await opener.open(asset: asset, allowUserInteraction: false) {
            for href in contents.readingOrder where pages[href] == nil {
                guard let link = AnyURL(string: href), let resource = publication.get(link),
                      case .success(let data) = await resource.read() else { continue }
                let xhtml = String(decoding: data, as: UTF8.self)
                pages[href] = PageText(xhtml: xhtml)
                if printed == nil { printed = PrintedContents.text(in: xhtml) }
            }
        }
        var plan = ChapterPlanner(readingOrder: contents.readingOrder, tableOfContents: contents.tableOfContents,
                                  pages: pages, bookTitle: contents.title).plan
        if plan.source == .notSure {
            plan.bookTitle = contents.title
            plan.printedContents = printed
        }
        return plan
    }

    private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Reader")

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
    /// The contents as the book has them, for `ChapterPlanner`.
    let contents = Mutex<BookContents?>(nil)
}

/// Changes the book as Readium builds it, before the reader shows a page.
/// The EPUB file on the phone stays as it is.
private nonisolated enum BookPages {
    /// - Parameter hiding: the files to leave out of the pages, once the book's chapter plan
    ///   has said. nil: the files' own `BookChapters.hiddenFiles`.
    static func prepare(found: FoundChapters, hiding: Set<String>? = nil) -> Publication.Builder.Transform {
        { manifest, container, _ in
            // A PDF is one file of pages, and stays as it is. `ReadiumBookOpener.open` gives it
            // its chapters from PDFKit (ticket 2.3.3); this one chapter only says it opened.
            if manifest.metadata.conformsTo.contains(.pdf) {
                let pages = BookChapters(
                    readingOrder: manifest.readingOrder.map { ReadiumBookOpener.href($0.url()) },
                    tableOfContents: [],
                    bookTitle: manifest.metadata.title
                )
                found.chapters.withLock { $0 = pages }
                return
            }

            let contents = BookContents(
                readingOrder: manifest.readingOrder.map { ReadiumBookOpener.href($0.url()) },
                tableOfContents: manifest.tableOfContents.map(entry),
                title: manifest.metadata.title
            )
            // The chapter plan doesn't change which files these are, so they come
            // from the files alone, before it is read.
            let chapters = BookChapters(
                readingOrder: contents.readingOrder,
                tableOfContents: contents.tableOfContents,
                bookTitle: contents.title
            )
            found.chapters.withLock { $0 = chapters }
            found.contents.withLock { $0 = contents }

            // The book's own "Contents" page is left out of the pages, so paging
            // and jumps never land on it. It stays in the book's files.
            let hidden = hiding ?? chapters.hiddenFiles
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

    /// A contents entry with the entries under it, like the chapters of "VOLUME ONE".
    private static func entry(_ link: Link) -> BookChapters.Entry {
        BookChapters.Entry(
            title: link.title ?? "",
            href: ReadiumBookOpener.href(link.url()),
            children: link.children.isEmpty ? nil : link.children.map(entry)
        )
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
