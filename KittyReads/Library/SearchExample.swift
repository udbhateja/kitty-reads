import SwiftUI

/// The examples in "Try “Jane Austen” or “Sherlock Holmes”." Each is a link that runs its search (ticket 3.9).
nonisolated enum SearchExample {
    static let all = ["Jane Austen", "Sherlock Holmes"]

    /// The hint before a search, with each example as a link.
    static var hint: AttributedString {
        var text = AttributedString("Try “")
        text += link(all[0])
        text += AttributedString("” or “")
        text += link(all[1])
        text += AttributedString("”. Books come from Project Gutenberg.")
        return text
    }

    /// The example a link stands for. nil for any other link.
    static func words(in url: URL) -> String? {
        guard url.scheme == scheme,
              let words = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "q" })?.value,
              all.contains(words)
        else { return nil }
        return words
    }

    static func url(for words: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "search"
        parts.queryItems = [URLQueryItem(name: "q", value: words)]
        return parts.url
    }

    /// Never leaves the app: the Find a book screen handles it.
    private static let scheme = "kittyreads-example"

    private static func link(_ words: String) -> AttributedString {
        var link = AttributedString(words)
        link.link = url(for: words)
        link.underlineStyle = .single
        return link
    }
}
