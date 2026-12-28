import Foundation

/// A PDF's page text, cleaned and put into its chapters for the AI member (ticket 2.3.3).
///
/// Left out:
/// - scanned pages: a page needs `fewestLetters` letters, the same check as "Read page";
/// - the pages before Chapter 1, like the cover and title page;
/// - the printed contents, which names later chapters (SPEC.md: later chapter names stay hidden);
/// - page numbers, and running headers and footers, at the top and bottom of a page.
///
/// A word split across two lines, like "transpor-" and "tation", is joined again.
///
/// Every chapter's text comes out. `PassageFinder` then drops the chapters after the
/// reader's before it picks anything, as for an EPUB.
///
/// No PDFKit here, so it can be tested with plain strings.
nonisolated enum PDFText {
    /// A page needs this many letters to count as having words. A scanned page often has
    /// none, or only a page number (ticket 2.3.2).
    static let fewestLetters = 10

    /// False for a scanned page: a picture with no words in it.
    static func hasWords(_ text: String) -> Bool {
        text.unicodeScalars.lazy.filter { CharacterSet.letters.contains($0) }.count >= fewestLetters
    }

    /// The text of each chapter that has some, in book order.
    /// - Parameters:
    ///   - pages: each page's text as PDFKit reads it, page 1 first. Empty for a page with none.
    ///   - chapters: the PDF's chapters, from `PDFChapters`.
    static func chapters(pages: [String], chapters: BookChapters) -> [ChapterText] {
        let withWords = pages.enumerated().compactMap { index, text in
            hasWords(text) ? (page: index + 1, lines: lines(of: text)) : nil
        }
        let running = runningLines(withWords.map(\.lines))

        var found: [(chapter: Int, lines: [String])] = []
        for (page, lines) in withWords {
            guard let chapter = chapters.storyChapter(at: PDFChapters.pageHref(page)), !isContents(lines) else { continue }
            let kept = trimmingEdges(of: lines, running: running)
            guard !kept.isEmpty else { continue }
            // No break between pages: a sentence, or a word, can go on to the next page.
            if found.last?.chapter == chapter {
                found[found.count - 1].lines += kept
            } else {
                found.append((chapter, kept))
            }
        }
        return found.compactMap { part in
            let text = joined(part.lines)
            return text.isEmpty ? nil : ChapterText(chapter: part.chapter, text: text)
        }
    }

    // MARK: Lines

    /// The page's lines, trimmed. An empty line stays: it ends a paragraph.
    static func lines(of page: String) -> [String] {
        let lines = page
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        // Empty lines at the top and bottom say nothing.
        guard let first = lines.firstIndex(where: { !$0.isEmpty }),
              let last = lines.lastIndex(where: { !$0.isEmpty })
        else { return [] }
        return Array(lines[first...last])
    }

    /// The lines with page numbers and running headers and footers taken off the top and bottom.
    static func trimmingEdges(of lines: [String], running: Set<String>) -> [String] {
        var lines = lines
        let isEdge = { (line: String) in line.isEmpty || isPageNumber(line) || running.contains(key(line)) }
        // At most a few lines at each end: a header, a page number and a gap.
        for _ in 0..<edgeLines {
            guard let first = lines.first, isEdge(first) else { break }
            lines.removeFirst()
        }
        for _ in 0..<edgeLines {
            guard let last = lines.last, isEdge(last) else { break }
            lines.removeLast()
        }
        return lines
    }

    private static let edgeLines = 3

    /// "12", "- 12 -", "Page 12", "Page 12 of 306", "12 / 306", or "xii".
    static func isPageNumber(_ line: String) -> Bool {
        let pageNumber = #/(?i)(?:page\s+|p\.\s*)?[\[(\-–—]?\s*(?:\d{1,4}|[ivxlc]{1,7})\s*[\])\-–—]?(?:\s*(?:of|/)\s*\d{1,4})?/#
        return line.wholeMatch(of: pageNumber) != nil
    }

    /// Lines at the top or bottom of at least `runningPages` pages, like the book's title or
    /// the chapter's name. Compared without numbers, so "12 PRIDE AND PREJUDICE" and
    /// "PRIDE AND PREJUDICE 13" are the same line.
    static func runningLines(_ pages: [[String]]) -> Set<String> {
        var seen: [String: Int] = [:]
        for lines in pages {
            let filled = lines.filter { !$0.isEmpty }
            // A header is short. A line of the story is longer, and seldom the same on three pages.
            let edges = Set((filled.prefix(2) + filled.suffix(2)).filter { $0.count <= headerLength }.map(key))
            for key in edges where key.count(where: \.isLetter) >= 3 {
                seen[key, default: 0] += 1
            }
        }
        return Set(seen.filter { $0.value >= runningPages }.keys)
    }

    static let runningPages = 3
    /// The longest line that can be a running header, like "THE ADVENTURE OF THE SPECKLED BAND".
    static let headerLength = 50

    /// Lowercase letters and single spaces, without numbers.
    private static func key(_ line: String) -> String {
        line.lowercased()
            .split { !$0.isLetter }
            .joined(separator: " ")
    }

    // MARK: The printed contents

    /// A page that starts with "Contents", or whose lines mostly end in page numbers.
    static func isContents(_ lines: [String]) -> Bool {
        let filled = lines.filter { !$0.isEmpty }
        if filled.prefix(5).contains(where: { ["contents", "table of contents"].contains(key($0)) }) { return true }
        // "Chapter 3 ......... 45" or "The Curse   45".
        let endsInPageNumber = #/\D(?:\s{2,}|\.{2,}|…+|\s\.\s)\s*\d{1,4}$/#
        let numbered = filled.count { $0.firstMatch(of: endsInPageNumber) != nil }
        return filled.count >= 5 && numbered * 2 >= filled.count
    }

    // MARK: Joining

    /// The lines as paragraphs, one blank line between them. Lines of one paragraph join with
    /// a space; a word split across two lines joins without its hyphen, and a name like
    /// "Stoke-" and "Moran" keeps it.
    static func joined(_ lines: [String]) -> String {
        var paragraphs: [String] = []
        var open = ""
        for line in lines {
            guard !line.isEmpty else {
                if !open.isEmpty { paragraphs.append(open) }
                open = ""
                continue
            }
            if open.isEmpty {
                open = line
            } else if let cut = wordCut(open, line) {
                open = cut
            } else {
                open += " " + line
            }
        }
        if !open.isEmpty { paragraphs.append(open) }
        return paragraphs
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    /// `text` and `next` as one word, when `text` ends in a word cut with a hyphen. The hyphen
    /// goes when `next` goes on with a small letter. nil when they are two words.
    private static func wordCut(_ text: String, _ next: String) -> String? {
        guard let last = text.last, let first = next.first else { return nil }
        // A soft hyphen is only ever a cut.
        if last == "\u{00AD}" { return String(text.dropLast()) + next }
        guard ["-", "\u{2010}"].contains(last), let before = text.dropLast().last, before.isLetter else { return nil }
        return first.isLowercase ? String(text.dropLast()) + next : text + next
    }
}
