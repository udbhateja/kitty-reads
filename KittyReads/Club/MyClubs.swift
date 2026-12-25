import Foundation
import Observation

/// "My clubs" on Home, and creating or joining a club.
///
/// Shows the clubs saved on the phone first, then the server's list.
/// With no internet the saved list stays, and `isFromPhone` is true.
@MainActor
@Observable
final class MyClubs {
    private(set) var clubs: [Club] = []
    /// True while the list is the one saved on the phone, not the server's.
    private(set) var isFromPhone = false
    private(set) var isLoading = false
    /// True when the last load failed with no internet.
    private(set) var isOffline = false
    /// How many friends are in each club, for the rows on Home.
    private(set) var memberCounts: [Club.ID: Int] = [:]
    /// The short sentence for a note strip, or nil.
    private(set) var errorMessage: String?

    private let service: any ClubService
    private let cache: ClubCache

    init(service: any ClubService, cache: ClubCache) {
        self.service = service
        self.cache = cache
    }

    /// Call it from `.task` on Home, and again on pull to refresh.
    func load() async {
        if clubs.isEmpty, let saved = await savedClubs() {
            clubs = saved
            memberCounts = await savedMemberCounts()
            isFromPhone = true
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let fresh = try await service.myClubs()
            clubs = fresh
            isFromPhone = false
            isOffline = false
            errorMessage = nil
            await save()
            await loadMemberCounts()
        } catch {
            // Cancelled because the screen went away: nothing to show.
            guard !Task.isCancelled else { return }
            isOffline = error as? AppError == .noInternet
            errorMessage = message(for: error)
        }
    }

    /// Makes a club for a free book and returns it, so the app can open its chat.
    func create(name: String, bookTitle: String, gutenbergID: Int) async throws -> Club {
        let club = try await service.createClub(name: name, bookTitle: bookTitle, gutenbergID: gutenbergID)
        await add(club)
        return club
    }

    /// Joins with a 6-letter code. A wrong code throws `ClubError.noClubWithCode`,
    /// whose text is the line the Join screen shows.
    func join(code: String) async throws -> Club {
        let club = try await service.joinClub(code: code)
        await add(club)
        return club
    }

    /// True when one of my clubs reads this book.
    /// - Parameter bookID: the reader's ID, such as "gutenberg-2852".
    func hasClub(readingBook bookID: String) -> Bool {
        clubs.contains { club in club.gutenbergID.map(ClubScreenModel.readerID(of:)) == bookID }
    }

    /// The books of my clubs, as reader IDs. They don't count toward the Free shelf.
    var bookIDs: Set<String> {
        Set(clubs.compactMap { club in club.gutenbergID.map(ClubScreenModel.readerID(of:)) })
    }

    /// One club's chat and members, for the club screen.
    /// The app shows clubs only after login, so the reader is signed in. If not,
    /// a made-up ID keeps the screen working: it shows the saved chat, and the
    /// server refuses anything else.
    func room(for club: Club) -> ClubRoom {
        ClubRoom(club: club, myUserID: service.currentUserID ?? UUID(), service: service, cache: cache)
    }

    /// For sign out: forget the clubs here and on the phone.
    func clear() async {
        clubs = []
        memberCounts = [:]
        do {
            try await cache.removeAll()
        } catch {
            // Only saved copies. The next load writes over them anyway.
        }
    }

    // MARK: Helpers

    private func add(_ club: Club) async {
        clubs.removeAll { $0.id == club.id }
        clubs.insert(club, at: 0)
        await save()
    }

    private func savedClubs() async -> [Club]? {
        do {
            return try await cache.clubs()
        } catch {
            return nil // A broken saved copy: just wait for the server.
        }
    }

    /// A count that doesn't load keeps the last one. The list itself is fine.
    private func loadMemberCounts() async {
        do {
            for club in clubs {
                memberCounts[club.id] = try await service.members(of: club.id).count
            }
            try await cache.saveMemberCounts(memberCounts)
        } catch {
            // Only the numbers on the rows. The next load tries again.
        }
    }

    private func savedMemberCounts() async -> [Club.ID: Int] {
        do {
            return try await cache.memberCounts() ?? [:]
        } catch {
            return [:] // A broken saved copy: just wait for the server.
        }
    }

    private func save() async {
        do {
            try await cache.saveClubs(clubs)
        } catch {
            // The saved copy is only for offline. The screen is still right.
        }
    }

    private func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? AppError.from(error).errorDescription ?? ""
    }
}
