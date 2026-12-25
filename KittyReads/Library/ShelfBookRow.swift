import SwiftUI

/// One book on Home: cover, title, author, "Chapter 2 of 15" and the progress bar.
/// The whole row opens the book.
struct ShelfBookRow: View {
    let book: ShelfBook
    let onOpen: () -> Void
    /// VoiceOver's "Remove" on the row. It asks first, like the swipe.
    let onRemove: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .top, spacing: Spacing.betweenRows) {
                BookCover(id: book.coverID, title: book.title, pictureURL: book.cover)

                VStack(alignment: .leading, spacing: 8) {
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

                    if let chapterText = book.chapterText {
                        Spacer(minLength: 0)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(chapterText)
                                .textStyle(.label)
                                .foregroundStyle(Color.ink)
                            PaperProgressBar(value: book.progress)
                        }
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: Size.coverHeight, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(voiceOverText)
        .accessibilityAction(.default, onOpen)
        .accessibilityAction(named: "Remove", onRemove)
    }

    private var voiceOverText: String {
        let parts = [
            book.author.map { "\(book.title) by \($0)" } ?? book.title,
            book.chapterText,
            "Open the book",
        ]
        return parts.compactMap(\.self).joined(separator: ". ")
    }
}
