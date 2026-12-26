import SwiftUI

/// The first screen: Home. Find a book, the reader and the clubs open from it.
struct RootView: View {
    @State private var findModel: FindBookModel
    @State private var homeModel: HomeModel
    /// Free or Member, read from Apple on the phone.
    @State private var membership: Membership
    /// Remembers the language of each answer, so the quiz can ask in it.
    @State private var answers = LanguageNotingAnswerService(base: AppAnswerService.make())
    @State private var voices = AppVoice.makeService()
    @State private var quizzes = AppQuizService.make()
    @State private var lineTranslator = AppLineTranslator.make()
    @State private var pageReader = AppPageReader.make()

    init() {
        let home = AppHome.make()
        let membership = AppMembership.make()
        let limit = ShelfLimit(
            membership: membership,
            shelf: PhoneBookShelf(),
            network: home.network,
            clubBooks: { home.clubs.bookIDs }
        )
        _homeModel = State(initialValue: home)
        _membership = State(initialValue: membership)
        _findModel = State(initialValue: FindBookModel(
            bookSearch: GutenbergSearch(),
            downloads: BookDownloads(downloader: GutenbergDownloader()),
            importer: PhoneBookImporter(),
            limit: limit
        ))
    }

    var body: some View {
        NavigationStack {
            HomeView(model: homeModel, findModel: findModel, membership: membership)
                .keepsSwipeBack()
        }
        .environment(\.answerService, answers)
        .environment(\.voiceService, voices)
        .environment(\.quizService, quizzes)
        .environment(\.lineTranslator, lineTranslator)
        .environment(\.pageReader, pageReader)
        .task { await homeModel.watchNetwork() }
        .task { await membership.watch() }
        // A parent said yes after the reader left the paywall.
        .fullScreenCover(item: $membership.approvedLater) { plan in
            ThanksView(plan: plan, backTitle: MembershipWords.goToMyBooks) {
                membership.approvedLater = nil
            }
        }
    }
}

#Preview {
    RootView()
}
