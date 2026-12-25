import SwiftUI

// The parts of the chat between the header and the typing bar (DESIGN.md, AI chat).

/// One question and what came back: the answer, "Looking in…", or a note strip.
struct ChatEntryView: View {
    let entry: ChatEntry
    let lookingText: String
    let closedChapterText: String?
    let problem: EntryProblem?
    let listen: ListenState
    let voiceProblem: VoiceProblem?
    let onListen: () -> Void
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
                AnswerView(
                    answer: answer,
                    closedChapterText: closedChapterText,
                    listen: listen,
                    voiceProblem: voiceProblem,
                    onListen: onListen
                )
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

/// The answer: plain `ink` text, then the chapter and the quoted line, or "No spoiler",
/// with the Listen button on the right. At the accessibility text sizes, Listen goes under the strip.
private struct AnswerView: View {
    let answer: MemberAnswer
    let closedChapterText: String?
    let listen: ListenState
    let voiceProblem: VoiceProblem?
    let onListen: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.insideAnswer) {
            Text(answer.text)
                .textStyle(.answer)
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Spacing.screenEdge)
                .textSelection(.enabled)

            stripAndListen

            switch voiceProblem {
            case .notWorking:
                NoteStrip(icon: "exclamationmark.triangle.fill", text: ChatWords.voiceFailed)
            case .usedUp:
                NoteStrip(icon: "cup.and.saucer.fill", text: ChatWords.voiceUsedUp)
            case nil:
                EmptyView()
            }
        }
    }

    private var stripAndListen: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: Spacing.insideAnswer))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return layout {
            strip
            if canListen {
                ListenButton(state: listen, action: onListen)
                    .padding(.trailing, Spacing.screenEdge)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    @ViewBuilder
    private var strip: some View {
        switch answer.kind {
        case .answer:
            if let quote = answer.quote {
                AnswerStrip(title: "Chapter \(quote.chapter)", text: quoted(quote.text), fill: .bookYellow, ink: .onYellow, trailing: stripTrailing)
                    .accessibilityLabel("From Chapter \(quote.chapter): \(quote.text)")
            } else {
                Spacer(minLength: 0)
            }
        case .spoiler:
            AnswerStrip(title: "No spoiler", text: closedChapterText, fill: .quiet, ink: .ink, trailing: stripTrailing)
        case .notFound:
            Spacer(minLength: 0)
        }
    }

    /// Next to Listen, the strip needs no edge of its own.
    private var stripTrailing: CGFloat {
        canListen && !dynamicTypeSize.isAccessibilitySize ? 0 : Spacing.screenEdge
    }

    private var canListen: Bool { !answer.voiceText.isBlank }
}

/// Listen, Loading… or Stop (DESIGN.md, AI chat, "Listen button").
/// It keeps the size it has with "Listen", so the strip next to it doesn't move.
private struct ListenButton: View {
    let state: ListenState
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 14

    var body: some View {
        Button(action: action) {
            // "Listen" sets the size in every state; the others sit on top of it.
            label(icon: "play.fill", text: "Listen")
                .opacity(state == .ready ? 1 : 0)
                .overlay {
                    switch state {
                    case .ready: EmptyView()
                    case .loading:
                        // Wider than "Listen", so it uses some of the side room.
                        Text("Loading…")
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.horizontal, -8)
                    case .playing: label(icon: "stop.fill", text: "Stop")
                    }
                }
        }
        .buttonStyle(ListenStyle())
        .paperLoading(state == .loading)
        .accessibilityLabel(accessibilityText)
    }

    private func label(icon: String, text: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: iconSize, weight: .bold))
            Text(text)
        }
    }

    private var accessibilityText: String {
        switch state {
        case .ready: "Listen to the answer"
        case .loading: "Loading the voice"
        case .playing: "Stop the voice"
        }
    }
}

/// A normal paper button, with less room at the sides than other buttons, as drawn.
private struct ListenStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textStyle(.button)
            .foregroundStyle(Color.onColor)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minWidth: Spacing.minTouch, minHeight: Size.buttonHeight)
            .background(PaperShape(.button).fill(Color.blueButton))
            .contentShape(PaperShape(.button))
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

/// A strip from the left under an answer: a bold first line, then the book's words.
private struct AnswerStrip: View {
    let title: String
    let text: String?
    let fill: Color
    let ink: Color
    var trailing: CGFloat = Spacing.screenEdge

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
        .padding(.trailing, trailing)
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
        case .nothingReadYet(let canRetry):
            strip(ChatWords.nothingReadYet, canRetry: canRetry)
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
    /// "Open Settings", for the microphone.
    var openSettings: () -> Void = {}

    var body: some View {
        switch note {
        case .offline:
            NoteStrip(icon: "wifi.slash", text: ChatWords.offline)
        case .dailyLimit:
            NoteStrip(icon: "cup.and.saucer.fill", text: ChatWords.dailyLimit)
        case .micOff:
            NoteStrip(icon: "mic.slash.fill", text: ChatWords.micOff, buttonTitle: "Open Settings") {
                openSettings()
            }
        case .heardNothing:
            NoteStrip(icon: "mic.fill", text: ChatWords.heardNothing)
        case .talkDidntWork:
            NoteStrip(icon: "exclamationmark.triangle.fill", text: ChatWords.talkDidntWork)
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
    /// The app can't tell where the reader is. Uday's words (via the manager, 26 Dec).
    nonisolated static let nothingReadYet = "Scroll down a little so I know where you are."
    static let offline = "No internet. You can still read your book."
    /// An upgrade button joins this later, with the paywall (ticket 11.4).
    static let dailyLimit = "You’ve asked all \(ServerLimits.dailyQuestions) questions for today. More come tomorrow."
    static let placeholder = "Ask in your language"
    static let micOff = "To talk, turn on the microphone."
    static let heardNothing = "I didn’t hear anything. Please try again."
    /// Not drawn. Agreed with Uday (via the manager, 25 Dec).
    static let talkDidntWork = "That didn’t work. Please try again."
    static let voiceFailed = "The voice isn’t working. You can still read the answer."
    /// The server's spoken replies for the day are used up. Not drawn; Uday's words (via the manager, 25 Dec).
    static let voiceUsedUp = "Spoken replies are used up for today. You can still read the answer."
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
func quoted(_ text: String) -> String {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let first = trimmed.first, !"“\"‘'".contains(first) else { return trimmed }
    return "“\(trimmed)”"
}
