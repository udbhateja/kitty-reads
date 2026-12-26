import SwiftUI

/// A PDF in the reader (ticket 2.3.1): the thin header with the book's name, the pages,
/// and a bottom row with "Page 12 of 306" and the progress bar.
///
/// The AI member stays off until Uday decides how a PDF gets chapters: "Ask" is turned
/// off, there is no chapter list (so no quiz), and a picked line has no Ask or Translate.
///
/// On a scanned page, a picture with no words, "Read page" takes Ask's place (ticket 2.3.2).
/// A tap sends a picture of that one page to be read, and shows its words with Listen.
/// Nothing else from a PDF goes to the server.
struct PDFReadingScreen: View {
    let model: ReaderModel
    let book: OpenedBook
    let start: ReadingPlace?
    let onBack: () -> Void

    @Environment(\.pageReader) private var pageReader
    @Environment(\.voiceService) private var voice
    @State private var pages: (any PDFPageSource)?
    @State private var reading: PageReading?

    init(model: ReaderModel, book: OpenedBook, start: ReadingPlace?, pages: (any PDFPageSource)? = nil, onBack: @escaping () -> Void) {
        self.model = model
        self.book = book
        self.start = start
        self.onBack = onBack
        _pages = State(initialValue: pages ?? PhonePDFPages(file: model.book.file))
    }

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

            PDFBottomRow(model: model, readsPage: readsPage) { readPage() }
        }
        .background(Color.page)
        .overlay {
            if let reading {
                PageReadingView(model: reading) { self.reading = nil }
            }
        }
    }

    /// True on a page with no words PDFKit can read.
    private var readsPage: Bool {
        guard let page = model.page, let pages else { return false }
        return !pages.hasWords(onPage: page)
    }

    private func readPage() {
        guard let page = model.page, let pages else { return }
        reading = PageReading(
            page: page,
            pages: pages,
            reader: pageReader,
            voice: voice,
            member: AIMember.members(count: model.aiMemberCount)[0].voice
        )
    }
}

/// "Page 12 of 306" and the progress bar, then "Ask", turned off, or "Read page" on a
/// page with no words.
private struct PDFBottomRow: View {
    let model: ReaderModel
    let readsPage: Bool
    let onReadPage: () -> Void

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

            if readsPage {
                ReadPageButton(action: onReadPage)
            } else {
                AskMemberButton(member: AIMember.members(count: model.aiMemberCount)[0]) {}
                    .disabled(true)
                    .accessibilityHint("Not for PDFs yet.")
            }
        }
        // As in the EPUB's bottom row: past this size the two break into letters.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.vertical, 8)
        .padding(.leading, Spacing.screenEdge)
        .padding(.trailing, 16)
        .background(Color.page.ignoresSafeArea(edges: .bottom))
    }
}
