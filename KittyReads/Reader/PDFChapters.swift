import Foundation

/// How a PDF gets chapters (ticket 2.3.3, Uday's pick on 28 Dec): from the PDF's own outline,
/// or, when it has none, blocks of 15 pages: "Pages 1–15", "Pages 16–30".
///
/// The chapters are `BookChapters` with one file per page, so the chapter list, the header,
/// Home and the no-spoiler rule work as they do for an EPUB.
///
/// No PDFKit here, so it can be tested with plain values. `PDFBook` reads the outline.
nonisolated enum PDFChapters {
    /// One entry of a PDF's outline.
    nonisolated struct OutlineEntry: Sendable, Equatable {
        let title: String
        /// The page it points to, from 1. nil when it points nowhere.
        let page: Int?
        var children: [OutlineEntry] = []
    }

    /// Pages in a block, for a PDF with no outline.
    static let blockSize = 15

    /// The chapters of a PDF with `pageCount` pages.
    static func chapters(outline: [OutlineEntry], pageCount: Int) -> BookChapters {
        let fromOutline = starts(outline: outline, pageCount: pageCount)
        return BookChapters(pageCount: pageCount, starts: fromOutline.isEmpty ? blocks(pageCount: pageCount) : fromOutline)
    }

    // MARK: Pages as files

    /// The name a page has among the book's files in `BookChapters`. Never a real file.
    static func pageHref(_ page: Int) -> String { "\(pagePrefix)\(page)" }

    /// The page a name from `pageHref(_:)` stands for. nil for any other href.
    static func page(of href: String) -> Int? {
        guard href.hasPrefix(pagePrefix) else { return nil }
        return Int(href.dropFirst(pagePrefix.count))
    }

    private static let pagePrefix = "pdf-page-"

    // MARK: Outline

    /// Each chapter's title and first page, from the outline. Empty when the outline gives
    /// fewer than two chapters: the PDF then gets blocks.
    ///
    /// - The top level of the outline. When it is only one entry, like the book's title,
    ///   the level under it.
    /// - Front matter is no chapter: the cover, the title page and the printed contents.
    ///   Its pages count as Chapter 1 in the reader, and are never story for the AI member.
    /// - Entries on the same page, or pointing back, count as one chapter: the first.
    static func starts(outline: [OutlineEntry], pageCount: Int) -> [(title: String, page: Int)] {
        var level = outline
        while level.count == 1, !level[0].children.isEmpty {
            level = level[0].children
        }
        var starts: [(title: String, page: Int)] = []
        for entry in level {
            guard let page = entry.page, page >= 1, page <= pageCount, !isFrontMatter(entry.title) else { continue }
            guard page > (starts.last?.page ?? 0) else { continue }
            starts.append((title(entry.title), page))
        }
        return starts.count >= 2 ? starts : []
    }

    /// The label on one line. A label that picked up the line before the heading, like
    /// "I hope Mr. Bingley will like it. CHAPTER II.", keeps only the heading.
    static func title(_ label: String) -> String {
        BookChapters.heading(fromTitle: label)
    }

    private static func isFrontMatter(_ title: String) -> Bool {
        let plain = title.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .joined(separator: " ")
        return ["cover", "title page", "title", "contents", "table of contents", "copyright"].contains(plain)
    }

    // MARK: Blocks

    /// "Pages 1–15", "Pages 16–30", …, and a shorter last block.
    static func blocks(pageCount: Int) -> [(title: String, page: Int)] {
        guard pageCount > 0 else { return [] }
        return stride(from: 1, through: pageCount, by: blockSize).map { first in
            let last = min(first + blockSize - 1, pageCount)
            return (first == last ? "Page \(first)" : "Pages \(first)–\(last)", first)
        }
    }
}
