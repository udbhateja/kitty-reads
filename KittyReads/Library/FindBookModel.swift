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
    /// True while the iPhone's file picker shows, for "Add my own EPUB or PDF".
    var isPickingFile = false
    /// True while a picked file is checked and copied. The Add bar can't be tapped.
    private(set) var isImporting = false
    /// The last picked file that didn't go on the shelf. A note strip says why.
    private(set) var importFailure: ImportError?

    private let bookSearch: any BookSearch
    private let importer: any BookImporter
    /// nil means no limit, as in previews.
    private let limit: ShelfLimit?
    private var searchTask: Task<Void, Never>?
    /// The book that opened the paywall. It downloads after buying.
    private var wantedBook: GutenbergBook?
    /// "Add my own EPUB or PDF" opened the paywall. Files opens after buying.
    private var wantsOwnBook = false
    /// Books whose "Download" is being checked against the limit, so two quick taps
    /// can't both take the last place.
    private var checking: Set<GutenbergBook.ID> = []

    init(
        bookSearch: any BookSearch,
        downloads: BookDownloads,
        importer: any BookImporter = PhoneBookImporter(),
        limit: ShelfLimit? = nil
    ) {
        self.bookSearch = bookSearch
        self.downloads = downloads
        self.importer = importer
        self.limit = limit
    }

    var isSearching: Bool { phase == .searching }

    /// "Search" is off while the field is empty or only has spaces.
    var hasWords: Bool { !words.isEmpty }

    /// Starts a search for the words in the field. "Try again" uses this too.
    func submit() {
        guard hasWords, !isSearching else { return }
        importFailure = nil
        let words = words
        phase = .searching
        searchTask = Task { await search(for: words) }
    }

    /// A tapped example under the field, like "Jane Austen": puts it in the field and searches (ticket 3.9).
    func search(example words: String) {
        query = words
        submit()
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

    // MARK: Own books

    /// "Add my own EPUB or PDF": opens Files. A Free reader with 3 books that count
    /// gets the paywall instead (DESIGN.md, Find a book).
    func addOwnBook() async {
        guard !isImporting else { return }
        importFailure = nil
        if let limit {
            let coming = Set(downloads.downloadingIDs.map(ClubScreenModel.readerID(of:)))
            guard await limit.allowsAddingOwnBook(coming: coming) else {
                wantsOwnBook = true
                paywall = limit.paywallForOwnBook()
                return
            }
        }
        isPickingFile = true
    }

    /// Files gave back a file, or an error. The book goes on the shelf and opens in the reader.
    func picked(_ result: Result<URL, any Error>) async {
        guard case .success(let file) = result else {
            importFailure = .didntOpen
            return
        }
        isImporting = true
        defer { isImporting = false }
        do {
            bookToRead = try await importer.importBook(from: file)
        } catch let error as ImportError {
            importFailure = error
        } catch {
            importFailure = .didntOpen
        }
    }

    // MARK: Paywall

    /// "Not now", or the button on Thank you. After buying, the wanted book downloads,
    /// or Files opens for the reader's own book.
    func closePaywall() {
        let bought = paywall?.thanks != nil
        paywall = nil
        if bought, let book = wantedBook {
            downloads.start(book)
        }
        if bought, wantsOwnBook {
            isPickingFile = true
        }
        wantedBook = nil
        wantsOwnBook = false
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
