import SwiftUI

/// A PDF in the reader (ticket 2.3.1): the thin header with the book's name, the pages,
/// and a bottom row with "Page 12 of 306" and the progress bar.
///
/// The AI member stays off until Uday decides how a PDF gets chapters: "Ask" is turned
/// off, there is no chapter list (so no quiz), and a picked line has no Ask or Translate.
/// Nothing from a PDF goes to the server.
struct PDFReadingScreen: View {
    let model: ReaderModel
    let book: OpenedBook
    let start: ReadingPlace?
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            BookNameHeader(title: model.book.title, onBack: onBack)
                .zIndex(1)

            if let publication = book.publication {
                PDFReader(publication: publication, start: start) { place in
                    model.moved(to: place)
                } onPage: { page in
                    model.showedPage(page)
                }
                // Tucks under the header's torn edge.
                .padding(.top, -TornEdge.depth)
            } else {
                Spacer()
            }

            PDFBottomRow(model: model)
        }
        .background(Color.page)
    }
}

/// "Page 12 of 306" and the progress bar, then "Ask", turned off.
private struct PDFBottomRow: View {
    let model: ReaderModel

    var body: some View {
        let pageText = model.pageText ?? ""
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(pageText)
                    .textStyle(.label)
                    .foregroundStyle(Color.ink)
                PaperProgressBar(value: model.bookProgress)
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(pageText)
            .accessibilityValue(Text(model.bookProgress, format: .percent.precision(.fractionLength(0))))

            AskMemberButton(member: AIMember.members(count: model.aiMemberCount)[0]) {}
                .disabled(true)
                .accessibilityHint("Not for PDFs yet.")
        }
        // As in the EPUB's bottom row: past this size the two break into letters.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.vertical, 8)
        .padding(.leading, Spacing.screenEdge)
        .padding(.trailing, 16)
        .background(Color.page.ignoresSafeArea(edges: .bottom))
    }
}
