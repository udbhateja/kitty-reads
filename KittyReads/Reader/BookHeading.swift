import Foundation

/// Hides the book's own heading at the top of a chapter's first file, like
/// "Chapter 7. The Stapletons of Merripit House". The big chapter header shows
/// the number and the name already (agreed with Uday, 25 Dec 2026).
///
/// The space above the heading goes too: the elements around it lose their top
/// margin, so the text starts right under the big header.
///
/// Only headings before the first words of the text are hidden. A heading
/// further down, inside the chapter, stays.
nonisolated enum BookHeading {
    /// Marks the hidden headings.
    static let hiddenMark = "data-kitty-hidden"
    /// Marks the elements around them, which lose their top space.
    static let topMark = "data-kitty-top"

    private static let style = """
        <style>[\(hiddenMark)]{display:none !important}\
        [\(topMark)]{margin-top:0 !important;padding-top:0 !important}</style>
        """

    /// Tags with no closing tag in HTML.
    private static let voidTags: Set<String> = ["br", "img", "hr", "meta", "link", "input", "wbr", "col", "area", "source"]
    private static let headingTags: Set<String> = ["h1", "h2", "h3", "h4", "h5", "h6"]

    /// The page with its heading hidden, or nil when it has no heading at the top.
    static func hide(in html: String) -> String? {
        guard let body = html.range(of: "<body", options: .caseInsensitive),
              let bodyEnd = html[body.upperBound...].firstIndex(of: ">"),
              let headEnd = html.range(of: "</head>", options: .caseInsensitive, range: html.startIndex..<body.lowerBound)
        else { return nil }

        // Where to write the marks: right after a tag's name, like "<h2|>".
        var headings: [String.Index] = []
        var wrappers: [String.Index] = []
        var open: [String.Index] = []

        var index = html.index(after: bodyEnd)
        while index < html.endIndex {
            guard let tagStart = html[index...].firstIndex(of: "<") else { break }
            // Words before the next tag: the text has started.
            if hasWords(html[index..<tagStart]) { break }

            if html[tagStart...].hasPrefix("<!--") {
                guard let end = html.range(of: "-->", range: tagStart..<html.endIndex) else { break }
                index = end.upperBound
                continue
            }
            guard let tagEnd = html[tagStart...].firstIndex(of: ">") else { break }
            let tag = html[html.index(after: tagStart)..<tagEnd]
            index = html.index(after: tagEnd)

            if tag.hasPrefix("/") {
                if !open.isEmpty { open.removeLast() }
                continue
            }
            let name = tag.prefix { $0.isLetter || $0.isNumber }
            let nameEnd = html.index(html.index(after: tagStart), offsetBy: name.count)

            if headingTags.contains(name.lowercased()) {
                // Skip the heading's own words, up to its closing tag.
                guard let close = html.range(of: "</\(name)", options: .caseInsensitive, range: index..<html.endIndex),
                      let closeEnd = html[close.upperBound...].firstIndex(of: ">")
                else { break }
                if headings.isEmpty { wrappers = open }
                headings.append(nameEnd)
                index = html.index(after: closeEnd)
            } else if !tag.hasSuffix("/"), !voidTags.contains(name.lowercased()) {
                open.append(nameEnd)
            }
        }
        guard !headings.isEmpty else { return nil }

        let inserts = (headings.map { ($0, " \(hiddenMark)=\"\"") }
            + wrappers.map { ($0, " \(topMark)=\"\"") }
            + [(headEnd.lowerBound, style)])
            .sorted { $0.0 < $1.0 }
        var result = ""
        result.reserveCapacity(html.utf8.count + 300)
        var last = html.startIndex
        for (at, text) in inserts {
            result += html[last..<at]
            result += text
            last = at
        }
        result += html[last...]
        return result
    }

    /// The same for the raw file. A file that isn't UTF-8 stays as it is.
    static func hide(in data: Data) -> Data {
        guard let html = String(data: data, encoding: .utf8),
              let hidden = hide(in: html)
        else { return data }
        return Data(hidden.utf8)
    }

    /// Letters or digits, leaving out entities like "&nbsp;".
    private static func hasWords(_ text: Substring) -> Bool {
        text.replacing(#/&#?[A-Za-z0-9]+;/#, with: "")
            .contains { $0.isLetter || $0.isNumber }
    }
}
