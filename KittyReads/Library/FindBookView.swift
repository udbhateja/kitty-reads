import SwiftUI

/// Find a book: search Project Gutenberg by title or author.
struct FindBookView: View {
    @Bindable var model: FindBookModel

    @Environment(\.dismiss) private var dismiss
    /// True when Home pushed this screen. Then it shows the back arrow.
    @Environment(\.isPresented) private var isPresented

    var body: some View {
        VStack(spacing: 0) {
            ThinHeader(title: "Find a book", onBack: isPresented ? { dismiss() } : nil)
                .zIndex(1)

            SearchBar(
                text: $model.query,
                hasWords: model.hasWords,
                isSearching: model.isSearching,
                onSearch: model.submit,
                onClear: model.clear
            )
            // Tucks under the header's torn edge.
            .padding(.top, -TornEdge.depth)
            .safeAreaPadding(.top, TornEdge.depth)

            ScrollView {
                FindBookContent(model: model)
                    .padding(.top, 18)
                    .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color.page)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $model.bookToRead) { book in
            ReaderView(book: book)
        }
        // No back arrow and no swipe down: "Not now" is the way out.
        .fullScreenCover(item: $model.paywall) { paywall in
            PaywallView(model: paywall, onClose: model.closePaywall)
        }
    }
}

/// The part under the search bar. One view for each phase.
private struct FindBookContent: View {
    let model: FindBookModel

    var body: some View {
        switch model.phase {
        case .start:
            VStack(alignment: .leading, spacing: 10) {
                Text("Search free classics by title or author.")
                    .textStyle(.greeting)
                    .foregroundStyle(Color.ink)
                Text("Try “Jane Austen” or “Sherlock Holmes”. Books come from Project Gutenberg.")
                    .textStyle(.hint)
                    .foregroundStyle(Color.inkSoft)
            }
            .padding(.top, 8)
            .padding(.horizontal, Spacing.screenEdge)
            .frame(maxWidth: .infinity, alignment: .leading)

        case .searching:
            VStack(alignment: .leading, spacing: 22) {
                sectionLabel("Looking in Project Gutenberg")
                BookResultPlaceholder(titleWidth: 0.85, authorWidth: 0.55)
                BookResultPlaceholder(titleWidth: 0.65, authorWidth: 0.45)
                BookResultPlaceholder(titleWidth: 0.95, authorWidth: 0.55)
                BookResultPlaceholder(titleWidth: 0.7, authorWidth: 0.4)
            }
            .padding(.horizontal, Spacing.screenEdge)

        case .results(let books):
            LazyVStack(alignment: .leading, spacing: Spacing.betweenRows) {
                sectionLabel("Free books from Project Gutenberg")
                    .padding(.horizontal, Spacing.screenEdge)
                ForEach(books) { book in
                    BookResultItem(
                        book: book,
                        downloads: model.downloads,
                        onDownload: { Task { await model.download(book) } },
                        onRead: { model.read(book) }
                    )
                }
            }

        case .noResults(let asked):
            VStack(alignment: .leading, spacing: 14) {
                NoteStrip(icon: "magnifyingglass", text: "No book found for “\(asked)”.")
                Text("Check the spelling, or try the author’s name. Only free classics are here, not newer books.")
                    .textStyle(.hint)
                    .foregroundStyle(Color.inkSoft)
                    .padding(.horizontal, Spacing.screenEdge)
            }
            .padding(.top, 4)

        case .offline:
            NoteStrip(icon: "wifi.slash", text: "No internet.", buttonTitle: "Try again") {
                model.submit()
            }
            .padding(.top, 4)

        case .failed:
            NoteStrip(icon: "exclamationmark.triangle.fill", text: "That didn't work.", buttonTitle: "Try again") {
                model.submit()
            }
            .padding(.top, 4)
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .textStyle(.label)
            .foregroundStyle(Color.inkSoft)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A result row, and under it the note strip if its download failed.
/// The strip starts at the left edge, so the row gets its own side padding.
private struct BookResultItem: View {
    let book: GutenbergBook
    let downloads: BookDownloads
    let onDownload: () -> Void
    let onRead: () -> Void

    var body: some View {
        let state = downloads.state(of: book)
        VStack(alignment: .leading, spacing: 12) {
            BookResultRow(
                book: book,
                state: state,
                onDownload: onDownload,
                onRead: onRead
            )
            .padding(.horizontal, Spacing.screenEdge)

            if state == .failed {
                NoteStrip(
                    icon: "exclamationmark.triangle.fill",
                    text: "That didn't download.",
                    buttonTitle: "Try again"
                ) {
                    onDownload()
                }
            }
        }
    }
}

#Preview("Results") {
    let model = FindBookModel(
        bookSearch: FakeBookSearch(),
        downloads: BookDownloads(downloader: FakeBookDownloader(onPhone: [244]))
    )
    model.query = "doyle"
    return NavigationStack { FindBookView(model: model) }
        .task { await model.search(for: "doyle") }
}

#Preview("Downloading") {
    let model = FindBookModel(
        bookSearch: FakeBookSearch(),
        downloads: BookDownloads(downloader: FakeBookDownloader(steps: [0.45], delay: .seconds(3600)))
    )
    model.query = "doyle"
    return NavigationStack { FindBookView(model: model) }
        .task {
            await model.search(for: "doyle")
            model.downloads.start(FakeBookSearch.sample[0])
        }
}

#Preview("Download failed") {
    let model = FindBookModel(
        bookSearch: FakeBookSearch(),
        downloads: BookDownloads(downloader: FakeBookDownloader(error: .downloadFailed))
    )
    model.query = "doyle"
    return NavigationStack { FindBookView(model: model) }
        .task {
            await model.search(for: "doyle")
            await model.downloads.download(FakeBookSearch.sample[1])
        }
}

#Preview("Start") {
    NavigationStack {
        FindBookView(model: FindBookModel(
            bookSearch: FakeBookSearch(),
            downloads: BookDownloads(downloader: FakeBookDownloader())
        ))
    }
}

#Preview("Offline") {
    let model = FindBookModel(
        bookSearch: FakeBookSearch(result: .failure(.noInternet)),
        downloads: BookDownloads(downloader: FakeBookDownloader())
    )
    model.query = "doyle"
    return NavigationStack { FindBookView(model: model) }
        .task { await model.search(for: "doyle") }
}
