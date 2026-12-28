import SwiftUI

/// A PDF in the reader (tickets 2.3.1 and 2.3.3): the thin header with the book's name,
/// the pages, and a bottom row like an EPUB's: "Chapter 2 of 9" with the page when there is
/// room, the progress bar, and "Ask".
///
/// A PDF's chapters come from its outline, or blocks of 15 pages (`PDFChapters`). The chapter
/// list works as for an EPUB. Ask sends only text from pages with words in chapters the reader
/// has reached (`PDFText`). There is no quiz, and a picked line has no Ask or Translate.
///
/// On a scanned page, a picture with no words, "Read page" takes Ask's place (ticket 2.3.2).
/// A tap sends a picture of that one page to be read, and shows its words with Listen.
struct PDFReadingScreen: View {
    let model: ReaderModel
    let book: OpenedBook
    let start: ReadingPlace?
    let onBack: () -> Void
    let onChapters: () -> Void
    let onAsk: () -> Void

    @Environment(\.pageReader) private var pageReader
    @Environment(\.voiceService) private var voice
    @State private var pages: (any PDFPageSource)?
    @State private var reading: PageReading?

    init(
        model: ReaderModel,
        book: OpenedBook,
        start: ReadingPlace?,
        pages: (any PDFPageSource)? = nil,
        onBack: @escaping () -> Void,
        onChapters: @escaping () -> Void = {},
        onAsk: @escaping () -> Void = {}
    ) {
        self.model = model
        self.book = book
        self.start = start
        self.onBack = onBack
        self.onChapters = onChapters
        self.onAsk = onAsk
        _pages = State(initialValue: pages ?? PhonePDFPages(file: model.book.file))
    }

    var body: some View {
        VStack(spacing: 0) {
            BookNameHeader(title: model.book.title, onBack: onBack)
                .zIndex(1)

            if let publication = book.publication {
                PDFReader(publication: publication, start: start, jump: model.jump) { place in
                    model.moved(to: place)
                } onPage: { page in
                    model.showedPage(page)
                }
                // Tucks under the header's torn edge.
                .padding(.top, -TornEdge.depth)
            } else {
                Spacer()
            }

            PDFBottomRow(model: model, ask: askState, onChapters: onChapters, onAsk: onAsk) { readPage() }
        }
        .background(Color.page)
        .overlay {
            if let reading {
                PageReadingView(model: reading) { self.reading = nil }
            }
        }
    }

    private var askState: PDFAsk {
        PDFAsk(pageHasWords: model.page.flatMap { page in pages?.hasWords(onPage: page) },
               pdfHasWords: pages?.hasAnyWords ?? false)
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

/// What sits in Ask's place in the PDF reader's bottom row.
nonisolated enum PDFAsk: Equatable {
    /// A scanned page: "Read page" (ticket 2.3.2).
    case readPage
    /// "Ask" opens the AI member chat (ticket 2.3.3).
    case ask
    /// "Ask", turned off, with why for VoiceOver.
    case off(hint: String)

    /// For a PDF where no page has words.
    static let scannedHint = "Not for scanned PDFs."

    /// - Parameters:
    ///   - pageHasWords: whether the page on screen has words. nil until a page shows.
    ///   - pdfHasWords: whether any page of the PDF has words. With none, Ask has nothing to send.
    init(pageHasWords: Bool?, pdfHasWords: Bool) {
        if pageHasWords == false {
            self = .readPage
        } else if !pdfHasWords {
            self = .off(hint: Self.scannedHint)
        } else {
            self = .ask
        }
    }
}

/// "Chapter 2 of 9 · Page 12 of 306" with the list icon, the progress bar under it, then
/// "Ask", or "Read page" on a page with no words. The page goes when there is no room for it.
private struct PDFBottomRow: View {
    let model: ReaderModel
    let ask: PDFAsk
    let onChapters: () -> Void
    let onAsk: () -> Void
    let onReadPage: () -> Void

    @ScaledMetric(relativeTo: .callout) private var iconSize: CGFloat = 17

    var body: some View {
        HStack(spacing: 18) {
            chapterButton
            switch ask {
            case .readPage:
                ReadPageButton(action: onReadPage)
            case .ask:
                AskMemberButton(member: member, action: onAsk)
                    .accessibilityShowsLargeContentViewer { Text("Ask") }
            case .off(let hint):
                AskMemberButton(member: member) {}
                    .disabled(true)
                    .accessibilityHint(hint)
            }
        }
        // As in the EPUB's bottom row: past this size the two break into letters.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.vertical, 8)
        .padding(.leading, Spacing.screenEdge)
        .padding(.trailing, 16)
        .background(Color.page.ignoresSafeArea(edges: .bottom))
    }

    private var member: AIMember { AIMember.members(count: model.aiMemberCount)[0] }

    private var chapterButton: some View {
        let chapterText = model.chapterText ?? ""
        let pageText = model.pageText
        return Button(action: onChapters) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "list.bullet")
                        .font(.system(size: iconSize, weight: .bold))
                        .foregroundStyle(Color.blueSmall)
                    ViewThatFits(in: .horizontal) {
                        if let pageText {
                            label("\(chapterText) · \(pageText)")
                            if let page = model.page {
                                label("\(chapterText) · Page \(page)")
                            }
                        }
                        label(chapterText)
                    }
                }
                PaperProgressBar(value: model.bookProgress)
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityShowsLargeContentViewer { Label(chapterText, systemImage: "list.bullet") }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([chapterText, pageText].compactMap(\.self).joined(separator: ", ") + ". Open the chapter list")
        .accessibilityValue(Text(model.bookProgress, format: .percent.precision(.fractionLength(0))))
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .textStyle(.label)
            .foregroundStyle(Color.ink)
    }
}
