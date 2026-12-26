import SwiftUI

/// The quiz and its score (SPEC.md, screen 7; DESIGN.md, Quiz).
/// No AI member hosts it, so it has no member picture or name.
struct QuizView: View {
    let model: QuizModel

    @State private var network = NetworkMonitor()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            if model.phase == .scored {
                ScoreScreen(model: model) { dismiss() }
            } else {
                ThinHeader(title: QuizWords.title) { dismiss() }
                    .zIndex(1)
                content
                    // Tucks under the header's torn edge.
                    .padding(.top, -TornEdge.depth)
                    .safeAreaPadding(.top, TornEdge.depth)
            }
        }
        .background(Color.page)
        .toolbar(.hidden, for: .navigationBar)
        .task { await network.watch() }
        .onChange(of: network.isOnline, initial: true) {
            model.isOnline = network.isOnline
        }
        .task {
            // Opened again while a quiz is under way: it carries on.
            guard !model.canResume else { return }
            await model.make()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .making:
            MakingQuestions(text: model.makingText)
                .frame(maxHeight: .infinity, alignment: .top)
        case .failed(let failure):
            FailedNote(failure: failure) { await model.make() }
                .padding(.top, 12)
                .frame(maxHeight: .infinity, alignment: .top)
        case .asking:
            AskingScreen(model: model)
        case .scored:
            EmptyView()
        }
    }
}

/// "That didn't work.", "No internet…" or the daily limit strip. No bottom bar.
private struct FailedNote: View {
    let failure: QuizFailure
    let onRetry: @MainActor () async -> Void

    var body: some View {
        switch failure {
        case .didntWork:
            NoteStrip(icon: "exclamationmark.triangle.fill", text: QuizWords.didntWork, buttonTitle: QuizWords.tryAgain, action: onRetry)
        case .noInternet:
            NoteStrip(icon: "wifi.slash", text: QuizWords.noInternet, buttonTitle: QuizWords.tryAgain, action: onRetry)
        case .dailyLimit:
            NoteStrip(icon: "cup.and.saucer.fill", text: QuizWords.dailyLimit)
        }
    }
}

/// One question: progress, the question, four choices, and after a tap the answer
/// with the book's line. The part between the header and the bottom bar scrolls.
private struct AskingScreen: View {
    let model: QuizModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    if let question = model.question {
                        QuestionCard(model: model, question: question)
                            .padding(.top, 16)
                            .padding(.bottom, 16)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: model.isAnswered) {
                    // When the answer shows and the screen is too short for it, scroll down to it.
                    guard model.isAnswered else { return }
                    withMotion(Motion.scrollToAnswer, reduceMotion: reduceMotion) {
                        proxy.scrollTo(QuestionCard.answerID, anchor: .bottom)
                    }
                }
                .onChange(of: model.index) {
                    proxy.scrollTo(QuestionCard.topID, anchor: .top)
                }
            }

            QuizBar(
                title: model.isLastQuestion ? QuizWords.seeScore : QuizWords.next,
                isOn: model.isAnswered
            ) {
                model.next()
            }
        }
    }
}

private struct QuestionCard: View {
    let model: QuizModel
    let question: QuizQuestion

    static let topID = "top"
    static let answerID = "answer"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ProgressRow(text: model.progressText, chapters: model.chaptersText, value: model.progress)
                .padding(.horizontal, Spacing.screenEdge)
                .id(Self.topID)

            Text(question.question)
                .textStyle(.quizQuestion)
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 20)
                .padding(.horizontal, Spacing.screenEdge)

            VStack(spacing: 10) {
                ForEach(question.choices.indices, id: \.self) { choice in
                    ChoiceButton(
                        text: question.choices[choice],
                        look: look(of: choice),
                        cuts: ChoiceButton.cuts[choice % ChoiceButton.cuts.count]
                    ) {
                        model.pick(choice)
                    }
                    .disabled(model.isAnswered)
                }
            }
            .padding(.top, 18)
            .padding(.horizontal, Spacing.screenEdge)

            if model.isAnswered {
                AnswerPart(wasRight: model.wasRight, quote: question.quote)
                    .padding(.top, 18)
                    .id(Self.answerID)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func look(of choice: Int) -> ChoiceButton.Look {
        guard let picked = model.picked else { return .ready }
        if choice == question.right { return .right }
        return choice == picked ? .myWrong : .other
    }
}

/// "Question 2 of 5" and "Chapters 1 and 2" on one line, the progress bar under them.
private struct ProgressRow: View {
    let text: String
    let chapters: String
    let value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    label
                    Spacer(minLength: 0)
                    chapterText
                }
                // Very large text: one under the other.
                VStack(alignment: .leading, spacing: 2) {
                    label
                    chapterText
                }
            }
            PaperProgressBar(value: value, accessibilityText: text)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private var label: some View {
        Text(text)
            .textStyle(.label)
            .foregroundStyle(Color.ink)
    }

    private var chapterText: some View {
        Text(chapters)
            .textStyle(.hint)
            .foregroundStyle(Color.inkSoft)
    }
}

/// "Right!" or "Not this time.", then the book's line that proves the answer.
private struct AnswerPart: View {
    let wasRight: Bool
    let quote: BookPassage

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(wasRight ? QuizWords.right : QuizWords.notRight)
                .textStyle(.screenTitle)
                .foregroundStyle(Color.ink)
                .padding(.horizontal, Spacing.screenEdge)
            QuoteStrip(quote: quote)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .onAppear {
            // VoiceOver reads the answer when it shows.
            AccessibilityNotification.Announcement(
                "\(wasRight ? QuizWords.right : QuizWords.notRight) From Chapter \(quote.chapter): \(quote.text)"
            ).post()
        }
    }
}

/// The score: a big blue header with the number, where the quiz came from,
/// "Back to the book", and "New questions" at the bottom.
private struct ScoreScreen: View {
    let model: QuizModel
    let onBack: () -> Void

    /// The clock's height. The blue header goes up behind it, as drawn.
    @State private var clockSpace: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            // Small screens and very large text: everything above the bar scrolls.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ScoreHeader(score: model.score, total: model.questions.count, clockSpace: clockSpace, onBack: onBack)

                    Text(model.scoreSource)
                        .textStyle(.greeting)
                        .foregroundStyle(Color.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 24 - TornEdge.depth)
                        .padding(.horizontal, Spacing.screenEdge)

                    Button(QuizWords.backToBook, action: onBack)
                        .buttonStyle(.paper(.outlined))
                        .padding(.top, 18)
                        .padding(.horizontal, Spacing.screenEdge)
                        .padding(.bottom, 24)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .ignoresSafeArea(edges: .top)

            QuizBar(title: QuizWords.newQuestions, isOn: true) {
                Task { await model.make() }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { clockSpace = $0 }
    }
}
