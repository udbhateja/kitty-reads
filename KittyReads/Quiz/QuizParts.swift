import SwiftUI

/// One answer to tap: a full-width paper button (DESIGN.md, Quiz, Choice).
/// One tap answers. After that, the right choice turns blue with a check,
/// my wrong choice gets my own color with an X, and the others are turned off.
struct ChoiceButton: View {
    enum Look {
        /// Before the answer: like an outlined button.
        case ready
        case right
        case myWrong
        /// Not picked and not right, after the answer: turned off.
        case other
    }

    let text: String
    let look: Look
    let cuts: CornerCuts
    let action: () -> Void

    /// Four fixed cuts, by turn. Never random.
    static let cuts: [CornerCuts] = [
        CornerCuts(topLeft: CGSize(width: 0, height: 3), topRight: CGSize(width: 3, height: 0),
                   bottomRight: CGSize(width: 0, height: 3), bottomLeft: CGSize(width: 3, height: 0)),
        CornerCuts(topLeft: CGSize(width: 3, height: 0), topRight: CGSize(width: 0, height: 3),
                   bottomRight: CGSize(width: 3, height: 0), bottomLeft: CGSize(width: 0, height: 3)),
        CornerCuts(topLeft: CGSize(width: 0, height: 2), topRight: CGSize(width: 2, height: 0),
                   bottomRight: CGSize(width: 2, height: 2), bottomLeft: CGSize(width: 2, height: 0)),
        CornerCuts(topLeft: CGSize(width: 2, height: 0), topRight: CGSize(width: 2, height: 3),
                   bottomRight: CGSize(width: 0, height: 0), bottomLeft: CGSize(width: 0, height: 3)),
    ]

    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 20

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(text)
                    .textStyle(.suggestion)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: iconSize, weight: .bold))
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(ink)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(PaperShape(cuts).fill(fill))
            .overlay {
                if look == .ready {
                    PaperShape(cuts).stroke(Color.blueText, lineWidth: 2).padding(1)
                }
            }
            .contentShape(PaperShape(cuts))
        }
        .buttonStyle(ChoicePressStyle())
        .accessibilityLabel(accessibilityText)
    }

    private var fill: Color {
        switch look {
        case .ready: .page
        case .right: .blueButton
        case .myWrong: .myMessage
        case .other: .quiet
        }
    }

    private var ink: Color {
        switch look {
        case .ready: .blueText
        case .right: .onColor
        case .myWrong: .onMyMessage
        case .other: .inkSoft
        }
    }

    private var icon: String? {
        switch look {
        case .right: "checkmark"
        case .myWrong: "xmark"
        case .ready, .other: nil
        }
    }

    private var accessibilityText: String {
        switch look {
        case .right: "\(text). Right answer"
        case .myWrong: "\(text). Your answer, not right"
        case .ready, .other: text
        }
    }
}

/// Pressed: 85% opacity, like the other paper buttons. Turned-off choices keep their own look.
private struct ChoicePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.85 : 1)
    }
}

/// The `bookYellow` quote strip from the AI chat: the chapter, then the book's line.
/// As wide as its words, at least 210 pt, and it stops 24 pt before the right edge. No Listen button.
struct QuoteStrip: View {
    let quote: BookPassage

    @ScaledMetric(relativeTo: .callout) private var minWidth: CGFloat = 210

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Chapter \(quote.chapter)")
                    .textStyle(Self.titleStyle)
                Text(quoted(quote.text))
                    .textStyle(.quote)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Color.onYellow)
            .padding(.vertical, 6)
            .padding(.leading, Spacing.stripHorizontal)
            .padding(.trailing, 22)
            // With very large text the scaled width would be wider than the phone.
            .frame(minWidth: min(minWidth, Self.widestMin), alignment: .leading)
            .background(PaperShape(.stripFromLeft).fill(Color.bookYellow))
            Spacer(minLength: Spacing.screenEdge)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("From Chapter \(quote.chapter): \(quote.text)")
    }

    private static let titleStyle = TextStyle(fontName: FontName.anek, weight: .bold, size: 16, lineHeight: 20, growsWith: .callout)
    /// Fits the smallest iPhone (320 pt) with the space on the right.
    private static let widestMin: CGFloat = 280
}

/// The quiz's main action: a bottom bar with a torn edge, like the Find bar.
/// Turned off, it is `quiet` with `inkSoft` words.
struct QuizBar: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .textStyle(.mainButton)
                .multilineTextAlignment(.center)
                .foregroundStyle(isOn ? Color.onColor : Color.inkSoft)
                .padding(.horizontal, Spacing.screenEdge)
                .padding(.top, TornEdge.depth)
                .frame(maxWidth: .infinity, minHeight: 72)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isOn)
        .background {
            // The shadow only moves up, onto the page.
            TornEdge(side: .top)
                .fill(isOn ? Color.pinkAction : Color.quiet)
                .compositingGroup()
                .shadow(color: .paperShadow, radius: 0, x: 0, y: -Size.shadowOffset)
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

/// "Making 5 questions from Chapters 1 and 2", then still `track` shapes where the parts will be:
/// the progress bar, two bars for the question and four choices. No spinner.
struct MakingQuestions: View {
    let text: String

    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(text)
                .textStyle(.label)
                .foregroundStyle(Color.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.updatesFrequently)

            VStack(alignment: .leading, spacing: 0) {
                PaperPlaceholder(height: Size.progressBar)
                    .padding(.top, 6)
                PaperPlaceholder(height: 20)
                    .padding(.top, 25)
                PaperPlaceholder(widthFraction: 0.62, height: 20)
                    .padding(.top, 10)
                VStack(spacing: 10) {
                    ForEach(ChoiceButton.cuts.indices, id: \.self) { index in
                        PaperShape(ChoiceButton.cuts[index])
                            .fill(Color.track)
                            .frame(height: 56 * scale)
                    }
                }
                .padding(.top, 23)
            }
            .accessibilityHidden(true)
        }
        .padding(.top, 16)
        .padding(.horizontal, Spacing.screenEdge)
    }
}

/// `blueHeader` with a torn edge, about half the screen: back arrow, "Your score",
/// the big score number and "of 5". VoiceOver reads "Your score, 4 of 5".
struct ScoreHeader: View {
    let score: Int
    /// 5, or fewer when the spoiler check dropped some.
    var total: Int = QuizRules.questions
    /// Room for the clock: the header sits behind it.
    var clockSpace: CGFloat = 0
    let onBack: () -> Void

    @ScaledMetric(relativeTo: .title) private var arrowSize: CGFloat = 22

    /// A picture, not text: it stays 300 pt (DESIGN.md, Growing text).
    private static let numberFont = Font.custom(FontName.anek, fixedSize: 300).weight(.heavy)
    private static let pullRoom: CGFloat = 300

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: arrowSize, weight: .bold))
                    .frame(minWidth: Spacing.minTouch, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(QuizWords.backToBook)
            .padding(.leading, 8)

            Text(QuizWords.yourScore)
                .textStyle(.screenTitle)
                .accessibilityAddTraits(.isHeader)
                .accessibilityLabel("\(QuizWords.yourScore), \(score) of \(total)")
                .padding(.top, 10)
                .padding(.horizontal, Spacing.screenEdge)

            HStack(alignment: .lastTextBaseline, spacing: 16) {
                Text(score, format: .number)
                    .font(Self.numberFont)
                    .shadow(color: .paperShadow, radius: 0, x: 7, y: 7)
                    // The font's own line is much taller than the number.
                    .frame(height: 250)
                    .accessibilityHidden(true)
                Text("of \(total)")
                    .textStyle(.memberName)
                    .accessibilityHidden(true)
            }
            .padding(.leading, 18)
            .padding(.trailing, Spacing.screenEdge)
            .padding(.top, 4)
        }
        .foregroundStyle(Color.onColor)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, clockSpace)
        .padding(.bottom, 30 + TornEdge.depth)
        .background {
            TornEdge(side: .bottom)
                .fill(Color.blueHeader)
                .compositingGroup()
                .shadow(color: .paperShadow, radius: 0, x: 0, y: Size.shadowOffset)
                // Pulled down past the top, it is still blue above.
                .padding(.top, -Self.pullRoom)
        }
    }
}
