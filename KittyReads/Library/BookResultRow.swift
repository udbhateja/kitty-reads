import SwiftUI

/// One search result: cover, title, author, then one button for its download state.
struct BookResultRow: View {
    let book: GutenbergBook
    let state: BookDownloads.State
    let onDownload: () -> Void
    let onRead: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.betweenRows) {
            BookCover(id: book.id, title: book.title, pictureURL: book.coverURL)

            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(book.title)
                        .textStyle(.suggestion)
                        .foregroundStyle(Color.ink)
                    if let author = book.author {
                        Text(author)
                            .textStyle(.hint)
                            .foregroundStyle(Color.inkSoft)
                    }
                }
                .accessibilityElement(children: .combine)

                DownloadButton(title: book.title, state: state, onDownload: onDownload, onRead: onRead)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The row's one button. "Download", then "Downloading…" under a progress bar,
/// then an outlined "Read" with "On your phone".
private struct DownloadButton: View {
    let title: String
    let state: BookDownloads.State
    let onDownload: () -> Void
    let onRead: () -> Void

    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 16

    var body: some View {
        switch state {
        case .notOnPhone, .failed:
            Button(action: onDownload) {
                buttonLabel(isDownloading: false)
            }
            .buttonStyle(.paper(.normal))
            .accessibilityLabel("Download \(title)")
            .padding(.top, 10)

        case .downloading(let fraction):
            VStack(alignment: .leading, spacing: 8) {
                PaperProgressBar(value: fraction, accessibilityText: "Downloading \(title)")
                Button {} label: {
                    buttonLabel(isDownloading: true)
                }
                .buttonStyle(.paper(.normal))
                .paperLoading(true)
                .accessibilityHidden(true)
            }
            .padding(.top, 8)

        case .onPhone:
            // At large text sizes "On your phone" goes under the button.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { readButton; onYourPhone }
                VStack(alignment: .leading, spacing: 8) { readButton; onYourPhone }
            }
            .padding(.top, 10)
        }
    }

    /// Both labels take the room of the wider one,
    /// so the button keeps its size when "Download" turns into "Downloading…".
    private func buttonLabel(isDownloading: Bool) -> some View {
        ZStack {
            // At the largest text sizes the arrow goes above the word.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { icon("arrow.down"); oneWord("Download") }
                VStack(spacing: 4) { icon("arrow.down"); oneWord("Download") }
            }
            .opacity(isDownloading ? 0 : 1)

            oneWord("Downloading…")
                .opacity(isDownloading ? 1 : 0)
        }
        .frame(minWidth: 114) // 150 pt with the button's padding, as drawn.
    }

    /// A one-word label shrinks a little at the largest text sizes
    /// instead of breaking in the middle of the word.
    private func oneWord(_ text: String) -> some View {
        Text(text)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    private var readButton: some View {
        Button("Read", action: onRead)
            .buttonStyle(.paper(.outlined))
            .accessibilityLabel("Read \(title)")
    }

    private var onYourPhone: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            icon("checkmark")
                .foregroundStyle(Color.blueSmall)
            Text("On your phone")
                .textStyle(.label)
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: iconSize, weight: .bold))
            .accessibilityHidden(true)
    }
}

/// `track` paper shapes where a result will be, while searching. No spinner.
struct BookResultPlaceholder: View {
    var titleWidth: CGFloat = 0.8
    var authorWidth: CGFloat = 0.5

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.betweenRows) {
            PaperShape(.cover)
                .fill(Color.track)
                .frame(width: Size.coverWidth, height: Size.coverHeight)

            VStack(alignment: .leading, spacing: 10) {
                PaperPlaceholder(widthFraction: titleWidth, height: 18)
                PaperPlaceholder(widthFraction: authorWidth, height: 14)
            }
            .padding(.top, 4)
        }
        .accessibilityHidden(true)
    }
}

#Preview {
    let books = FakeBookSearch.sample
    let states: [BookDownloads.State] = [.notOnPhone, .downloading(0.45), .onPhone, .failed]
    VStack(alignment: .leading, spacing: Spacing.betweenRows) {
        ForEach(Array(zip(books, states)), id: \.0.id) { book, state in
            BookResultRow(book: book, state: state, onDownload: {}, onRead: {})
        }
        BookResultPlaceholder()
    }
    .padding(Spacing.screenEdge)
    .background(Color.page)
}
