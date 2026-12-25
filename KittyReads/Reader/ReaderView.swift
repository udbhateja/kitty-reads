import SwiftUI

/// The reader: the book where you left it.
/// Ticket 3.1 shows a thin header and the book. The chapter header, progress
/// and Ask come in later tickets.
struct ReaderView: View {
    @State private var model: ReaderModel
    @Environment(\.dismiss) private var dismiss

    init(book: ReaderBook) {
        _model = State(initialValue: ReaderModel(book: book))
    }

    /// For previews.
    init(model: ReaderModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        VStack(spacing: 0) {
            ReaderHeader(title: model.book.title) { dismiss() }
                .zIndex(1)

            ReaderContent(model: model)
                // Tucks under the header's torn edge.
                .padding(.top, -TornEdge.depth)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Color.page)
        .toolbar(.hidden, for: .navigationBar)
        .task { await model.open() }
    }
}

/// One view for each phase.
private struct ReaderContent: View {
    let model: ReaderModel

    var body: some View {
        switch model.phase {
        case .opening:
            OpeningBook()
                .safeAreaPadding(.top, TornEdge.depth)

        case .failed:
            NoteStrip(
                icon: "exclamationmark.triangle.fill",
                text: "This book didn’t open.",
                buttonTitle: "Try again"
            ) {
                await model.open()
            }
            .padding(.top, TornEdge.depth + 12)
            .frame(maxHeight: .infinity, alignment: .top)

        case .reading(let book, let start):
            if let publication = book.publication {
                EPUBReader(publication: publication, start: start) { place in
                    model.moved(to: place)
                }
                .ignoresSafeArea(edges: .bottom)
            }
        }
    }
}

/// Thin `blueHeader` with the back arrow and the book's name in `label`
/// (DESIGN.md, Reader states). Like `ThinHeader`, with the smaller title.
private struct ReaderHeader: View {
    let title: String
    let onBack: () -> Void

    @ScaledMetric(relativeTo: .title) private var arrowSize: CGFloat = 22

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: arrowSize, weight: .bold))
                    .frame(minWidth: Spacing.minTouch, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Back")

            Text(title)
                .textStyle(.label)
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)
        }
        .foregroundStyle(Color.onColor)
        .padding(.leading, 8)
        .padding(.trailing, 16)
        .frame(minHeight: Size.thinHeader)
        .padding(.bottom, TornEdge.depth)
        .background {
            TornEdge(side: .bottom)
                .fill(Color.blueHeader)
                .compositingGroup()
                .shadow(color: .paperShadow, radius: 0, x: 0, y: Size.shadowOffset)
                .ignoresSafeArea(edges: .top)
        }
    }
}

/// "Opening your book", then still `track` bars where the text will be. No spinner.
private struct OpeningBook: View {
    /// One list per paragraph, one width per line, as drawn. Fixed, never random.
    private static let paragraphs: [[CGFloat]] = [
        [1, 0.96, 1, 0.93, 0.58],
        [0.98, 0.34],
        [1, 0.94, 1, 0.97, 1, 0.76],
        [0.96, 1, 0.45],
        [1, 0.97, 0.93, 1, 0.68],
        [0.98, 1, 0.95, 0.52],
    ]

    /// Bars sit 27 pt apart, like lines of book text. A paragraph ends with 9 pt more.
    @ScaledMetric(relativeTo: .body) private var lineGap: CGFloat = 14
    @ScaledMetric(relativeTo: .body) private var paragraphGap: CGFloat = 23

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Opening your book")
                .textStyle(.label)
                .foregroundStyle(Color.inkSoft)
                .padding(.bottom, 18)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Self.paragraphs.indices, id: \.self) { paragraph in
                    let lines = Self.paragraphs[paragraph]
                    ForEach(lines.indices, id: \.self) { line in
                        PaperPlaceholder(widthFraction: lines[line], height: 13)
                            .padding(.bottom, line == lines.count - 1 ? paragraphGap : lineGap)
                    }
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.top, 14)
        .padding(.horizontal, Spacing.screenEdge)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
    }
}

#Preview("Opening") {
    NavigationStack {
        ReaderView(model: ReaderModel(book: FakeBookOpener.sampleBook, opener: FakeBookOpener(delay: .seconds(3600))))
    }
}

#Preview("Didn't open") {
    NavigationStack {
        ReaderView(model: ReaderModel(book: FakeBookOpener.sampleBook, opener: FakeBookOpener(fails: true)))
    }
}
