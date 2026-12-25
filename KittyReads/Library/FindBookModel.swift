import Foundation
import Observation

/// What the Find a book screen shows. Search runs only when the user taps
/// "Search" or the keyboard's Search key, never on every letter.
@MainActor
@Observable
final class FindBookModel {
    enum Phase: Equatable {
        /// Before the first search, or after the field is cleared.
        case start
        case searching
        case results([GutenbergBook])
        case noResults(asked: String)
        case offline
        /// The server said no or sent something we can't read.
        case failed
    }

    /// The words in the search field.
    var query = ""
    private(set) var phase: Phase = .start
    /// Download states for the result rows.
    let downloads: BookDownloads
    /// The book the reader shows. Set by "Read".
    var bookToRead: ReaderBook?
    /// Open while a Free reader with a full shelf wants another book.
    var paywall: PaywallModel?

    private let bookSearch: any BookSearch
    /// nil means no limit, as in previews.
    private let limit: ShelfLimit?
    private var searchTask: Task<Void, Never>?
    /// The book that opened the paywall. It downloads after buying.
    private var wantedBook: GutenbergBook?
    /// Books whose "Download" is being checked against the limit, so two quick taps
    /// can't both take the last place.
    private var checking: Set<GutenbergBook.ID> = []

    init(bookSearch: any BookSearch, downloads: BookDownloads, limit: ShelfLimit? = nil) {
        self.bookSearch = bookSearch
        self.downloads = downloads
        self.limit = limit
    }

    var isSearching: Bool { phase == .searching }

    /// "Search" is off while the field is empty or only has spaces.
    var hasWords: Bool { !words.isEmpty }

    /// Starts a search for the words in the field. "Try again" uses this too.
    func submit() {
        guard hasWords, !isSearching else { return }
        let words = words
        phase = .searching
        searchTask = Task { await search(for: words) }
    }

    /// "Read" on a book that is on the phone: opens the reader.
    func read(_ book: GutenbergBook) {
        guard let file = downloads.fileURL(for: book) else { return }
        bookToRead = ReaderBook(book, file: file)
    }

    /// "Download" and "Try again" on a row. A Free reader with 3 books that count
    /// gets the paywall first (SPEC.md, "Membership").
    func download(_ book: GutenbergBook) async {
        guard let limit else {
            downloads.start(book)
            return
        }
        guard !checking.contains(book.id) else { return }
        let coming = Set((downloads.downloadingIDs + checking).map(ClubScreenModel.readerID(of:)))
        checking.insert(book.id)
        let allowed = await limit.allowsAdding(book.readerID, coming: coming)
        checking.remove(book.id)
        if allowed {
            downloads.start(book)
        } else {
            wantedBook = book
            paywall = limit.paywall(forBook: book.title)
        }
    }

    /// "Not now", or the button on Thank you. After buying, the wanted book downloads.
    func closePaywall() {
        let bought = paywall?.thanks != nil
        paywall = nil
        if bought, let book = wantedBook {
            downloads.start(book)
        }
        wantedBook = nil
    }

    /// The X in the field: empties it and stops a running search.
    func clear() {
        searchTask?.cancel()
        searchTask = nil
        query = ""
        phase = .start
    }

    func search(for words: String) async {
        // Cleared before the search began: don't bring "Searching" back.
        guard !Task.isCancelled else { return }
        phase = .searching
        let next: Phase
        do {
            let books = try await bookSearch.search(words)
            next = books.isEmpty ? .noResults(asked: words) : .results(books)
        } catch AppError.noInternet {
            next = .offline
        } catch {
            next = .failed
        }
        // The user cleared the field while we waited: keep the start screen.
        guard !Task.isCancelled else { return }
        if case .results(let books) = next {
            downloads.check(books)
        }
        phase = next
    }

    private var words: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
