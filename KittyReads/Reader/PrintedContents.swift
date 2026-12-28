import Foundation

/// The book's own "Contents" page as plain text, one line per row, for find-chapters (ticket 3.7).
/// Most Gutenberg books print one; it shows how the book itself counts its chapters, which the
/// built-in table of contents can hide. The reader still leaves the page out.
nonisolated enum PrintedContents {
    /// The most characters sent. A long contents page is cut at a line.
    static let maxLength = ServerLimits.printedContents

    /// The text under the first "Contents" heading in these pages, up to the next heading of the
    /// same rank or higher, or the page's end. nil when no page has one.
    /// - Parameter pages: the pages' XHTML, in reading order.
    static func text(in pages: [String]) -> String? {
        for xhtml in pages {
            if let text = text(in: xhtml) { return text }
        }
        return nil
    }

    static func text(in xhtml: String) -> String? {
        guard let heading = contentsHeading(in: xhtml) else { return nil }
        let rest = xhtml[heading.end...]
        let stop = rest.range(of: "<h[1-\(heading.rank)][\\s>]", options: [.regularExpression, .caseInsensitive])
        let lines = plainLines(String(rest[..<(stop?.lowerBound ?? rest.endIndex)]))
        guard !lines.isEmpty else { return nil }
        var text = ""
        for line in lines {
            if text.utf16.count + line.utf16.count + 1 > maxLength { break } // the server counts UTF-16
            text += text.isEmpty ? line : "\n" + line
        }
        return text.isEmpty ? nil : text
    }

    /// Where the first heading that reads only "Contents" ends, and its rank (1 for <h1>).
    private static func contentsHeading(in xhtml: String) -> (end: String.Index, rank: Int)? {
        let pattern = #"<h([1-6])[^>]*>(.*?)</h\1\s*>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators])
        else { return nil }
        let whole = NSRange(xhtml.startIndex..., in: xhtml)
        for match in regex.matches(in: xhtml, range: whole) {
            guard let inside = Range(match.range(at: 2), in: xhtml),
                  let rankRange = Range(match.range(at: 1), in: xhtml), let rank = Int(xhtml[rankRange]),
                  let end = Range(match.range, in: xhtml)?.upperBound else { continue }
            let title = plainLines(String(xhtml[inside])).joined(separator: " ")
                .lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .:"))
            if ["contents", "content", "table of contents"].contains(title) { return (end, rank) }
        }
        return nil
    }

    /// Tags out, entities read, one line per row, paragraph or break; empty lines dropped.
    static func plainLines(_ html: String) -> [String] {
        var text = html.replacingOccurrences(
            of: #"<(br|/p|/tr|/li|/div|/h[1-6]|/dt|/dd)\b[^>]*>"#, with: "\n",
            options: [.regularExpression, .caseInsensitive]
        )
        text = text.replacingOccurrences(of: #"<[^>]*>"#, with: " ", options: .regularExpression)
        text = decodeEntities(text)
        return text.split(separator: "\n").map {
            $0.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }.filter { !$0.isEmpty }
    }

    private static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let named = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&apos;": "'", "&nbsp;": " ",
                     "&mdash;": "—", "&ndash;": "–", "&rsquo;": "’", "&lsquo;": "‘", "&rdquo;": "”", "&ldquo;": "“"]
        var out = text
        for (entity, value) in named { out = out.replacingOccurrences(of: entity, with: value) }
        guard let regex = try? NSRegularExpression(pattern: #"&#(x?)([0-9a-fA-F]+);"#) else { return out }
        for match in regex.matches(in: out, range: NSRange(out.startIndex..., in: out)).reversed() {
            guard let whole = Range(match.range, in: out), let hexRange = Range(match.range(at: 1), in: out),
                  let digits = Range(match.range(at: 2), in: out),
                  let value = UInt32(out[digits], radix: out[hexRange].isEmpty ? 10 : 16),
                  let scalar = Unicode.Scalar(value) else { continue }
            out.replaceSubrange(whole, with: String(Character(scalar)))
        }
        return out
    }
}
