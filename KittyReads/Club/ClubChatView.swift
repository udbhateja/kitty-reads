import SwiftUI

/// The club's chat: the book block, the invite block, the messages, and the club typing bar.
struct ClubChatView: View {
    @Bindable var model: ClubScreenModel
    /// "Read" in the book block.
    let onRead: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// True while the chat stays on the newest message. Only the reader's own
    /// scrolling changes it: scrolling up stops it, scrolling back to the end starts it.
    @State private var followsEnd = true

    private var room: ClubRoom { model.room }

    var body: some View {
        VStack(spacing: 0) {
            if model.showsBookBlock, let book = model.book {
                ClubBookBlock(
                    book: book,
                    state: model.bookState,
                    canGetBook: model.canGetBook,
                    onGet: model.getBook,
                    onRead: onRead
                )
                .zIndex(1)
            }
            messages
                // Tucks under the book block's torn edge.
                .padding(.top, model.showsBookBlock ? -TornEdge.depth : 0)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ClubTypingBar(model: model)
        }
        // The Ask sheet covers the typing bar, like the skip message. The typed words stay until a member is picked.
        .overlay {
            if model.showsAskSheet {
                AskSheet(model: model)
                    .transition(.move(edge: .bottom))
            }
        }
        .motion(Motion.removeMessage, value: model.showsAskSheet)
    }

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.betweenMessages) {
                    if model.showsBookBlock, model.bookState == .failed {
                        NoteStrip(icon: "exclamationmark.triangle.fill", text: "That didn’t download.",
                                  buttonTitle: "Try again") { model.getBook() }
                    }

                    if model.showsInvite {
                        InviteBlock(club: model.club)
                    }

                    ForEach(room.chatItems) { item in
                        ChatItemView(item: item, model: model)
                    }

                    if let member = model.answering {
                        AnsweringView(member: member, lookingText: model.lookingText)
                    }

                    if model.isOffline {
                        NoteStrip(icon: "wifi.slash", text: "No internet. New messages will show when it is back.")
                    } else if model.sendFailed {
                        NoteStrip(icon: "exclamationmark.triangle.fill", text: "That didn’t send.",
                                  buttonTitle: "Try again") { await model.send() }
                    } else if let failure = model.askFailure {
                        AskFailureStrip(failure: failure) { await model.retryAsk() }
                    } else if model.isAtDailyLimit {
                        NoteStrip(icon: "cup.and.saucer.fill", text: ChatWords.dailyLimit)
                    }

                    Color.clear.frame(height: 1).id(Self.end)
                }
                .padding(.top, 16 + (model.showsBookBlock ? TornEdge.depth : 0))
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.top, for: .alignment)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .scrollDismissesKeyboard(.interactively)
            .onScrollPhaseChange { _, phase, context in
                switch phase {
                case .interacting: followsEnd = false
                case .idle: followsEnd = Self.isAtEnd(context.geometry)
                default: break
                }
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { _, _ in
                // The typing bar grew (Send to) or the keyboard opened: stay on the newest message.
                guard followsEnd else { return }
                proxy.scrollTo(Self.end, anchor: .bottom)
            }
            .onChange(of: room.chatItems.last?.id) {
                // A new message: follow it if I was at the end, or if I sent it.
                let mine = if case .message(let message) = room.chatItems.last { model.isMine(message) } else { false }
                guard followsEnd || mine else { return }
                withMotion(Motion.scrollToAnswer, reduceMotion: reduceMotion) {
                    proxy.scrollTo(Self.end, anchor: .bottom)
                }
            }
            .onChange(of: model.answering) {
                // "Looking in…" shows under the question I just sent.
                guard model.answering != nil else { return }
                withMotion(Motion.scrollToAnswer, reduceMotion: reduceMotion) {
                    proxy.scrollTo(Self.end, anchor: .bottom)
                }
            }
            .onChange(of: model.isOffline || model.sendFailed || model.askFailure != nil) {
                guard followsEnd else { return }
                proxy.scrollTo(Self.end, anchor: .bottom)
            }
        }
    }

    private static let end = "end"

    private static func isAtEnd(_ geometry: ScrollGeometry) -> Bool {
        geometry.contentOffset.y + geometry.containerSize.height >= geometry.contentSize.height - 60
    }
}

// MARK: Messages

/// One line in the chat: a friend's message, mine, an AI member's, or a hidden one.
private struct ChatItemView: View {
    let item: ChatItem
    let model: ClubScreenModel

    /// Keeps one tile color for a message without a known writer.
    static let unknownSender = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    var body: some View {
        switch item {
        case .message(let message):
            if model.isMine(message) {
                MyClubMessage(text: message.body)
            } else if let member = message.aiMember.flatMap(AIMember.init(rawValue:)) {
                AIMemberMessage(member: member, message: message, model: model)
            } else {
                FriendMessage(
                    name: model.room.senderName(of: message) ?? "Reader",
                    userID: message.senderID ?? Self.unknownSender,
                    chapter: message.chapter,
                    text: message.body
                )
            }
        case .hidden(let hidden):
            HiddenMessageView(
                name: model.room.senderName(of: hidden),
                userID: hidden.senderID ?? Self.unknownSender,
                member: hidden.aiMember.flatMap(AIMember.init(rawValue:)),
                chapter: hidden.chapter
            )
        }
    }
}

/// A friend's message: their tile, name and chapter, then the words, plain `ink` on `page`.
/// The chapter is the one they were on when they wrote it.
private struct FriendMessage: View {
    let name: String
    let userID: UUID
    let chapter: Int
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // With very large text, the chapter goes under the name.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { nameLine; chapterLabel }
                VStack(alignment: .leading, spacing: 4) { nameLine; chapterLabel }
            }
            Text(text)
                .textStyle(.answer)
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.horizontal, Spacing.screenEdge)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name), at Chapter \(chapter). \(text)")
    }

    private var nameLine: some View {
        HStack(spacing: 8) {
            LetterTile(name: name, userID: userID, size: 30)
            Text(name)
                .textStyle(.label)
                .foregroundStyle(Color.ink)
                .lineLimit(1)
        }
    }

    private var chapterLabel: some View {
        Text("at Chapter \(chapter)")
            .textStyle(.hint)
            .foregroundStyle(Color.inkSoft)
            .lineLimit(1)
    }
}

/// My own message: a `myMessage` strip from the right, as in the AI chat.
/// No name and no tile, and it never shows whom it was sent to.
private struct MyClubMessage: View {
    let text: String

    var body: some View {
        Text(text)
            .textStyle(.myQuestion)
            .foregroundStyle(Color.onMyMessage)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 11)
            .padding(.bottom, 13)
            .padding(.horizontal, Spacing.stripHorizontal)
            .background(PaperShape(.stripFromRight).fill(Color.myMessage))
            // Long messages wrap and stop 22 pt from the left.
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 22)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("You: \(text)")
    }
}

/// The sign of an AI member: a `blueHeader` strip from the left with the picture,
/// the name and "AI member". Friends never get one.
private struct AINameBand: View {
    let member: AIMember
    /// While the member answers, the picture moves.
    var isThinking = false

    @ScaledMetric(relativeTo: .callout) private var pictureSize: CGFloat = 30

    var body: some View {
        HStack(spacing: 8) {
            MemberPicture(member: member, size: pictureSize, edge: 1, isThinking: isThinking)
            Text(member.name)
                .textStyle(.label)
            Text("AI member")
                .textStyle(.hint)
        }
        .foregroundStyle(Color.onColor)
        .padding(.leading, Spacing.screenEdge)
        .padding(.trailing, 18)
        .padding(.vertical, 4)
        .frame(minHeight: 38)
        .background(PaperShape(.stripFromLeft).fill(Color.blueHeader))
    }
}

/// An AI member's answer (ticket 6.5): the name band with "Answering Asha" next to it,
/// then the answer in plain `ink`, the `bookYellow` quote strip and Listen, as in the AI chat.
/// No suggested questions here.
private struct AIMemberMessage: View {
    let member: AIMember
    let message: ClubMessage
    let model: ClubScreenModel

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.insideAnswer) {
            VStack(alignment: .leading, spacing: Spacing.insideAnswer) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { AINameBand(member: member); answeringLabel }
                    VStack(alignment: .leading, spacing: 6) { AINameBand(member: member); answeringLabel }
                }
                Text(message.body)
                    .textStyle(.answer)
                    .foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.horizontal, Spacing.screenEdge)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityText)

            stripAndListen

            switch model.voiceProblem(of: message) {
            case .notWorking:
                NoteStrip(icon: "exclamationmark.triangle.fill", text: ChatWords.voiceFailed)
            case .usedUp:
                NoteStrip(icon: "cup.and.saucer.fill", text: ChatWords.voiceUsedUp)
            case nil:
                EmptyView()
            }
        }
    }

    @ViewBuilder private var answeringLabel: some View {
        if let text = model.answeringText(of: message) {
            Text(text)
                .textStyle(.hint)
                .foregroundStyle(Color.inkSoft)
                .lineLimit(1)
                .padding(.horizontal, dynamicTypeSize.isAccessibilitySize ? Spacing.screenEdge : 0)
        }
    }

    @ViewBuilder private var stripAndListen: some View {
        let quote = message.quote
        if quote != nil || canListen {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .trailing, spacing: Spacing.insideAnswer))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
            layout {
                if let quote {
                    AnswerStrip(title: "Chapter \(quote.chapter)", text: quoted(quote.text), fill: .bookYellow,
                                ink: .onYellow, trailing: canListen && !dynamicTypeSize.isAccessibilitySize ? 0 : Spacing.screenEdge)
                        .accessibilityLabel("From Chapter \(quote.chapter): \(quote.text)")
                } else {
                    Spacer(minLength: 0)
                }
                if canListen {
                    ListenButton(state: model.listenState(of: message)) { model.listen(to: message) }
                        .padding(.trailing, Spacing.screenEdge)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var canListen: Bool {
        !(message.voiceText ?? "").isBlank && message.voiceLanguage != nil
    }

    private var accessibilityText: String {
        let answering = model.answeringText(of: message).map { " \($0)." } ?? ""
        return "\(member.name), AI member.\(answering) \(message.body)"
    }
}

/// While an AI member answers: the name band with the picture moving, and "Looking in Chapters 1 and 2".
private struct AnsweringView: View {
    let member: AIMember
    let lookingText: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.insideAnswer) {
            AINameBand(member: member, isThinking: true)
            Text(lookingText)
                .textStyle(.hint)
                .foregroundStyle(Color.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Spacing.screenEdge)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(member.name) is answering. \(lookingText)")
    }
}

/// Why the last Ask AI got no answer. The question is already in the chat, so "Try again" asks only for the answer.
private struct AskFailureStrip: View {
    let failure: ChatFailure
    let onRetry: @MainActor @Sendable () async -> Void

    var body: some View {
        switch failure {
        case .dailyLimit:
            NoteStrip(icon: "cup.and.saucer.fill", text: ChatWords.dailyLimit)
        case .noInternet:
            NoteStrip(icon: "wifi.slash", text: "No internet. New messages will show when it is back.")
        case .notSignedIn:
            NoteStrip(icon: "exclamationmark.triangle.fill", text: AppError.notSignedIn.errorDescription ?? "")
        case .badReply:
            NoteStrip(icon: "exclamationmark.triangle.fill", text: ChatWords.badReply, buttonTitle: "Try again", action: onRetry)
        case .nothingReadYet:
            NoteStrip(icon: "exclamationmark.triangle.fill", text: ChatWords.nothingReadYet, buttonTitle: "Try again", action: onRetry)
        case .didntWork:
            NoteStrip(icon: "exclamationmark.triangle.fill", text: ChatWords.didntWork, buttonTitle: "Try again", action: onRetry)
        }
    }
}

/// "Ask an AI member": one button for each member, then Cancel. A tap outside means cancel.
private struct AskSheet: View {
    let model: ClubScreenModel

    @ScaledMetric(relativeTo: .body) private var pictureSize: CGFloat = 36

    var body: some View {
        PaperPiece(onOutside: { model.showsAskSheet = false }) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Ask an AI member")
                    .textStyle(.screenTitle)
                    .foregroundStyle(Color.ink)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 8)

                Text(model.askSheetText)
                    .textStyle(.suggestion)
                    .foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 18)

                VStack(spacing: 10) {
                    ForEach(model.members) { member in
                        Button {
                            Task { await model.ask(member) }
                        } label: {
                            HStack(spacing: 12) {
                                MemberPicture(member: member, size: pictureSize, edge: 1)
                                Text("Ask \(member.name)")
                            }
                            .frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(.paper(.normal))
                        .frame(minHeight: 56)
                    }
                }

                Button {
                    model.showsAskSheet = false
                } label: {
                    Text("Cancel").frame(maxWidth: .infinity)
                }
                .buttonStyle(.paper(.outlined))
                .padding(.top, 10)
            }
        }
    }
}

/// A message sent to the readers of a chapter I haven't reached.
/// It keeps who wrote it, but never the words, the quote or a chapter name.
/// The bars have fixed widths, so they don't tell how long the message is.
private struct HiddenMessageView: View {
    /// The friend's name. nil for an AI member's answer.
    let name: String?
    let userID: UUID
    let member: AIMember?
    let chapter: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let member {
                AINameBand(member: member)
            } else {
                HStack(spacing: 8) {
                    LetterTile(name: name ?? "Reader", userID: userID, size: 30)
                    Text(name ?? "Reader")
                        .textStyle(.label)
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                }
                .padding(.horizontal, Spacing.screenEdge)
            }

            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(barWidths.enumerated()), id: \.offset) { _, width in
                    PaperPlaceholder(widthFraction: width, height: 14)
                }
            }
            .frame(maxWidth: 320)
            .padding(.horizontal, Spacing.screenEdge)
            .padding(.top, 4)

            Text(Self.hiddenText(chapter: chapter))
                .textStyle(.hint)
                .foregroundStyle(Color.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Spacing.screenEdge)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(member?.name ?? name ?? "Reader"). \(Self.hiddenText(chapter: chapter))")
    }

    /// Two bars for a friend, three for an AI member.
    private var barWidths: [CGFloat] {
        member == nil ? [0.94, 0.6] : [0.88, 1, 0.47]
    }

    static func hiddenText(chapter: Int) -> String {
        "Hidden until you reach Chapter \(chapter)."
    }
}

// MARK: Blocks at the top

/// In a new club with only me: the code, a share button, and the AI members.
/// It goes away when the first friend joins.
private struct InviteBlock: View {
    let club: Club

    @ScaledMetric(relativeTo: .body) private var pictureSize: CGFloat = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Your club is ready. Share this code so your friends can join.")
                .textStyle(.greeting)
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)

            CodeTiles(code: club.inviteCode)
                .padding(.top, 16)

            ShareLink(item: ClubInvite.message(for: club)) {
                Label("Share the code", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.paper(.normal))
            .padding(.top, 18)

            Text("Friends open “Start or join”, tap “Join with a code” and type it.")
                .textStyle(.hint)
                .foregroundStyle(Color.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)

            HStack(spacing: 14) {
                ForEach(AIMember.allCases) { member in
                    MemberPicture(member: member, size: pictureSize)
                }
            }
            .padding(.top, 26)

            Text("Your AI members are already here. Type a question, then tap Ask AI.")
                .textStyle(.suggestion)
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
        }
        .padding(.horizontal, Spacing.screenEdge)
        .padding(.bottom, 10)
    }
}

/// Only when the club's book isn't on my phone: the book with one button,
/// like a result in Find a book. The chat scrolls under it.
private struct ClubBookBlock: View {
    let book: GutenbergBook
    let state: BookDownloads.State
    let canGetBook: Bool
    let onGet: () -> Void
    let onRead: () -> Void

    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 16

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.betweenRows) {
            BookCover(id: book.id, title: book.title, pictureURL: book.coverURL)

            VStack(alignment: .leading, spacing: 0) {
                Text(book.title)
                    .textStyle(.suggestion)
                    .foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                button
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Spacing.screenEdge)
        .padding(.top, 14)
        .padding(.bottom, 16 + TornEdge.depth)
        .background {
            TornEdge(side: .bottom)
                .fill(Color.page)
                .compositingGroup()
                .shadow(color: .paperShadow, radius: 0, x: 0, y: Size.shadowOffset)
        }
    }

    @ViewBuilder
    private var button: some View {
        switch state {
        case .notOnPhone, .failed:
            Button(action: onGet) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down").font(.system(size: iconSize, weight: .bold))
                    Text("Get the book")
                }
            }
            .buttonStyle(.paper(.normal))
            .disabled(!canGetBook)
            .accessibilityLabel("Get the book \(book.title)")
            .padding(.top, 10)

        case .downloading(let fraction):
            VStack(alignment: .leading, spacing: 8) {
                PaperProgressBar(value: fraction, accessibilityText: "Downloading \(book.title)")
                Button {} label: { Text("Downloading…") }
                    .buttonStyle(.paper(.normal))
                    .paperLoading(true)
                    .accessibilityHidden(true)
            }
            .padding(.top, 8)

        case .onPhone:
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { readButton; onYourPhone }
                VStack(alignment: .leading, spacing: 8) { readButton; onYourPhone }
            }
            .padding(.top, 10)
        }
    }

    private var readButton: some View {
        Button("Read", action: onRead)
            .buttonStyle(.paper(.outlined))
            .accessibilityLabel("Read \(book.title)")
    }

    private var onYourPhone: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "checkmark")
                .font(.system(size: iconSize, weight: .bold))
                .foregroundStyle(Color.blueSmall)
            Text("On your phone")
                .textStyle(.label)
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Typing bar

/// The "Send to" row (only while a friend is behind me), the "Get the book" hint,
/// then a `quiet` field ("Message your club"), "Ask AI" and a pink "Send".
private struct ClubTypingBar: View {
    @Bindable var model: ClubScreenModel

    @FocusState private var isTyping: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.room.showsSendTo {
                SendToRow(chapter: model.room.myChapter, sendTo: Bindable(model.room).sendTo)
                    .padding(.top, 10)
            }
            if model.showsGetBookHint {
                Text("Get the book to ask AI.")
                    .textStyle(.hint)
                    .foregroundStyle(Color.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Spacing.screenEdge)
                    .padding(.top, 10)
            }

            // At the largest text sizes the buttons go under the field, side by side,
            // as in the search bar.
            if typeSize.isAccessibilitySize {
                field
                buttons
                    .frame(minHeight: 64)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 0) {
                    field
                    buttons
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        // The bar always takes its full height, so the rows in it never overlap.
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.quiet.ignoresSafeArea(.container, edges: .bottom))
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            Button("Ask AI") {
                isTyping = false
                Task { await model.askAI() }
            }
                .buttonStyle(ClubBarButtonStyle(kind: .normal))
                .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : nil)
                .disabled(!model.canAskAI)
            // A thin line between the two buttons while both are turned off.
            Rectangle()
                .fill(model.canSend ? Color.clear : Color.line)
                .frame(width: 1)
            Button("Send") {
                Task { await model.send() }
            }
            .buttonStyle(ClubBarButtonStyle(kind: .main))
            .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : nil)
            .disabled(!model.canSend)
        }
    }

    private var field: some View {
        ZStack(alignment: .topLeading) {
            // Our own placeholder, because the field's own one doesn't wrap with large text.
            if model.draft.isEmpty {
                Text("Message your club")
                    .textStyle(.answer)
                    .foregroundStyle(Color.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            TextField("", text: $model.draft, axis: .vertical)
                .textStyle(.answer)
                .foregroundStyle(Color.ink)
                .tint(Color.blueSmall)
                .lineLimit(1...5)
                .focused($isTyping)
                .accessibilityLabel("Message your club")
        }
        .padding(.leading, Spacing.screenEdge)
        .padding(.trailing, 8)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
    }
}

/// "Send to": "Chapter 9 readers" or "Everyone". It starts on my chapter's readers
/// and goes back to it after every message.
private struct SendToRow: View {
    let chapter: Int
    @Binding var sendTo: SendTo

    var body: some View {
        // With very large text, the two choices go under "Send to", then under each other.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { title; HStack(spacing: 8) { choices } }
            VStack(alignment: .leading, spacing: 8) { title; HStack(spacing: 8) { choices } }
            VStack(alignment: .leading, spacing: 8) { title; VStack(alignment: .leading, spacing: 6) { choices } }
        }
        .padding(.horizontal, Spacing.screenEdge)
        // Past this size the chips take most of the screen above the keyboard.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .contain)
    }

    private var title: some View {
        Text("Send to")
            .textStyle(.hint)
            .foregroundStyle(Color.inkSoft)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var choices: some View {
        choice("Chapter \(chapter) readers", .myChapter)
        choice("Everyone", .everyone)
    }

    private func choice(_ title: String, _ value: SendTo) -> some View {
        let isPicked = sendTo == value
        return Button { sendTo = value } label: {
            Text(title)
                .textStyle(.label)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(isPicked ? Color.onColor : Color.blueText)
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(PaperShape(.button).fill(isPicked ? Color.blueButton : Color.page))
                .overlay {
                    if !isPicked {
                        PaperShape(.button).stroke(Color.blueText, lineWidth: 2)
                    }
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityShowsLargeContentViewer { Text(title) }
        .accessibilityLabel("Send to \(title)")
        .accessibilityAddTraits(isPicked ? [.isSelected] : [])
    }
}
