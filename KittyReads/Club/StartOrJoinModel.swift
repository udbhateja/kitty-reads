import Foundation
import Observation

/// A free book on the shelf that a club can read.
nonisolated struct ClubBookChoice: Identifiable, Hashable, Sendable {
    /// Gutenberg's book number.
    let id: Int
    let title: String
    let author: String?
    /// The cover saved on the phone. nil shows the paper cover.
    let cover: URL?

    /// Only books from Project Gutenberg, such as "gutenberg-2852".
    /// Clubs use free books only for now, so a reader's own EPUB or PDF is left out.
    init?(_ book: ShelfBook) {
        let prefix = "gutenberg-"
        guard book.id.hasPrefix(prefix), let number = Int(book.id.dropFirst(prefix.count)), number > 0 else {
            return nil
        }
        id = number
        title = book.title
        author = book.author
        cover = book.cover
    }
}

/// "Start or join": start a club for a free book, or join one with a code.
@MainActor
@Observable
final class StartOrJoinModel {
    enum Tab: Hashable { case start, join }

    /// A problem the screen shows in a note strip.
    enum Problem: Equatable {
        /// "No club has the code “KT7Q4N”." under the code bar.
        case wrongCode(String)
        /// "That didn't work." with "Try again", for starting or joining.
        case didntWork(Tab)
        /// The request found no internet, even though the phone said it was online.
        case offline
    }

    /// The screen opens on "Start a club".
    var tab: Tab = .start
    /// Kept to the server's limit of 60 letters.
    var clubName = "" {
        didSet {
            if clubName.count > Self.nameLimit { clubName = String(clubName.prefix(Self.nameLimit)) }
            if problem == .didntWork(.start) { problem = nil }
        }
    }
    private(set) var pickedBookID: ClubBookChoice.ID?
    /// Capitals, letters and numbers only, at most 6. Set it with `type(code:)`.
    private(set) var code = ""
    /// nil until the shelf has been looked at.
    private(set) var books: [ClubBookChoice]?
    private(set) var isStarting = false
    private(set) var isJoining = false
    private(set) var problem: Problem?

    static let codeLength = 6
    static let nameLimit = 60

    private let clubs: MyClubs
    private let shelf: any BookShelf
    private let network: any NetworkStatus

    init(clubs: MyClubs, shelf: any BookShelf, network: any NetworkStatus) {
        self.clubs = clubs
        self.shelf = shelf
        self.network = network
    }

    // MARK: What the screen shows

    /// The screen calls `networkChanged()` when this changes.
    var isOnline: Bool { network.isOnline }

    /// "No internet. You need it to start or join a club." on both tabs.
    /// The buttons follow only the phone's own state, so a tap can try again.
    var isOffline: Bool { !network.isOnline || problem == .offline }

    var canStart: Bool {
        !trimmedName.isEmpty && pickedBookID != nil && network.isOnline && !isStarting
    }

    var canJoin: Bool {
        code.count == Self.codeLength && network.isOnline && !isJoining
    }

    /// The hint under the code bar. It asks to check the code after a wrong one.
    var codeHint: String {
        if case .wrongCode = problem {
            "Check it with your friend. A code has 6 letters and numbers."
        } else {
            "A code has 6 letters and numbers."
        }
    }

    // MARK: Actions

    /// Call it from `.task`, and again when a download finishes.
    func loadBooks() async {
        do {
            let found = try await shelf.books().compactMap(ClubBookChoice.init)
            books = found
            // A picked book that left the shelf can't be picked any more.
            if let pickedBookID, !found.contains(where: { $0.id == pickedBookID }) {
                self.pickedBookID = nil
            }
        } catch is CancellationError {
            // The screen went away. It loads again when it comes back.
        } catch {
            books = books ?? []
        }
    }

    /// Tapping a book picks it. Tapping the picked book unpicks it.
    func pick(_ book: ClubBookChoice) {
        pickedBookID = pickedBookID == book.id ? nil : book.id
        if problem == .didntWork(.start) { problem = nil }
    }

    /// Small letters turn into capitals. Only letters and numbers go in.
    /// A wrong-code note goes away when the code changes.
    func type(code typed: String) {
        let cleaned = String(typed.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
            .prefix(Self.codeLength))
        guard cleaned != code else { return }
        code = cleaned
        if case .wrongCode = problem { problem = nil }
        if problem == .didntWork(.join) { problem = nil }
    }

    /// Starts the club and returns it, so the screen can open its chat. nil when it didn't work.
    func start() async -> Club? {
        guard canStart, let book = books?.first(where: { $0.id == pickedBookID }) else { return nil }
        isStarting = true
        defer { isStarting = false }
        do {
            let club = try await clubs.create(name: trimmedName, bookTitle: book.title, gutenbergID: book.id)
            problem = nil
            return club
        } catch {
            problem = problem(for: error, on: .start)
            return nil
        }
    }

    /// Joins the club with the typed code and returns it. nil when it didn't work.
    /// Joining a club I am already in just opens it.
    func join() async -> Club? {
        guard canJoin else { return nil }
        let code = code
        isJoining = true
        defer { isJoining = false }
        do {
            let club = try await clubs.join(code: code)
            problem = nil
            return club
        } catch ClubError.noClubWithCode {
            problem = .wrongCode(code)
            return nil
        } catch {
            problem = problem(for: error, on: .join)
            return nil
        }
    }

    /// The internet came back: a request that failed with no internet can be tried again.
    func networkChanged() {
        if network.isOnline, problem == .offline { problem = nil }
    }

    // MARK: Helpers

    private var trimmedName: String {
        clubName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func problem(for error: Error, on tab: Tab) -> Problem {
        AppError.from(error) == .noInternet ? .offline : .didntWork(tab)
    }
}
