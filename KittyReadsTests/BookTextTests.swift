import Foundation
import Testing
@testable import KittyReads

/// The test book `three-chapter-book.epub`: a title page with Gutenberg's start line,
/// "Contents" (which names Chapter 3), Chapters 1 to 3, and the license.
/// Words only Chapter 3 has: poisoner, poison, Kesh, gardener.
nonisolated enum ThreeChapterBook {
    static var file: URL {
        get throws {
            try #require(Bundle(for: Marker.self).url(forResource: "three-chapter-book", withExtension: "epub"))
        }
    }

    static let chapter3Words = ["poisoner", "poison", "kesh", "gardener", "unmasked"]

    private nonisolated final class Marker {}
}

struct ReadiumBookTextLoaderTests {
    @Test func readsTheStoryChaptersOnly() async throws {
        let book = try await ReadiumBookTextLoader().text(of: ThreeChapterBook.file)

        #expect(book.title == "The Three Rooms")
        #expect(book.author == "Test Author")
        #expect(book.language == "English")
        #expect(book.chapters.map(\.chapter) == [1, 2, 3])

        let chapter1 = try #require(book.chapters.first).text
        // The chapter's title is left out, so it isn't glued to the first sentence.
        #expect(chapter1.hasPrefix("Mira carried a brass lantern into the first room."))
        // One paragraph per block, split by a blank line, with the book's line breaks gone.
        #expect(chapter1.components(separatedBy: "\n\n").count == 4)
        #expect(!chapter1.contains("\n "))

        #expect(book.chapters[1].text.contains("Arun was playing the violin"))
        #expect(book.chapters[2].text.contains("The poisoner was the gardener, Kesh."))
    }

    @Test func leavesOutTitlePageContentsAndLicense() async throws {
        let book = try await ReadiumBookTextLoader().text(of: ThreeChapterBook.file)
        let all = book.chapters.map(\.text).joined(separator: "\n\n")

        #expect(!all.contains("Contents"))
        #expect(!book.chapters[0].text.localizedCaseInsensitiveContains("poisoner"))
        #expect(!book.chapters[1].text.localizedCaseInsensitiveContains("poisoner"))
        #expect(!all.localizedCaseInsensitiveContains("gutenberg"))
        #expect(!all.contains("made-up book for tests"))
        #expect(!all.contains("trademark"))
    }

    @Test func turnsAwayAFileThatIsNotABook() async throws {
        let file = URL.temporaryDirectory.appending(path: "not-a-book-\(UUID()).epub", directoryHint: .notDirectory)
        try Data("PK".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) } // Only a temporary file.

        await #expect(throws: (any Error).self) {
            try await ReadiumBookTextLoader().text(of: file)
        }
    }

    @Test(arguments: [("en", "English"), ("hi", "Hindi"), (nil, "English")])
    func languageHasItsName(code: String?, name: String) {
        #expect(ReadiumBookTextLoader.languageName(code) == name)
    }
}

/// The rules for which text goes into which chapter, with plain strings.
struct BookTextChaptersTests {
    private let readingOrder = ["cover.xhtml", "title.xhtml", "contents.xhtml", "ch1.xhtml", "ch2.xhtml", "ch2b.xhtml", "license.xhtml"]

    private var chapters: BookChapters {
        BookChapters(
            readingOrder: readingOrder,
            tableOfContents: [
                .init(title: "A Book", href: "title.xhtml"),
                .init(title: "Contents", href: "contents.xhtml"),
                .init(title: "Chapter 1", href: "ch1.xhtml#c1"),
                .init(title: "Chapter 2", href: "ch2.xhtml#c2"),
                .init(title: "THE FULL PROJECT GUTENBERG™ LICENSE", href: "license.xhtml#pg-footer-heading"),
            ],
            bookTitle: "A Book"
        )
    }

    private func paragraph(_ file: String, _ text: String) -> BookText.Paragraph {
        BookText.Paragraph(file: file, text: text)
    }

    @Test func groupsParagraphsByChapter() {
        let result = BookText.chapters(
            from: [
                paragraph("cover.xhtml", "A Book"),
                paragraph("title.xhtml", "*** START OF THE PROJECT GUTENBERG EBOOK A BOOK ***"),
                paragraph("title.xhtml", "A Book"),
                paragraph("contents.xhtml", "Chapter 2. The Secret Ending"),
                paragraph("ch1.xhtml", "One."),
                paragraph("ch1.xhtml", "  Two.  "),
                paragraph("ch2.xhtml", "Three."),
                // A file with no entry of its own belongs to the chapter before it.
                paragraph("ch2b.xhtml", "Four."),
                paragraph("license.xhtml", "*** END OF THE PROJECT GUTENBERG EBOOK A BOOK ***"),
                paragraph("license.xhtml", "THE FULL PROJECT GUTENBERG™ LICENSE"),
                paragraph("license.xhtml", "Please read this."),
            ],
            chapters: chapters
        )

        #expect(result == [
            ChapterText(chapter: 1, text: "One.\n\nTwo."),
            ChapterText(chapter: 2, text: "Three.\n\nFour."),
        ])
    }

    @Test func licenseHeadingBeforeTheEndLineIsLeftOut() {
        let result = BookText.chapters(
            from: [
                paragraph("ch2.xhtml", "The end of the story."),
                paragraph("ch2.xhtml", "THE FULL PROJECT GUTENBERG™ LICENSE"),
                paragraph("ch2.xhtml", "*** END OF THIS PROJECT GUTENBERG EBOOK A BOOK ***"),
                paragraph("ch2.xhtml", "Section 1. General terms."),
            ],
            chapters: chapters
        )
        #expect(result == [ChapterText(chapter: 2, text: "The end of the story.")])
    }

    @Test func bookWithoutGutenbergLinesKeepsAllItsChapters() {
        let result = BookText.chapters(
            from: [paragraph("ch1.xhtml", "One."), paragraph("ch2.xhtml#part", "Two.")],
            chapters: chapters
        )
        #expect(result.map(\.chapter) == [1, 2])
    }

    @Test func fileNotInTheBookIsSkipped() {
        let result = BookText.chapters(
            from: [paragraph("ch1.xhtml", "One."), paragraph("other.xhtml", "Not part of the book.")],
            chapters: chapters
        )
        #expect(result == [ChapterText(chapter: 1, text: "One.")])
    }

    private func paragraph(_ file: String, _ text: String, _ selector: String) -> BookText.Paragraph {
        BookText.Paragraph(file: file, text: text, selector: selector)
    }

    @Test func leavesOutTheChaptersTitle() {
        let chapters = BookChapters(
            readingOrder: ["h-3.xhtml"],
            tableOfContents: [.init(title: "Chapter 1. Mr. Sherlock Holmes", href: "h-3.xhtml#chap01")],
            bookTitle: nil
        )
        // The title in one piece, as Gutenberg writes it, or split in two. Its marks may differ.
        for title in [["Chapter 1.\nMr. Sherlock Holmes"], ["CHAPTER 1", "Mr. Sherlock Holmes"]] {
            let result = BookText.chapters(
                from: (title + ["Mr. Sherlock Holmes, who was usually very late."]).map { paragraph("h-3.xhtml", $0) },
                chapters: chapters
            )
            #expect(result == [ChapterText(chapter: 1, text: "Mr. Sherlock Holmes, who was usually very late.")])
        }
    }

    /// A heading the contents don't name, such as a sub-title, is left out at the start only.
    @Test func leavesOutHeadingsAtTheChaptersStartOnly() {
        let chapters = BookChapters(
            readingOrder: ["a.xhtml"],
            tableOfContents: [.init(title: "I.", href: "a.xhtml#c1")],
            bookTitle: nil
        )
        let result = BookText.chapters(
            from: [
                paragraph("a.xhtml", "I.", "#c1"),
                paragraph("a.xhtml", "A Scandal", "#c1-box > h3:nth-child(2)"),
                paragraph("a.xhtml", "She is the woman.", "#c1-box > p"),
                paragraph("a.xhtml", "A Letter", "#c1-box > h3:nth-child(4)"),
            ],
            chapters: chapters
        )
        #expect(result == [ChapterText(chapter: 1, text: "She is the woman.\n\nA Letter")])
    }

    /// Pride and Prejudice's preface tells the story, and shares a file with Chapter I.
    @Test func dropsTheHeadingsInsideAFileThatHoldsSeveralChapters() {
        let chapters = BookChapters(
            readingOrder: ["h-0.xhtml"],
            tableOfContents: [
                .init(title: "Chapter I.", href: "h-0.xhtml#c1"),
                .init(title: "A ball. CHAPTER II.", href: "h-0.xhtml#c2"),
            ],
            bookTitle: nil
        )
        let paragraphs = [
            paragraph("h-0.xhtml", "Chapter I.", "#c1"),
            paragraph("h-0.xhtml", "It is a truth.", "html > body > p"),
            paragraph("h-0.xhtml", "A ball.\nCHAPTER II.", "#c2"),
            paragraph("h-0.xhtml", "Mr. Bennet called.", "html > body > p:nth-child(4)"),
        ]

        let result = BookText.chapters(from: paragraphs, chapters: chapters)

        #expect(result == [ChapterText(chapter: 1, holdsSeveral: true, text: "It is a truth.\n\nMr. Bennet called.")])
    }

    @Test func startsAtTheFirstChaptersHeadingWhenFrontMatterSharesItsFile() {
        let readingOrder = ["h-0.xhtml", "h-1.xhtml"]
        let chapters = BookChapters(
            readingOrder: readingOrder,
            tableOfContents: [
                .init(title: "A Book", href: "h-0.xhtml#title"),
                .init(title: "Chapter I.", href: "h-0.xhtml#c1"),
                .init(title: "Chapter XI.", href: "h-1.xhtml#c11"),
            ],
            bookTitle: "A Book"
        )
        let paragraphs = [
            paragraph("h-0.xhtml", "A Book", "#title"),
            paragraph("h-0.xhtml", "In the end they marry.", "html > body > p"),
            paragraph("h-0.xhtml", "Chapter I.", "#c1"),
            paragraph("h-0.xhtml", "It is a truth.", "html > body > p:nth-child(9)"),
            paragraph("h-1.xhtml", "Chapter XI.", "#c11"),
            paragraph("h-1.xhtml", "When the ladies removed.", "html > body > p"),
        ]

        let result = BookText.chapters(from: paragraphs, chapters: chapters)

        #expect(result == [
            ChapterText(chapter: 1, text: "It is a truth."),
            ChapterText(chapter: 2, text: "When the ladies removed."),
        ])
        // The heading is found by its title too, when the page doesn't say where it is.
        let plain = paragraphs.map { BookText.Paragraph(file: $0.file, text: $0.text) }
        #expect(BookText.chapters(from: plain, chapters: chapters) == result)
    }

    // MARK: Ticket 4.10: front matter before Chapter 1

    /// A preface with no contents entry of its own, in its own file between "Contents" and
    /// Chapter 1. "Contents" is hidden from the reader, which once made the two sides count
    /// files differently, and the preface went to Sarvam as Chapter 1.
    /// Both ways a Gutenberg book lays this out: "Contents" in its own file, or with the title.
    @Test(arguments: [
        ["cover.xhtml", "title.xhtml", "contents.xhtml", "preface.xhtml", "ch1.xhtml", "ch2.xhtml"],
        ["cover.xhtml", "contents.xhtml", "preface.xhtml", "ch1.xhtml", "ch2.xhtml"],
    ])
    func prefaceBetweenContentsAndChapter1IsLeftOut(readingOrder: [String]) {
        let chapters = BookChapters(
            readingOrder: readingOrder,
            tableOfContents: (readingOrder.contains("title.xhtml") ? [.init(title: "A Book", href: "title.xhtml")] : []) + [
                .init(title: "Contents", href: "contents.xhtml"),
                .init(title: "Chapter I.", href: "ch1.xhtml#c1"),
                .init(title: "Chapter II.", href: "ch2.xhtml#c2"),
            ],
            bookTitle: "A Book"
        )
        let paragraphs = [
            paragraph("cover.xhtml", "A Book"),
            paragraph("title.xhtml", "A Book"),
            paragraph("contents.xhtml", "Chapter II. The Wedding"),
            paragraph("preface.xhtml", "PREFACE"),
            paragraph("preface.xhtml", "Few readers will be surprised that in the end they marry."),
            paragraph("ch1.xhtml", "Chapter I."),
            paragraph("ch1.xhtml", "It is a truth."),
            paragraph("ch2.xhtml", "Chapter II."),
            paragraph("ch2.xhtml", "Mr. Bennet called."),
        ]

        let result = BookText.chapters(from: paragraphs, chapters: chapters)

        #expect(result == [
            ChapterText(chapter: 1, text: "It is a truth."),
            ChapterText(chapter: 2, text: "Mr. Bennet called."),
        ])
        #expect(chapters.storyChapter(at: "preface.xhtml") == nil)
        #expect(chapters.storyChapter(at: "contents.xhtml") == nil)
        #expect(chapters.storyChapter(at: "ch1.xhtml#c1") == 1)
        // The reader still counts the preface as Chapter 1, for its header and progress.
        #expect(chapters.chapter(at: "preface.xhtml") == 1)
    }
}
