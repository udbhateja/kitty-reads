import SwiftUI

// The parts of the chat between the header and the typing bar (DESIGN.md, AI chat).

/// One question and what came back: the answer, "Looking in…", or a note strip.
struct ChatEntryView: View {
    let entry: ChatEntry
    let lookingText: String
    let closedChapterText: String?
    let problem: EntryProblem?
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MyMessage(question: entry.question, line: entry.line)

            switch entry.status {
            case .waiting:
                Text(lookingText)
                    .textStyle(.label)
                    .foregroundStyle(Color.inkSoft)
                    .padding(.horizontal, Spacing.screenEdge)
                    .accessibilityAddTraits(.updatesFrequently)
            case .failed:
                if let problem {
                    ProblemStrip(problem: problem, onRetry: onRetry)
                }
            case .answered(let answer):
                AnswerView(answer: answer, closedChapterText: closedChapterText)
            }
        }
    }
}

/// The reader's own question: a `myMessage` strip from the right,
/// with the line they asked about on top in `bookYellow`.
private struct MyMessage: View {
    let question: String
    let line: BookPassage?

    var body: some View {
        HugStack(minWidth: 200) {
            if let line {
                Text(quoted(line.text))
                    .textStyle(.quote)
                    .foregroundStyle(Color.onYellow)
                    .padding(.top, 12)
                    .padding(.bottom, 8)
                    .padding(.horizontal, Spacing.stripHorizontal)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.bookYellow)
                    .accessibilityLabel("About the line: \(line.text)")
            }
            Text(question)
                .textStyle(.myQuestion)
                .foregroundStyle(Color.onMyMessage)
                .padding(.top, 11)
                .padding(.bottom, 13)
                .padding(.horizontal, Spacing.stripHorizontal)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.myMessage)
        }
        .clipShape(PaperShape(.stripFromRight))
        // Long questions wrap and stop 22 pt from the left, as drawn.
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 22)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(line == nil ? "You asked: \(question)" : "You asked about the line: \(line?.text ?? ""). \(question)")
    }
}

/// The answer: plain `ink` text, then the chapter and the quoted line, or "No spoiler".
/// The Listen button (ticket 5.2) goes to the right of the strip.
private struct AnswerView: View {
    let answer: MemberAnswer
    let closedChapterText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.insideAnswer) {
            Text(answer.text)
                .textStyle(.answer)
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Spacing.screenEdge)
                .textSelection(.enabled)

            switch answer.kind {
            case .answer:
                if let quote = answer.quote {
                    AnswerStrip(title: "Chapter \(quote.chapter)", text: quoted(quote.text), fill: .bookYellow, ink: .onYellow)
                        .accessibilityLabel("From Chapter \(quote.chapter): \(quote.text)")
                }
            case .spoiler:
                AnswerStrip(title: "No spoiler", text: closedChapterText, fill: .quiet, ink: .ink)
            case .notFound:
                EmptyView()
            }
        }
    }
}

/// A strip from the left under an answer: a bold first line, then the book's words.
private struct AnswerStrip: View {
    let title: String
    let text: String?
    let fill: Color
    let ink: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .textStyle(Self.titleStyle)
            if let text {
                Text(text)
                    .textStyle(.quote)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(ink)
        .padding(.vertical, 6)
        .padding(.leading, Spacing.stripHorizontal)
        .padding(.trailing, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PaperShape(.stripFromLeft).fill(fill))
        .padding(.trailing, Spacing.screenEdge)
        .accessibilityElement(children: .combine)
    }

    private static let titleStyle = TextStyle(fontName: FontName.anek, weight: .bold, size: 16, lineHeight: 20, growsWith: .callout)
}

/// The note strip under a question whose answer didn't come.
private struct ProblemStrip: View {
    let problem: EntryProblem
    let onRetry: () -> Void

    var body: some View {
        switch problem {
        case .didntWork(let canRetry):
            strip(ChatWords.didntWork, canRetry: canRetry)
        case .badReply(let canRetry):
            strip(ChatWords.badReply, canRetry: canRetry)
        case .notSignedIn:
            NoteStrip(icon: "exclamationmark.triangle.fill", text: AppError.notSignedIn.errorDescription ?? "")
        }
    }

    @ViewBuilder
    private func strip(_ text: String, canRetry: Bool) -> some View {
        if canRetry {
            NoteStrip(icon: "exclamationmark.triangle.fill", text: text, buttonTitle: "Try again") {
                onRetry()
            }
        } else {
            NoteStrip(icon: "exclamationmark.triangle.fill", text: text)
        }
    }
}

/// The chat's own note strip, where the next answer would be.
struct ChatNoteStrip: View {
    let note: ChatNote

    var body: some View {
        switch note {
        case .offline:
            NoteStrip(icon: "wifi.slash", text: ChatWords.offline)
        case .dailyLimit:
            NoteStrip(icon: "cup.and.saucer.fill", text: ChatWords.dailyLimit)
        }
    }
}

/// Two outlined strips from the right. A tap asks the question.
struct SuggestedQuestions: View {
    let questions: [String]
    let onAsk: (String) -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: Spacing.betweenSuggestions) {
            ForEach(questions, id: \.self) { question in
                Button(question) { onAsk(question) }
                    .buttonStyle(SuggestionStyle())
                    .accessibilityHint("Asks this question")
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 22)
    }
}

private struct SuggestionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textStyle(.suggestion)
            .foregroundStyle(Color.blueText)
            .multilineTextAlignment(.leading)
            .padding(.leading, 20)
            .padding(.trailing, Spacing.stripHorizontal)
            .padding(.vertical, 10)
            .frame(minHeight: Size.buttonHeight)
            .background(PaperShape(.stripFromRight).fill(Color.page))
            .overlay {
                // The strip runs off the right edge, so its outline has no right side.
                PaperShape(.stripFromRight)
                    .stroke(Color.blueText, lineWidth: 2)
                    .padding(EdgeInsets(top: 1, leading: 1, bottom: 1, trailing: -4))
            }
            .contentShape(PaperShape(.stripFromRight))
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

/// The chat's words in one place (DESIGN.md, AI chat; agreed with Uday, 25 Dec).
enum ChatWords {
    static let didntWork = "That didn’t work."
    static let badReply = "Sorry, that answer came out wrong. Please ask again."
    static let offline = "No internet. You can still read your book."
    /// An upgrade button joins this later, with the paywall (ticket 11.4).
    static let dailyLimit = "You’ve asked all \(ServerLimits.dailyQuestions) questions for today. More come tomorrow."
    static let placeholder = "Ask in your language"
}

/// Stacks its parts at one width: as wide as the widest one needs, at least `minWidth`,
/// and never wider than the space it gets. Longer text wraps.
/// So a short question gets a short strip, and the line on top is just as wide.
private struct HugStack: Layout {
    var minWidth: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = width(for: proposal, subviews: subviews)
        let height = subviews.reduce(0) { $0 + $1.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for subview in subviews {
            let height = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
            subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height
        }
    }

    private func width(for proposal: ProposedViewSize, subviews: Subviews) -> CGFloat {
        let needed = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let wanted = max(needed, minWidth)
        guard let available = proposal.width else { return wanted }
        return min(wanted, available)
    }
}

/// Puts the book's words in curly quotes, unless they already have them.
private func quoted(_ text: String) -> String {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let first = trimmed.first, !"“\"‘'".contains(first) else { return trimmed }
    return "“\(trimmed)”"
}
