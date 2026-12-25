import SwiftUI

/// One search result: cover, title and author.
/// The Download, Downloading and Read states come with ticket 2.2.
struct BookResultRow: View {
    let book: GutenbergBook

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.betweenRows) {
            BookCover(id: book.id, title: book.title, pictureURL: book.coverURL)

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
            .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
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
    VStack(alignment: .leading, spacing: Spacing.betweenRows) {
        ForEach(FakeBookSearch.sample) { BookResultRow(book: $0) }
        BookResultPlaceholder()
    }
    .padding(Spacing.screenEdge)
    .background(Color.page)
}
