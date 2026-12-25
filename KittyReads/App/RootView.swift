import SwiftUI

/// The first screen. Until Home is built, the app opens on Find a book.
struct RootView: View {
    @State private var findModel = FindBookModel(bookSearch: GutenbergSearch())

    var body: some View {
        NavigationStack {
            FindBookView(model: findModel)
        }
    }
}

#Preview {
    RootView()
}
