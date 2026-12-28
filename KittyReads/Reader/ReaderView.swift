import SwiftUI

/// The reader: the book where you left it, with the chapter header,
/// progress and the chapter list.
struct ReaderView: View {
    @State private var model: ReaderModel
    @State private var scroll = ReaderScroll()
    @State private var showsChapters = false
    /// Made when the reader first taps "Ask", then kept while the book is open,
    /// so the book's text is read for questions only once.
    @State private var chat: ChatModel?
    @State private var showsChat = false
    /// Kept while the book is open, so a quiz under way carries on after going back.
    @State private var quiz: QuizModel?
    @State private var showsQuiz = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.answerService) private var answerService
    @Environment(\.voiceService) private var voiceService
    @Environment(\.quizService) private var quizService

    init(book: ReaderBook) {
        _model = State(initialValue: ReaderModel(book: book))
    }

    /// For previews.
    init(model: ReaderModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        content
            .background(Color.page)
            .toolbar(.hidden, for: .navigationBar)
            .task { await model.open() }
            .fullScreenCover(isPresented: $showsChapters) {
                ChapterListView(model: model) { openQuiz() }
            }
            .navigationDestination(isPresented: $showsChat) {
                if let chat {
                    ChatView(model: chat)
                }
            }
            .navigationDestination(isPresented: $showsQuiz) {
                if let quiz {
                    QuizView(model: quiz)
                }
            }
    }

    /// "Quiz me on…" in the chapter list: closes the list and opens the quiz.
    /// A quiz under way on the same chapters carries on; otherwise a new one is made.
    private func openQuiz() {
        showsChapters = false
        let finished = model.finishedChapter
        // No quiz for a PDF (ticket 2.3.3).
        guard finished >= 1, !model.isPDF else { return }
        if quiz?.canResume != true || quiz?.finishedChapter != finished {
            quiz = QuizModel(book: model.book, finishedChapter: finished, service: quizService)
        }
        showsQuiz = true
    }

    /// Opens the AI member chat, with the line the reader selected, if any.
    private func openChat(about line: BookPassage? = nil) {
        let chat = chat ?? ChatModel(
            book: model.book,
            members: AIMember.members(count: model.aiMemberCount),
            reachedChapter: model.reachedChapter,
            answers: answerService,
            store: AppChatStore.make(),
            voice: voiceService,
            recorder: AppVoice.makeRecorder()
        )
        chat.reachedChapter = model.reachedChapter
        chat.reachedSpot = model.reachedSpot
        chat.openChapter = model.currentChapter
        chat.chapterCount = model.chapters?.count
        if let line {
            chat.quotedLine = line
        }
        self.chat = chat
        showsChat = true
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .opening:
            OpeningScreen(model: model) { dismiss() }

        case .failed:
            VStack(spacing: 0) {
                BookNameHeader(title: model.book.title) { dismiss() }
                    .zIndex(1)
                NoteStrip(
                    icon: "exclamationmark.triangle.fill",
                    text: "This book didn’t open.",
                    buttonTitle: "Try again"
                ) {
                    await model.open()
                }
                .padding(.top, 12)
                .frame(maxHeight: .infinity, alignment: .top)
            }

        case .reading(let book, let start) where book.format == .pdf:
            PDFReadingScreen(
                model: model,
                book: book,
                start: start,
                onBack: { dismiss() },
                onChapters: { showsChapters = true },
                onAsk: { openChat() }
            )

        case .reading(let book, let start):
            ReadingScreen(
                model: model,
                book: book,
                start: start,
                scroll: scroll,
                onBack: { dismiss() },
                onChapters: { showsChapters = true },
                onAsk: { openChat(about: $0) }
            )
        }
    }
}

/// "Opening your book": the thin header with the book's name and "Aa", then still bars.
private struct OpeningScreen: View {
    let model: ReaderModel
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            BookNameHeader(title: model.book.title, textSize: model.textSize, onTextSize: model.changeTextSize, onBack: onBack)
                .zIndex(1)
            OpeningBook()
                // Tucks under the header's torn edge.
                .padding(.top, -TornEdge.depth)
                .safeAreaPadding(.top, TornEdge.depth)
        }
        .background(Color.page)
    }
}

/// The book with its header and bottom row.
private struct ReadingScreen: View {
    let model: ReaderModel
    let book: OpenedBook
    let start: ReadingPlace?
    let scroll: ReaderScroll
    let onBack: () -> Void
    let onChapters: () -> Void
    /// "Ask", or "Ask about this line" with the selected line.
    let onAsk: (BookPassage?) -> Void

    @State private var selection: LineSelection
    /// The picked line's translation, while it is on screen.
    @State private var translation: LineTranslation?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.lineTranslator) private var lineTranslator

    init(
        model: ReaderModel,
        book: OpenedBook,
        start: ReadingPlace?,
        scroll: ReaderScroll,
        onBack: @escaping () -> Void,
        onChapters: @escaping () -> Void,
        onAsk: @escaping (BookPassage?) -> Void
    ) {
        self.model = model
        self.book = book
        self.start = start
        self.scroll = scroll
        self.onBack = onBack
        self.onChapters = onChapters
        self.onAsk = onAsk
        let chapters = book.chapters
        _selection = State(initialValue: LineSelection { chapters.chapter(at: $0) })
    }

    /// Measured, so a chapter's last page leaves the right room with any text size.
    @State private var nextHeight: CGFloat = 0
    /// Measured from the header, so the page leaves the right room with any text size.
    @State private var bigHeight: CGFloat = 0
    @State private var thinHeight: CGFloat = Size.thinHeader

    /// The page starts right under the thin bar's torn edge.
    private var pageTop: CGFloat { thinHeight + TornEdge.depth }

    private var insets: ReaderInsets {
        let other = ReaderInsets.gapUnderHeader
        // Under the big header's torn edge and shadow, with the drawing's 10 pt gap.
        let big = bigHeight + Size.shadowOffset + 10 - pageTop
        return ReaderInsets(chapterStart: max(other, big), other: other, chapterEnd: nextHeight)
    }

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                if let publication = book.publication {
                    EPUBReader(
                        publication: publication,
                        start: start,
                        chapterStartFiles: book.chapters.startFiles,
                        chapterEndFiles: book.chapters.endFiles,
                        insets: insets,
                        textSize: model.textSize,
                        jump: model.jump,
                        scroll: scroll,
                        selection: selection,
                        firstChapterHref: book.chapters.firstChapterHref
                    ) { place in
                        model.moved(to: place)
                    } onBottom: { href, bottom in
                        model.showedBottom(of: href, at: bottom)
                    } followsReading: { href in
                        book.chapters.sharedFile(at: href) != nil
                    } onRead: { href, paragraph, starts in
                        model.read(paragraph: paragraph, startingWith: starts, in: href)
                    } onLink: { href, ahead in
                        model.followsLink(to: href, ahead: ahead)
                    } turnsFreely: { href in
                        model.turnsFreely(to: href)
                    } listedStarts: { href in
                        // One start or none: the file alone says which chapter it is.
                        let starts = book.chapters.listedStarts(in: href)
                        return starts.count > 1 ? starts : []
                    } onPassed: { href, passed in
                        model.passedListed(passed, in: href)
                    }
                    .overlay(alignment: .bottom) {
                        NextChapterButton(model: model, scroll: scroll) { nextHeight = $0 }
                    }
                    // The button waits below the page until the chapter's end shows.
                    .clipped()
                    .padding(.top, pageTop)
                } else {
                    Spacer()
                }

                if scroll.pageShown {
                    bottom
                }
            }

            if let chapter = model.currentChapterInfo {
                ChapterHeader(
                    book: model.book,
                    bookScene: book.scene,
                    chapter: chapter,
                    scroll: scroll,
                    onBack: onBack,
                    onTextSize: model.changeTextSize,
                    textSize: model.textSize,
                    onBigHeight: { bigHeight = $0 },
                    onThinHeight: { thinHeight = $0 }
                )
            }

            // Readium shows its own spinner while the first page loads. The design
            // says no spinner, so "Opening your book" stays until the page is there.
            if !scroll.pageShown {
                OpeningScreen(model: model, onBack: onBack)
            }
        }
        // A link that goes further on asks first.
        .overlay {
            if model.linkOffer != nil {
                PaperMessage(
                    title: LinkOffer.title,
                    text: LinkOffer.text,
                    mainButton: LinkOffer.goButton,
                    otherButton: LinkOffer.stayButton,
                    onMain: model.goThroughLink,
                    onOther: model.stayOnPage
                )
                .transition(reduceMotion ? .opacity : .move(edge: .bottom))
            }
        }
        .motion(Motion.skipMessage, value: model.linkOffer)
        .overlay {
            if let translation {
                LineTranslationView(model: translation) { self.translation = nil }
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom))
            }
        }
        .motion(Motion.skipMessage, value: translation != nil)
    }

    /// The bottom row, or "Ask about this line" while a line is selected and the finger is up.
    /// The Ask bar is taller, and sits over the page a little, so the book's text never moves.
    private var bottom: some View {
        let member = AIMember.members(count: model.aiMemberCount)[0]
        let showsAskBar = selection.showsAskBar
        return ReaderBottomRow(model: model, onChapters: onChapters) { onAsk(nil) }
            .opacity(showsAskBar ? 0 : 1)
            .accessibilityHidden(showsAskBar)
            .overlay(alignment: .bottom) {
                if let line = selection.line, showsAskBar {
                    AskLineBar(member: member) {
                        onAsk(line)
                        selection.clear()
                    } onTranslate: {
                        translation = LineTranslation(
                            line: line,
                            reachedChapter: model.reachedChapter,
                            translator: lineTranslator
                        )
                        selection.clear()
                    } onClear: {
                        selection.clear()
                    }
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                }
            }
            .motion(Motion.askBar, value: showsAskBar)
    }
}

/// "Next chapter", under the last line of a chapter. It sits in the room the page leaves
/// there, and comes up with the page as that room scrolls into view, so it never covers text.
private struct NextChapterButton: View {
    let model: ReaderModel
    let scroll: ReaderScroll
    let onHeight: (CGFloat) -> Void

    /// The button with the room around it.
    @State private var height: CGFloat = 0

    var body: some View {
        let shows = model.nextChapter != nil && scroll.endRoom > 0
        Button(action: model.goToNextChapter) {
            Text("Next chapter").frame(maxWidth: .infinity)
        }
        .buttonStyle(.paper())
        .padding(.horizontal, Spacing.screenEdge)
        .padding(.vertical, 12)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
            height = $0
            onHeight($0)
        }
        .offset(y: shows ? max(0, height - scroll.endRoom) : height)
        .opacity(shows ? 1 : 0)
        .allowsHitTesting(shows)
        .accessibilityHidden(!shows)
    }
}

/// "Chapter 2 of 15" with the list icon, and the progress bar for the whole book.
/// Tapping it opens the chapter list. "Ask" with Margo's picture opens the AI member chat.
private struct ReaderBottomRow: View {
    let model: ReaderModel
    let onChapters: () -> Void
    let onAsk: () -> Void

    @ScaledMetric(relativeTo: .callout) private var iconSize: CGFloat = 17

    var body: some View {
        let chapterText = model.chapterText ?? ""
        HStack(spacing: 18) {
            chapterButton(chapterText)
            AskMemberButton(member: AIMember.members(count: model.aiMemberCount)[0], action: onAsk)
                .accessibilityShowsLargeContentViewer { Text("Ask") }
        }
        // Past this size "Chapter" and "Ask" break into letters beside each other.
        // A long press shows each one big (large content viewer).
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .padding(.leading, Spacing.screenEdge)
        .padding(.trailing, 16)
        .background(Color.page.ignoresSafeArea(edges: .bottom))
    }

    private func chapterButton(_ chapterText: String) -> some View {
        Button(action: onChapters) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "list.bullet")
                        .font(.system(size: iconSize, weight: .bold))
                        .foregroundStyle(Color.blueSmall)
                    Text(chapterText)
                        .textStyle(.label)
                        .foregroundStyle(Color.ink)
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
        .accessibilityLabel("\(chapterText). Open the chapter list")
        .accessibilityValue(Text(model.bookProgress, format: .percent.precision(.fractionLength(0))))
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
                .fixedSize(horizontal: false, vertical: true)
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
        // minHeight 0: with very large text the bars are cut off at the bottom,
        // instead of pushing the header off the top.
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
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
