import Foundation

/// How much text one page of a book holds, and where its ids sit in that text (ticket 3.7).
///
/// `ChapterPlanner` uses it to tell a chapter from a title page or a contents page: a
/// contents page is mostly links. Counts letters and digits only, so spaces and marks
/// don't matter. Reads the page's XHTML as text, without an XML parser, so a page
/// that isn't quite valid still counts.
nonisolated struct PageText: Codable, Sendable, Equatable {
    /// Counts at one place in the page.
    nonisolated struct Mark: Codable, Sendable, Equatable {
        /// Letters and digits before this place.
        var letters = 0
        /// Of those, the ones inside links.
        var links = 0
        /// Words before this place.
        var words = 0
    }

    /// A link in the page: where it sits, where it points and what it says. The book's printed
    /// "Contents" page is a run of these, one per chapter (`ChapterPlanner`).
    nonisolated struct Link: Codable, Sendable, Equatable {
        /// Letters and digits before it in the page.
        let at: Int
        /// Where it points, as the page writes it: "ch1.xhtml#p3" or "#note1".
        let href: String
        /// Letters and digits inside it.
        var letters = 0
        /// Its text, at most `Link.maxText` characters.
        var text = ""

        static let maxText = 80
    }

    /// The whole page's counts.
    let total: Mark
    /// Each id in the page, with the counts before the element that has it.
    let ids: [String: Mark]
    /// The page's links, in page order.
    let links: [Link]

    /// The counts before an href's "#fragment", or the top of the page with none.
    func mark(at href: String) -> Mark {
        guard let hash = href.firstIndex(of: "#") else { return Mark() }
        return ids[String(href[href.index(after: hash)...])] ?? Mark()
    }

    init(total: Mark, ids: [String: Mark], links: [Link] = []) {
        self.total = total
        self.ids = ids
        self.links = links
    }

    /// Reads the `<body>` of a page.
    init(xhtml: String) {
        var count = Mark()
        var ids: [String: Mark] = [:]
        var inLink = 0
        var links: [Link] = []
        var openLinks: [Int] = [] // the links being read, by their place in `links`
        var inWord = false
        var skipping: String? // inside <script> or <style>
        let scalars = Array(xhtml.unicodeScalars)
        var i = 0
        // Start at <body>, so the page's title in <head> doesn't count.
        if let body = Self.find("<body", in: scalars) { i = body }

        func countText(_ s: Unicode.Scalar) {
            let letter = CharacterSet.alphanumerics.contains(s)
            if letter {
                count.letters += 1
                if inLink > 0 { count.links += 1 }
                if !inWord { count.words += 1; inWord = true }
            } else if s != "\u{AD}" { // a soft hyphen doesn't end a word
                inWord = false
            }
            for k in openLinks {
                if letter { links[k].letters += 1 }
                if links[k].text.unicodeScalars.count < Link.maxText { links[k].text.unicodeScalars.append(s) }
            }
        }

        while i < scalars.count {
            let s = scalars[i]
            if s == "<" {
                // A comment: skip to its end.
                if Self.starts(with: "<!--", in: scalars, at: i) {
                    i = (Self.find("-->", in: scalars, from: i + 4) ?? scalars.count - 3) + 3
                    continue
                }
                // A tag: read to its ">", minding quotes.
                var j = i + 1
                var quote: Unicode.Scalar?
                while j < scalars.count {
                    let c = scalars[j]
                    if let q = quote { if c == q { quote = nil } }
                    else if c == "\"" || c == "'" { quote = c }
                    else if c == ">" { break }
                    j += 1
                }
                let tag = String(String.UnicodeScalarView(scalars[(i + 1)..<min(j, scalars.count)]))
                i = j + 1
                let closing = tag.hasPrefix("/")
                let name = tag.drop { $0 == "/" }.prefix { $0.isLetter || $0.isNumber || $0 == ":" }.lowercased()
                let local = name.split(separator: ":").last.map(String.init) ?? name
                if let skip = skipping {
                    if closing && local == skip { skipping = nil }
                    continue
                }
                if closing {
                    if local == "a" && inLink > 0 { inLink -= 1 }
                    if local == "a", !openLinks.isEmpty { openLinks.removeLast() }
                    if Self.breaksWords.contains(local) { inWord = false }
                    continue
                }
                if local == "script" || local == "style" { if !tag.hasSuffix("/") { skipping = local }; continue }
                if Self.breaksWords.contains(local) { inWord = false }
                if let id = Self.attribute("id", in: tag), ids[id] == nil { ids[id] = count }
                if local == "a", let href = Self.attribute("href", in: tag), !tag.hasSuffix("/") {
                    inLink += 1
                    openLinks.append(links.count)
                    links.append(Link(at: count.letters, href: href))
                }
                continue
            }
            if skipping != nil { i += 1; continue }
            if s == "&" {
                // An entity: "&#233;" and "&#xE9;" count as what they stand for; a named one
                // like "&mdash;" counts as a mark.
                var j = i + 1
                while j < scalars.count, j - i <= 10, scalars[j] != ";" { j += 1 }
                if j < scalars.count, scalars[j] == ";" {
                    let body = String(String.UnicodeScalarView(scalars[(i + 1)..<j]))
                    if body.hasPrefix("#x") || body.hasPrefix("#X") {
                        if let v = UInt32(body.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) { countText(u) }
                    } else if body.hasPrefix("#") {
                        if let v = UInt32(body.dropFirst()), let u = Unicode.Scalar(v) { countText(u) }
                    } else {
                        inWord = false
                    }
                    i = j + 1
                    continue
                }
            }
            countText(s)
            i += 1
        }
        self.total = count
        self.ids = ids
        self.links = links
    }

    /// Tags that end a word, like a paragraph or a line break.
    private static let breaksWords: Set<String> = [
        "p", "div", "br", "h1", "h2", "h3", "h4", "h5", "h6", "li", "td", "th", "tr", "section",
        "blockquote", "hr", "table", "ul", "ol", "dd", "dt", "pre", "img",
    ]

    /// An attribute's value in a tag's text, like `id` in `p id="ch1" class="x"`.
    private static func attribute(_ name: String, in tag: String) -> String? {
        var rest = Substring(tag)
        while let r = rest.range(of: name) {
            let before = rest[..<r.lowerBound].last
            var after = rest[r.upperBound...].drop { $0 == " " }
            rest = rest[r.upperBound...]
            // A whole attribute name: "id", not "pid" or "idref".
            guard before == nil || before == " " || before == "\n" || before == "\t" || before == ":",
                  after.first == "=" else { continue }
            after = after.dropFirst().drop { $0 == " " }
            guard let q = after.first, q == "\"" || q == "'" else { continue }
            let value = after.dropFirst().prefix { $0 != q }
            return String(value)
        }
        return nil
    }

    private static func starts(with text: String, in scalars: [Unicode.Scalar], at i: Int) -> Bool {
        matches(Array(text.unicodeScalars), in: scalars, at: i)
    }

    private static func matches(_ t: [Unicode.Scalar], in scalars: [Unicode.Scalar], at i: Int) -> Bool {
        guard i + t.count <= scalars.count else { return false }
        for k in 0..<t.count where scalars[i + k] != t[k] { return false }
        return true
    }

    private static func find(_ text: String, in scalars: [Unicode.Scalar], from start: Int = 0) -> Int? {
        let t = Array(text.unicodeScalars)
        guard let head = t.first, scalars.count >= t.count else { return nil }
        var i = start
        while i <= scalars.count - t.count {
            if scalars[i] == head, matches(t, in: scalars, at: i) { return i }
            i += 1
        }
        return nil
    }
}
