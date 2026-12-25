import SwiftUI

/// One club: its chat and its members. It opens from a club on Home,
/// and right after starting or joining a club.
struct ClubView: View {
    @State private var model: ClubScreenModel

    @Environment(\.dismiss) private var dismiss
    @State private var reading: ReaderBook?

    init(model: ClubScreenModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        VStack(spacing: 0) {
            StraightHeader(title: model.club.name, subtitle: model.club.bookTitle) { dismiss() }
            WordTabs(tabs: [.init(.chat, "Chat"), .init(.members, "Members"), .init(.recaps, "Recaps")],
                     selected: $model.tab)

            switch model.tab {
            case .chat:
                ClubChatView(model: model) { reading = model.readerBook }
            case .members:
                ClubMembersView(model: model)
            case .recaps:
                RecapsTabView(model: model.recaps)
            }
        }
        .background(Color.page)
        .toolbar(.hidden, for: .navigationBar)
        // The agree message and the recap warning cover the record bar and the header.
        .overlay {
            if model.tab == .recaps, model.recaps.message != nil {
                RecapsMessageView(model: model.recaps)
                    .transition(.move(edge: .bottom))
            }
        }
        .motion(Motion.removeMessage, value: model.recaps.message)
        .navigationDestination(item: Bindable(model.recaps).opened) { destination in
            switch destination {
            case .meeting(let meeting):
                MeetingView(model: meeting)
            case .recap(let recap):
                RecapScreen(recap: recap, room: model.room) { model.recaps.opened = nil }
                    .toolbar(.hidden, for: .navigationBar)
            }
        }
        // Stops when the screen goes away, and starts again when it comes back.
        .task { await model.open() }
        .navigationDestination(item: $reading) { book in
            ReaderView(model: ReaderModel(book: book, inClub: true))
        }
    }
}

#if DEBUG
#Preview("Chat") {
    NavigationStack {
        ClubView(model: ClubPreview.model())
    }
}

/// Sample clubs for previews and for checking the screen in the simulator.
enum ClubPreview {
    static let me = UUID()
    static let asha = UUID()
    static let ritu = UUID()

    static let club = Club(
        id: UUID(), name: "Sunday Kitty", inviteCode: "KT7Q4M",
        bookTitle: "The Hound of the Baskervilles", gutenbergID: 2852, createdAt: .now
    )

    static func model(myChapter: Int = 2) -> ClubScreenModel {
        let service = FakeClubService(myUserID: me, clubs: [club], members: [
            ClubMember(userID: me, name: "Neha", currentChapter: myChapter, chapterProgress: 0.15, joinedAt: .now),
            ClubMember(userID: asha, name: "Asha", currentChapter: 2, chapterProgress: 0.1, joinedAt: .now),
            ClubMember(userID: ritu, name: "Ritu", currentChapter: 9, chapterProgress: 0.6, joinedAt: .now),
        ])
        let room = ClubRoom(club: club, myUserID: me, service: service,
                            cache: ClubCache(folder: .temporaryDirectory.appending(path: "club-preview")))
        return ClubScreenModel(
            room: room,
            downloads: BookDownloads(downloader: FakeBookDownloader()),
            places: NoReadingPlaces(),
            network: FakeNetworkStatus()
        )
    }
}

/// For previews and tests: no book was opened.
struct NoReadingPlaces: ReadingPlaces {
    func furthestPlace(inBook id: String) async -> FurthestPlace? { nil }
}
#endif
