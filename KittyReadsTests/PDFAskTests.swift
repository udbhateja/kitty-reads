import Foundation
import PDFKit
import Testing
import UIKit
@testable import KittyReads

/// Ticket 2.3.3: a PDF's chapters, from its outline or blocks of 15 pages, and Ask with the
/// same no-spoiler rule as an EPUB. Everything runs on the phone or against `FakeBackend`.

// MARK: Chapters

struct PDFChapterTests {
    private static let outline: [PDFChapters.OutlineEntry] = [
        .init(title: "Chapter 1. The Letter", page: 3),
        .init(title: "Chapter 2. The Visit", page: 10),
        .init(title: "Chapter 3. The Storm", page: 20),
    ]

    @Test func theOutlineGivesTheChapters() {
        let chapters = PDFChapters.chapters(outline: Self.outline, pageCount: 30)
        #expect(chapters.count == 3)
        #expect(chapters.listed.map(\.name) == ["The Letter", "The Visit", "The Storm"])
        // The cover and title page count as Chapter 1 in the reader…
        #expect(chapters.chapter(at: PDFChapters.pageHref(1)) == 1)
        // …but they are never story for the AI member.
        #expect(chapters.storyChapter(at: PDFChapters.pageHref(2)) == nil)
        #expect(chapters.storyChapter(at: PDFChapters.pageHref(3)) == 1)
        #expect(chapters.chapter(at: PDFChapters.pageHref(9)) == 1)
        #expect(chapters.chapter(at: PDFChapters.pageHref(10)) == 2)
        #expect(chapters.chapter(at: PDFChapters.pageHref(30)) == 3)
        #expect(chapters.chapter(at: PDFChapters.pageHref(31)) == nil)
    }

    @Test func aBookTitleOnTopUsesTheLevelUnderIt() {
        let outline: [PDFChapters.OutlineEntry] = [
            .init(title: "Pride and Prejudice", page: 1, children: [
                .init(title: "Cover", page: 1),
                .init(title: "CHAPTER I.", page: 3),
                // Labels from a PDF tool can pick up the line before the heading.
                .init(title: "I hope Mr. Bingley will like it. CHAPTER II.", page: 13),
                // Same page: one chapter.
                .init(title: "CHAPTER III.", page: 13),
                .init(title: "Contents", page: 2),
                .init(title: "CHAPTER IV.", page: 21),
                .init(title: "Nowhere", page: nil),
            ]),
        ]
        let starts = PDFChapters.starts(outline: outline, pageCount: 40)
        #expect(starts.map(\.title) == ["CHAPTER I.", "CHAPTER II.", "CHAPTER IV."])
        #expect(starts.map(\.page) == [3, 13, 21])

        // The list shows the book's own heading for a chapter with no name (ticket 3.7.1).
        let chapters = PDFChapters.chapters(outline: outline, pageCount: 40)
        let rows = ChapterRow.rows(names: chapters.listed.map(\.name), headings: chapters.listed.map(\.heading),
                                   current: 2, reached: 2)
        #expect(rows.map(\.heading) == ["CHAPTER I.", "CHAPTER II.", nil])
        #expect(rows[2].state == .later)
    }

    @Test func withNoOutlineBlocksOf15Pages() {
        let chapters = PDFChapters.chapters(outline: [], pageCount: 40)
        #expect(chapters.listed.map(\.name) == ["Pages 1–15", "Pages 16–30", "Pages 31–40"])
        #expect(chapters.chapter(at: PDFChapters.pageHref(15)) == 1)
        #expect(chapters.chapter(at: PDFChapters.pageHref(16)) == 2)
        #expect(chapters.storyChapter(at: PDFChapters.pageHref(1)) == 1)
        #expect(PDFChapters.blocks(pageCount: 31).last?.title == "Page 31")
        // One outline entry gives no chapters to count: blocks.
        #expect(PDFChapters.chapters(outline: [.init(title: "Notes", page: 1)], pageCount: 20).count == 2)
    }
}

// MARK: The reader

/// A made-up PDF of 30 pages: the cover and title page, then three chapters in its outline.
private struct FakeOutlinePDFOpener: BookOpener {
    func open(_ file: URL) async throws -> OpenedBook {
        OpenedBook(
            chapters: PDFChapters.chapters(outline: [
                .init(title: "Chapter 1. The Letter", page: 3),
                .init(title: "Chapter 2. The Visit", page: 10),
                .init(title: "Chapter 3. The Storm", page: 20),
            ], pageCount: 30),
            publication: nil,
            format: .pdf,
            pageCount: 30
        )
    }
}

@MainActor
struct PDFReaderChapterTests {
    private let folder = URL.temporaryDirectory.appending(path: "pdfchapters-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func reader() -> ReaderModel {
        ReaderModel(
            book: FakeBookImporter.sampleBook,
            opener: FakeOutlinePDFOpener(),
            places: ReadingPlaceStore(folder: folder),
            chapterStore: ChapterProgressStore(folder: folder)
        )
    }

    @Test func aPageReachesItsChapter() async {
        let reader = reader()
        await reader.open()
        reader.showedPage(12)
        #expect(reader.currentChapter == 2)
        #expect(reader.reachedChapter == 2)
        #expect(reader.chapterText == "Chapter 2 of 3")
        #expect(reader.pageText == "Page 12 of 30")
        // Later names stay hidden, as for an EPUB.
        let rows = reader.chapterRows
        #expect(rows.map(\.state) == [.read, .current, .later])
        #expect(rows[2].name == nil)

        // Going back keeps what is reached.
        reader.showedPage(4)
        #expect(reader.currentChapter == 1)
        #expect(reader.reachedChapter == 2)
        // Chapter 1 is pages 3 to 9, and page 4 is on screen: 2 of its 7 pages, in a third of the bar.
        #expect(abs(reader.bookProgress - 2.0 / 7.0 / 3.0) < 0.0001)

        // It is saved, so the AI member and Home know it without the reader.
        await reader.saved()
        let saved = try? await ChapterProgressStore(folder: folder).progress(for: FakeBookImporter.sampleBook.id)
        #expect(saved?.reached == 2)
    }

    @Test func jumpingAheadAsksThenGoesToTheChaptersFirstPage() async {
        let reader = reader()
        await reader.open()
        reader.showedPage(5)
        #expect(reader.skipOffer(for: 3) != nil)
        #expect(reader.skipOffer(for: 1) == nil)

        reader.go(toListed: 3)
        #expect(reader.jump?.link == PDFChapters.pageHref(20))
        #expect(reader.reachedChapter == 3)
        #expect(reader.chapterRows.allSatisfy { $0.state != .later })
    }

    @Test func theCoverIsBeforeChapterOne() async {
        let reader = reader()
        await reader.open()
        reader.showedPage(1)
        #expect(reader.isBeforeChapterOne)
        #expect(reader.currentChapter == 1)
        reader.showedPage(3)
        #expect(!reader.isBeforeChapterOne)
    }

    @Test func aPDFReopensOnItsPage() async throws {
        let place = ReadingPlace(
            href: "publication.pdf",
            locator: #"{"href":"publication.pdf","type":"application/pdf","locations":{"position":12,"progression":0.4}}"#
        )
        try await ReadingPlaceStore(folder: folder).save(place, for: FakeBookImporter.sampleBook.id)
        #expect(place.page == 12)

        let reader = reader()
        await reader.open()
        guard case .reading(_, let start) = reader.phase else {
            Issue.record("The PDF didn't open")
            return
        }
        #expect(start == place)
    }
}

// MARK: Cleaning the text

struct PDFTextTests {
    @Test func pageNumbersAndRunningHeadersGo() {
        let story = ["Mira opened the letter by the window.", "The rain kept on against the glass.",
                     "Her brother came in with the lamp.", "Nobody spoke for a long while."]
        let pages = story.indices.map { index in
            let page = index + 1
            let header = page.isMultiple(of: 2) ? "\(page) THE MOONSTONE" : "THE MOONSTONE \(page)"
            return "\(header)\n\(story[index])\n- \(page) -"
        }
        let chapters = PDFText.chapters(pages: pages, chapters: PDFChapters.chapters(outline: [], pageCount: 4))
        #expect(chapters.map(\.text) == [story.joined(separator: " ")])
        #expect(PDFText.isPageNumber("Page 12 of 306"))
        #expect(PDFText.isPageNumber("xii"))
        #expect(!PDFText.isPageNumber("12 men came in."))
    }

    @Test func aWordCutAcrossTwoLinesIsJoined() {
        #expect(PDFText.joined(["It was a long transpor-", "tation by sea."]) == "It was a long transportation by sea.")
        #expect(PDFText.joined(["She came from Stoke-", "Moran at last."]) == "She came from Stoke-Moran at last.")
        #expect(PDFText.joined(["One line.", "", "A new paragraph."]) == "One line.\n\nA new paragraph.")

        // Across two pages too.
        let pages = ["It was a long and tiring transpor-", "tation by sea, and nobody slept."]
        let chapters = PDFText.chapters(pages: pages, chapters: PDFChapters.chapters(outline: [], pageCount: 2))
        #expect(chapters.first?.text == "It was a long and tiring transportation by sea, and nobody slept.")
    }

    @Test func scannedPagesAndThePrintedContentsAreLeftOut() {
        let pages = [
            "", // a picture
            "CONTENTS\nChapter 1 The Letter 3\nChapter 2 The Thief Is Tobias 10",
            "12", // a scan with only its page number
            "The letter came on a Tuesday morning in the rain.",
        ]
        let chapters = PDFText.chapters(pages: pages, chapters: PDFChapters.chapters(outline: [], pageCount: 4))
        #expect(chapters.map(\.text) == ["The letter came on a Tuesday morning in the rain."])
        #expect(!PDFText.hasWords("12"))
        #expect(PDFText.hasWords("The letter came."))
    }

    @Test func pagesBeforeChapterOneAreNotStory() {
        let pages = [
            "A preface that tells the end: the butler did it.",
            "Chapter One. Mira left the village at dawn.",
            "The road was long and the rain kept falling.",
        ]
        let chapters = PDFText.chapters(pages: pages, chapters: PDFChapters.chapters(outline: [
            .init(title: "Chapter One", page: 2), .init(title: "Chapter Two", page: 3),
        ], pageCount: 3))
        #expect(chapters.map(\.chapter) == [1, 2])
        #expect(!chapters.contains { $0.text.contains("butler") })
    }
}

// MARK: The no-spoiler rule

struct PDFSpoilerTests {
    /// No outline: Chapter 1 is pages 1 to 15, Chapter 2 pages 16 to 30.
    /// Who the thief is comes on page 20.
    private static func book() -> BookIndex {
        let things = ["harvest", "river", "lantern", "orchard", "market", "chapel", "bridge", "meadow", "forge",
                      "kitchen", "garden", "stable", "well", "barn", "hill", "pond", "school", "road", "inn",
                      "tower", "gate", "field", "wood", "cellar", "attic", "square", "cottage", "dock", "shop", "yard"]
        var pages = things.map { "Mira walked past the \($0) and thought about the missing jewel.\nThe day was quiet in the \($0)." }
        pages[19] = "Mira found the hidden emerald under the old mill wheel.\nThe thief was her uncle Tobias."
        let chapters = PDFText.chapters(pages: pages, chapters: PDFChapters.chapters(outline: [], pageCount: 30))
        return BookIndex(BookText(title: "The Mill", author: nil, language: "English", chapters: chapters))
    }

    @Test(arguments: [1, 2])
    func onlyPagesInReachedChaptersAreSent(reached: Int) async throws {
        let fake = FakeBackend()
        let translate = try JSONSerialization.data(withJSONObject: ["language": "en-IN", "searchText": "Who was the thief? jewel emerald"])
        await fake.setReply(for: "translate-question", data: translate)
        await fake.setReply(for: "ask", data: Data(#"""
        {"kind":"not_found","answer":"I couldn't find that in the chapters so far.",
         "voiceText":"I couldn't find that in the chapters so far.","quote":null,"suggestions":[]}
        """#.utf8))

        _ = try await ServerAnswerService(server: fake)
            .answer(ReaderQuestion(text: "Who was the thief?", reachedChapter: reached), in: Self.book())

        let sent = await fake.sentBodies
        #expect(sent.map(\.function) == ["translate-question", "ask"])
        let ask = String(decoding: try #require(sent.last).body, as: UTF8.self).lowercased()
        if reached == 1 {
            for word in ["emerald", "tobias", "mill wheel"] {
                #expect(!ask.contains(word), "Page 20 sent to a reader on Chapter 1: “\(word)”")
            }
        } else {
            #expect(ask.contains("tobias"))
        }
    }
}

// MARK: A real PDF

@MainActor
struct PDFBookTests {
    @Test func theReaderAndTheAIMemberCountTheSameChapters() async throws {
        let file = try makePDF(pages: [
            "My Book\nA story in two parts",
            "Chapter One\nMira left the village at dawn with a lantern.",
            "She walked all day through the forest.",
            "Chapter Two\nThe old mill stood by the dark river.",
        ], outline: [("Chapter One", 2), ("Chapter Two", 4)])

        let opened = try await ReadiumBookOpener().open(file)
        #expect(opened.format == .pdf)
        #expect(opened.chapters.listed.map(\.name) == ["Chapter One", "Chapter Two"])

        let text = try await ReadiumBookTextLoader().text(of: file)
        #expect(text.chapters.map(\.chapter) == [1, 2])
        #expect(text.chapters[0].text.contains("lantern"))
        #expect(text.chapters[0].text.contains("forest"))
        #expect(!text.chapters[0].text.contains("mill"))
        #expect(text.chapters[1].text.contains("mill"))
        // The title page is no story.
        #expect(!text.chapters.contains { $0.text.contains("two parts") })
        #expect(text.language == "English")
    }

    @Test func aScannedPDFSaysWhyThereIsNoAsk() async throws {
        #expect(PDFAsk(pageHasWords: nil, pdfHasWords: false) == .off(hint: "Not for scanned PDFs."))
        #expect(PDFAsk(pageHasWords: false, pdfHasWords: false) == .readPage)
        #expect(PDFAsk(pageHasWords: false, pdfHasWords: true) == .readPage)
        #expect(PDFAsk(pageHasWords: true, pdfHasWords: true) == .ask)
        #expect(PDFAsk(pageHasWords: nil, pdfHasWords: true) == .ask)

        let scanned = try makePDF(pages: [nil, nil, nil])
        #expect(!PhonePDFPages(file: scanned).hasAnyWords)
        // Nothing to send, and nothing goes to Document AI.
        await #expect(throws: ReadiumBookTextLoader.LoadError.scannedPDF) {
            try await ReadiumBookTextLoader().text(of: scanned)
        }

        let mixed = try makePDF(pages: [nil, "Chapter One\nMira left the village at dawn."])
        #expect(PhonePDFPages(file: mixed).hasAnyWords)
    }
}

/// A PDF with one page per entry: its lines as text, or nil for a page that is only a picture.
private func makePDF(pages: [String?], outline: [(title: String, page: Int)] = []) throws -> URL {
    let url = URL.temporaryDirectory.appending(path: "PDFAskTests-\(UUID().uuidString).pdf")
    let bounds = CGRect(x: 0, y: 0, width: 420, height: 595)
    let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
        for page in pages {
            context.beginPage()
            if let page {
                for (index, line) in page.components(separatedBy: "\n").enumerated() {
                    (line as NSString).draw(at: CGPoint(x: 30, y: 40 + CGFloat(index) * 20),
                                            withAttributes: [.font: UIFont.systemFont(ofSize: 12)])
                }
            } else {
                UIColor.darkGray.setFill()
                context.fill(CGRect(x: 40, y: 40, width: 300, height: 400))
            }
        }
        // PDFKit on iOS doesn't save an outline it is given, so Core Graphics writes it.
        if !outline.isEmpty {
            let children = outline.map { ["Title": $0.title, "Destination": $0.page] as [String: Any] }
            CGPDFContextSetOutline(context.cgContext, ["Children": children] as CFDictionary)
        }
    }
    try data.write(to: url)
    return url
}

