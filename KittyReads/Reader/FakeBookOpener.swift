import Foundation

/// For previews and tests. Opens a made-up book with no pages to show.
struct FakeBookOpener: BookOpener {
    /// Thrown instead of opening, when `fails` is true.
    struct Failed: Error {}

    var chapters = FakeBookOpener.sampleChapters
    var fails = false
    /// Waits this long before it opens or fails.
    var delay: Duration = .zero

    func open(_ file: URL) async throws -> OpenedBook {
        if delay > .zero {
            try await Task.sleep(for: delay)
        }
        if fails { throw Failed() }
        return OpenedBook(chapters: chapters, publication: nil)
    }

    static let sampleBook = ReaderBook(
        id: "gutenberg-2852",
        title: "The Hound of the Baskervilles",
        file: URL.temporaryDirectory.appending(path: "fake-2852.epub", directoryHint: .notDirectory)
    )

    /// Cover, title page, contents, three chapters, license.
    static let sampleChapters = BookChapters(
        readingOrder: ["cover.xhtml", "title.xhtml", "contents.xhtml", "ch1.xhtml", "ch2.xhtml", "ch3.xhtml", "license.xhtml"],
        tableOfContents: [
            .init(title: "The Hound of the Baskervilles", href: "title.xhtml#top"),
            .init(title: "Contents", href: "contents.xhtml"),
            .init(title: "Chapter 1. Mr. Sherlock Holmes", href: "ch1.xhtml#c1"),
            .init(title: "Chapter 2. The Curse of the Baskervilles", href: "ch2.xhtml#c2"),
            .init(title: "Chapter 3. The Problem", href: "ch3.xhtml#c3"),
            .init(title: "THE FULL PROJECT GUTENBERG™ LICENSE", href: "license.xhtml#pg-footer-heading"),
        ],
        bookTitle: "The Hound of the Baskervilles"
    )
}
