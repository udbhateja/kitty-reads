import SwiftUI

/// The first screen: Home. Find a book, the reader and the clubs open from it.
struct RootView: View {
    @State private var findModel = FindBookModel(
        bookSearch: GutenbergSearch(),
        downloads: BookDownloads(downloader: GutenbergDownloader())
    )
    @State private var homeModel = AppHome.make()
    /// Remembers the language of each answer, so the quiz can ask in it.
    @State private var answers = LanguageNotingAnswerService(base: AppAnswerService.make())
    @State private var voices = AppVoice.makeService()
    @State private var quizzes = AppQuizService.make()

    var body: some View {
        NavigationStack {
            HomeView(model: homeModel, findModel: findModel)
                .keepsSwipeBack()
        }
        .environment(\.answerService, answers)
        .environment(\.voiceService, voices)
        .environment(\.quizService, quizzes)
        .task { await homeModel.watchNetwork() }
    }
}

#Preview {
    RootView()
}
