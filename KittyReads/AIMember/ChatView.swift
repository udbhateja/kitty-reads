import SwiftUI

/// The AI member chat (SPEC.md, screen 4; DESIGN.md, AI chat).
///
/// At the bottom, the talk bar (ticket 5.1) or the typing bar. Each answer has a Listen button (ticket 5.2).
struct ChatView: View {
    let model: ChatModel

    @State private var network = NetworkMonitor()
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var hasTabs: Bool { model.members.count > 1 }
    /// One row while typing. Also at the accessibility text sizes, where the big header
    /// would leave almost no room for the chat.
    private var isHeaderSmall: Bool { isTyping || dynamicTypeSize.isAccessibilitySize }
    /// One member, or typing: the header has a torn edge, and the chat tucks under it.
    private var hasTornEdge: Bool { isTyping || !hasTabs }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                ChatHeader(
                    member: model.selected,
                    about: model.about,
                    isThinking: model.isThinking || model.isSpeaking,
                    isSmall: isHeaderSmall,
                    hasTornEdge: hasTornEdge
                ) {
                    dismiss()
                }
                if hasTabs && !isTyping {
                    MemberTabs(members: model.members, selected: model.selected) { model.select($0) }
                }
            }
            // The chat scrolls; the header never gets squeezed.
            .fixedSize(horizontal: false, vertical: true)
            .zIndex(1)

            messages
                .padding(.top, hasTornEdge ? -TornEdge.depth : 0)

            if let line = model.quotedLine {
                QuotedLineStrip(line: line) { model.quotedLine = nil }
            }
            switch model.inputMode {
            case .talk:
                TalkBar(
                    state: model.talkBar,
                    onPress: { model.talkPressed() },
                    onRelease: { model.talkReleased(inside: $0) },
                    onTap: { model.talkTapped() },
                    onCancel: { model.cancelTalking() },
                    onKeyboard: {
                        model.show(.type)
                        isTyping = true
                    }
                )
            case .type:
                TypingBar(model: model, isTyping: $isTyping) {
                    isTyping = false
                    model.show(.talk)
                }
            }
        }
        .background(Color.page)
        .toolbar(.hidden, for: .navigationBar)
        .task { await model.load() }
        .task { await network.watch() }
        .onAppear {
            // Opened with a selected line: ready to type the question.
            if model.quotedLine != nil {
                model.show(.type)
                isTyping = true
            }
        }
        .onDisappear { model.pause() }
        .onChange(of: scenePhase) {
            switch scenePhase {
            case .active: model.talk.refreshPermission() // back from Settings
            case .background: model.pause()
            default: break
            }
        }
        .onChange(of: network.isOnline, initial: true) {
            model.isOnline = network.isOnline && !Self.demoOffline
        }
    }

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.betweenMessages) {
                    if model.showsGreeting {
                        Text(model.greeting)
                            .textStyle(.greeting)
                            .foregroundStyle(Color.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, Spacing.screenEdge)
                            .padding(.top, 8)
                            .padding(.bottom, 6)
                    }

                    ForEach(model.entries) { entry in
                        ChatEntryView(
                            entry: entry,
                            lookingText: model.lookingText,
                            closedChapterText: model.closedChapterText,
                            problem: model.problem(for: entry),
                            listen: model.listenState(of: entry),
                            voiceProblem: model.voiceProblem(for: entry),
                            onListen: { model.listen(to: entry) }
                        ) {
                            model.retry(entry.id)
                        }
                        .transition(reduceMotion ? .identity : .move(edge: .trailing).combined(with: .opacity))
                        .background(alignment: .top) {
                            if entry.id == model.entries.last?.id {
                                // A mark a little above the last question, so the torn edge doesn't cover it.
                                Color.clear
                                    .frame(height: 1)
                                    .alignmentGuide(.top) { _ in TornEdge.depth + 12 }
                                    .id(Self.lastQuestion)
                            }
                        }
                    }

                    if let note = model.note {
                        ChatNoteStrip(note: note) {
                            if let settings = URL(string: UIApplication.openSettingsURLString) {
                                openURL(settings)
                            }
                        }
                    }

                    if !model.suggestions.isEmpty {
                        SuggestedQuestions(questions: model.suggestions) { model.ask(suggestion: $0) }
                    }

                    Color.clear.frame(height: 1).id(Self.end)
                }
                .padding(.top, 12 + (hasTornEdge ? TornEdge.depth : 0))
                .padding(.bottom, 14)
                .motion(Motion.myMessage, value: model.entries.count)
            }
            // A short chat starts at the top; a long one opens at its end and stays there as it grows.
            .defaultScrollAnchor(.top, for: .alignment)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: scrollKey) { old, new in
                // New question, new answer, or a note: the chat scrolls to it.
                // A new answer shows from its top, under its question (ticket 3.9).
                withMotion(Motion.scrollToAnswer, reduceMotion: reduceMotion) {
                    switch ChatScroll.target(from: old, to: new) {
                    case .end: proxy.scrollTo(Self.end, anchor: .bottom)
                    case .lastQuestion: proxy.scrollTo(Self.lastQuestion, anchor: .top)
                    }
                }
            }
            .onChange(of: model.selected) {
                proxy.scrollTo(Self.end, anchor: .bottom)
            }
            // Back from typing, the big header returns and the chat gets shorter at the top.
            // The last question shows at the top, not under the header (ticket 10.5).
            .onChange(of: isHeaderSmall) {
                guard !isHeaderSmall, !model.entries.isEmpty else { return }
                withMotion(Motion.scrollToAnswer, reduceMotion: reduceMotion) {
                    proxy.scrollTo(Self.lastQuestion, anchor: .top)
                }
            }
        }
    }

    /// Changes whenever something new shows at the end of the chat.
    private var scrollKey: ChatScrollKey {
        let last = model.entries.last
        let status = switch last?.status {
        case .waiting: "waiting"
        case .failed: "failed"
        case .answered: "answered"
        case nil: "none"
        }
        let voiceProblem = model.entries.last.flatMap(model.voiceProblem(for:))
        return ChatScrollKey(
            entries: model.entries.count,
            status: status,
            note: String(describing: model.note),
            voiceProblem: String(describing: voiceProblem)
        )
    }

    private static let end = "end"
    private static let lastQuestion = "lastQuestion"

    private static var demoOffline: Bool {
        #if DEBUG
        ChatDemo.isOffline
        #else
        false
        #endif
    }
}

/// The mic button, the `quiet` field ("Ask in your language") and the pink "Ask".
private struct TypingBar: View {
    let model: ChatModel
    var isTyping: FocusState<Bool>.Binding
    /// The mic button: back to the talk bar.
    let onTalk: () -> Void

    @ScaledMetric(relativeTo: .title3) private var micSize: CGFloat = 26

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            Button(action: onTalk) {
                Image(systemName: "mic.fill")
                    .font(.system(size: micSize, weight: .bold))
                    .foregroundStyle(Color.onColor)
                    .frame(width: 64)
                    .frame(maxHeight: .infinity)
                    .background(Color.blueButton)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Talk instead")

            ZStack(alignment: .topLeading) {
                // Our own placeholder, because the field's own one doesn't wrap with large text.
                if model.draft.isEmpty {
                    Text(ChatWords.placeholder)
                        .textStyle(.answer)
                        .foregroundStyle(Color.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
                // No title: on iOS a field's title shows as its placeholder.
                TextField("", text: Binding(get: { model.draft }, set: typed), axis: .vertical)
                    .textStyle(.answer)
                    .foregroundStyle(Color.ink)
                    .tint(Color.blueSmall)
                    .lineLimit(1...5)
                    .submitLabel(.send)
                    .focused(isTyping)
                    .accessibilityLabel("Your question")
                    .accessibilityHint(ChatWords.placeholder)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)

            Button("Ask") { model.send() }
                .buttonStyle(AskStyle())
                .disabled(!model.canAsk)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.quiet.ignoresSafeArea(.container, edges: .bottom))
    }

    private func typed(_ text: String) {
        // The return key at the end sends, like "Ask".
        if text.hasSuffix("\n"), text.count == model.draft.count + 1 {
            model.type(String(text.dropLast()))
            // Sent after the field's own update, so the field takes the empty text.
            // Sent inside it, the field puts the old text back.
            Task { model.send() }
            return
        }
        // Other line breaks, such as pasted ones, become spaces.
        model.type(text.replacingOccurrences(of: "\n", with: " "))
    }
}

/// The line selected in the book, on top of the typing bar until the question is sent.
/// The X drops it. Long lines stop after three lines.
private struct QuotedLineStrip: View {
    let line: BookPassage
    let onRemove: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            Text(quoted(line.text))
                .textStyle(.quote)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
                .accessibilityLabel("About the line: \(line.text)")

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.bold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove the line")
        }
        .foregroundStyle(Color.onYellow)
        .padding(.leading, Spacing.stripHorizontal)
        .padding(.trailing, 6)
        .background(Color.bookYellow)
    }
}

/// "Ask" in the typing bar: `pinkAction`, or `quiet` with `inkSoft` text when turned off.
private struct AskStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textStyle(.mainButton)
            .foregroundStyle(isEnabled ? Color.onColor : Color.inkSoft)
            .padding(.horizontal, 12)
            .frame(minWidth: 80, maxHeight: .infinity)
            .background(isEnabled ? Color.pinkAction : Color.quiet)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

#Preview("Three members") {
    NavigationStack {
        ChatView(model: ChatModel(
            book: FakeBookOpener.sampleBook,
            reachedChapter: 2,
            answers: FakeAnswerService(delay: .seconds(2)),
            loadIndex: { _ in FakeAnswerService.sampleBook },
            store: ChatStore(folder: .temporaryDirectory.appending(path: "chat-preview-3")),
            voice: FakeVoiceService(delay: .seconds(1)),
            recorder: FakeVoiceRecorder()
        ))
    }
}

#Preview("One member") {
    NavigationStack {
        ChatView(model: ChatModel(
            book: FakeBookOpener.sampleBook,
            members: [.margo],
            reachedChapter: 12,
            answers: FakeAnswerService(delay: .seconds(2)),
            loadIndex: { _ in FakeAnswerService.sampleBook },
            store: ChatStore(folder: .temporaryDirectory.appending(path: "chat-preview-1")),
            voice: FakeVoiceService(delay: .seconds(1)),
            recorder: FakeVoiceRecorder()
        ))
    }
}
