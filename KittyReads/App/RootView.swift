import SwiftUI

/// The first screen: Home. Find a book, the reader and the clubs open from it.
struct RootView: View {
    @State private var findModel = FindBookModel(
        bookSearch: GutenbergSearch(),
        downloads: BookDownloads(downloader: GutenbergDownloader())
    )
    @State private var homeModel = AppHome.make()
    @State private var answers = AppAnswerService.make()

    var body: some View {
        NavigationStack {
            HomeView(model: homeModel, findModel: findModel)
        }
        .environment(\.answerService, answers)
        .task { await homeModel.watchNetwork() }
    }
}

#Preview {
    RootView()
}
