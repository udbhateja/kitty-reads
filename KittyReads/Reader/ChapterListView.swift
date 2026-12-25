import SwiftUI

/// The chapter list, full screen (DESIGN.md, Reader, Chapter list).
///
/// Read chapters show their names. The current one is a `blueButton` row.
/// Later chapters show a `track` paper bar instead of the name, because some
/// names give the story away. Tapping a later chapter opens the skip message.
///
/// Under the reader's chapter: "Quiz me on Chapters 1 and 2", once Chapter 1 is finished.
struct ChapterListView: View {
    let model: ReaderModel
    /// "Quiz me on…". The reader closes the list and opens the quiz.
    let onQuiz: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var skip: SkipOffer?

    var body: some View {
        VStack(spacing: 0) {
            ListHeader { dismiss() }
                .zIndex(1)

            ScrollViewReader { reader in
                ScrollView {
                    rows
                        .padding(.top, 8 + TornEdge.depth)
                        .padding(.bottom, 34)
                }
                .padding(.top, -TornEdge.depth)
                .onAppear { reader.scrollTo(model.currentChapter, anchor: .center) }
            }
        }
        .background(Color.page)
        .overlay {
            if let skip {
                SkipMessage(
                    offer: skip,
                    text: skip.text(inClub: model.inClub, aiMemberCount: model.aiMemberCount),
                    onGo: { go(to: skip.to) },
                    onStay: { show(nil) }
                )
                .transition(.move(edge: .bottom))
            }
        }
    }

    private var rows: some View {
        let rows = model.chapterRows
        let firstHidden = rows.first { $0.state == .later }?.number
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                if row.number == firstHidden {
                    Text("Names of later chapters stay hidden, because some of them give the story away.")
                        .textStyle(.hint)
                        .foregroundStyle(Color.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 14)
                        .padding(.bottom, 8)
                        .padding(.horizontal, Spacing.screenEdge)
                }
                ChapterListRow(row: row) { tapped(row) }
                    .id(row.number)
                // Right above the hidden chapters, so it moves down with the reader's chapter.
                if row.number == model.reachedChapter, let words = QuizWords.quizMe(finished: model.finishedChapter) {
                    QuizMeButton(title: words, action: onQuiz)
                }
            }
        }
    }

    private func tapped(_ row: ChapterRow) {
        switch row.state {
        case .current:
            dismiss()
        case .read:
            go(to: row.number)
        case .later:
            show(model.skipOffer(for: row.number))
        }
    }

    private func go(to chapter: Int) {
        model.go(toChapter: chapter)
        dismiss()
    }

    private func show(_ offer: SkipOffer?) {
        withMotion(Motion.skipMessage, reduceMotion: reduceMotion) { skip = offer }
    }
}

/// "Quiz me on Chapters 1 and 2": an outlined button, 14 pt under the reader's chapter,
/// starting where the chapter names start (DESIGN.md, Quiz, Opening the quiz).
private struct QuizMeButton: View {
    let title: String
    let action: () -> Void

    /// The same room as a row's number and the gap after it, so the button lines up with the names.
    @ScaledMetric(relativeTo: .title) private var numberWidth: CGFloat = 42

    var body: some View {
        Button(action: action) {
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.paper(.outlined))
        .padding(.top, 14)
        .padding(.leading, Spacing.screenEdge + numberWidth + 14)
        .padding(.trailing, Spacing.screenEdge)
    }
}

/// `blueHeader` with a torn edge: "Chapters" and an X to close.
private struct ListHeader: View {
    let onClose: () -> Void

    @ScaledMetric(relativeTo: .title) private var iconSize: CGFloat = 20

    var body: some View {
        HStack {
            Text("Chapters")
                .textStyle(.screenTitle)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: iconSize, weight: .bold))
                    .frame(minWidth: 46, minHeight: 46)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Close")
        }
        .foregroundStyle(Color.onColor)
        .padding(.leading, Spacing.screenEdge)
        .padding(.trailing, 12)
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

/// One chapter: its number, and its name or a paper bar.
private struct ChapterListRow: View {
    let row: ChapterRow
    let action: () -> Void

    /// The number in the list, as drawn: Anek ExtraBold 30 / 36.
    private static let numberStyle = TextStyle(
        fontName: FontName.anek, weight: .heavy, size: 30, lineHeight: 36, growsWith: .title
    )
    /// Hidden names get bars of fixed widths, by turn. They never follow the real name.
    private static let hiddenWidths: [CGFloat] = [190, 150, 220, 170, 130, 200, 160]

    @ScaledMetric(relativeTo: .title) private var numberWidth: CGFloat = 42
    @ScaledMetric(relativeTo: .body) private var barScale: CGFloat = 1
    /// Grows with the text, so long names of two rows don't run together.
    @ScaledMetric(relativeTo: .body) private var padTop: CGFloat = 6
    @ScaledMetric(relativeTo: .body) private var padBottom: CGFloat = 4

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Text(row.number, format: .number)
                    .textStyle(Self.numberStyle)
                    .foregroundStyle(numberColor)
                    .frame(minWidth: numberWidth, alignment: .leading)

                if row.state == .later {
                    PaperShape(.bar)
                        .fill(Color.track)
                        // Never wider than the row, also with very large text.
                        .frame(maxWidth: Self.hiddenWidths[(row.number - 1) % Self.hiddenWidths.count] * barScale)
                        .frame(height: 18 * barScale)
                } else if let name = row.name {
                    Text(name)
                        .textStyle(.suggestion)
                        .foregroundStyle(row.state == .current ? Color.onColor : Color.ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, padTop)
            .padding(.bottom, padBottom)
            .padding(.horizontal, Spacing.screenEdge)
            .frame(maxWidth: .infinity, minHeight: Size.listRow, alignment: .leading)
            .background(row.state == .current ? Color.blueButton : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.voiceOverText)
        .accessibilityAddTraits(row.state == .current ? [.isButton, .isSelected] : .isButton)
    }

    private var numberColor: Color {
        switch row.state {
        case .current: .onColor
        case .read: .blueSmall
        case .later: .inkSoft
        }
    }
}

/// "Go to Chapter 5?" over the chapter list (DESIGN.md, Reader, Skip message).
/// A `quiet` paper piece at the bottom with a torn edge and a paper shadow on top.
/// A tap outside means stay. The list behind it doesn't change.
private struct SkipMessage: View {
    let offer: SkipOffer
    let text: String
    let onGo: () -> Void
    let onStay: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            // A tap outside the message means stay.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(perform: onStay)
                .accessibilityHidden(true)

            // With very large text, the message scrolls.
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }
            }
            .background {
                TornEdge(side: .top)
                    .fill(Color.quiet)
                    .compositingGroup()
                    .shadow(color: .paperShadow, radius: 0, x: 0, y: -Size.shadowOffset)
                    .padding(.top, -TornEdge.depth)
                    .ignoresSafeArea(edges: .bottom)
            }
            .padding(.top, 80)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { onStay() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(offer.title)
                .textStyle(.screenTitle)
                .foregroundStyle(Color.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 8)

            Text(text)
                .textStyle(.suggestion)
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 18)

            Button(action: onGo) {
                Text(offer.goButton).frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(.paper(.main))

            Button(action: onStay) {
                Text(offer.stayButton).frame(maxWidth: .infinity)
            }
            .buttonStyle(.paper(.outlined))
            .padding(.top, 10)
        }
        .padding(.top, 12)
        .padding(.bottom, 30)
        .padding(.horizontal, Spacing.screenEdge)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
