import Foundation

/// Searches Project Gutenberg's OPDS feed. One request per search,
/// only when the user taps "Search". Never in bulk.
nonisolated struct GutenbergSearch: BookSearch {
    var session: URLSession = .shared

    private static let searchURL = "https://www.gutenberg.org/ebooks/search.opds/"

    @concurrent
    func search(_ query: String) async throws -> [GutenbergBook] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }

        guard var components = URLComponents(string: Self.searchURL) else {
            throw AppError.other("The search address is wrong.")
        }
        components.queryItems = [URLQueryItem(name: "query", value: query)]
        guard let url = components.url else {
            throw AppError.other("The search address is wrong.")
        }

        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/atom+xml", forHTTPHeaderField: "Accept")
        request.setValue("KittyReads/1.0 (iOS)", forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AppError.from(error)
        }

        guard let http = response as? HTTPURLResponse else { throw AppError.server(status: nil) }
        guard http.statusCode == 200 else { throw AppError.server(status: http.statusCode) }

        return try OPDSSearchParser.parse(data)
    }
}

/// Reads the book entries from an OPDS search page.
/// Skips the "Authors" and "Subjects" entries, which are not books.
nonisolated final class OPDSSearchParser: NSObject, XMLParserDelegate {
    private var books: [GutenbergBook] = []
    private var seenIDs: Set<Int> = []
    private var inEntry = false
    private var entryID = ""
    private var entryTitle = ""
    private var entryAuthor = ""
    private var text = ""

    static func parse(_ data: Data) throws -> [GutenbergBook] {
        let delegate = OPDSSearchParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { throw AppError.badReply }
        return delegate.books
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName: String?,
        attributes: [String: String] = [:]
    ) {
        if elementName == "entry" {
            inEntry = true
            entryID = ""
            entryTitle = ""
            entryAuthor = ""
        }
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName: String?
    ) {
        guard inEntry else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)

        switch elementName {
        case "id": entryID = value
        case "title": entryTitle = value
        case "content": entryAuthor = value
        case "entry":
            inEntry = false
            if let book = makeBook() { books.append(book) }
        default: break
        }
    }

    // A book entry's id looks like https://www.gutenberg.org/ebooks/1342.opds
    private func makeBook() -> GutenbergBook? {
        guard let match = entryID.firstMatch(of: /\/ebooks\/(\d+)\.opds$/),
              let id = Int(match.1),
              !entryTitle.isEmpty,
              seenIDs.insert(id).inserted
        else { return nil }
        return GutenbergBook(id: id, title: entryTitle, author: entryAuthor.isEmpty ? nil : entryAuthor)
    }
}
