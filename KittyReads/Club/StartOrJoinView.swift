import SwiftUI

/// "Start or join": start a club for a free book, or join a friend's club with a code.
/// It opens from "Start or join" on Home. A new or joined club opens at once.
struct StartOrJoinView: View {
    @State private var model: StartOrJoinModel
    let findModel: FindBookModel
    /// Opens the club's chat in place of this screen.
    let onOpen: (Club) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var findsBook = false

    init(model: StartOrJoinModel, findModel: FindBookModel, onOpen: @escaping (Club) -> Void) {
        _model = State(initialValue: model)
        self.findModel = findModel
        self.onOpen = onOpen
    }

    var body: some View {
        VStack(spacing: 0) {
            StraightHeader(title: "Start or join") { dismiss() }
            WordTabs(
                tabs: [.init(.start, "Start a club"), .init(.join, "Join with a code")],
                selected: $model.tab
            )

            switch model.tab {
            case .start:
                StartClubTab(model: model, onFindBook: { findsBook = true }, onOpen: onOpen)
            case .join:
                JoinClubTab(model: model, onOpen: onOpen)
            }
        }
        .background(Color.page)
        .toolbar(.hidden, for: .navigationBar)
        // Runs again when the screen comes back, and when a download finishes.
        .task(id: findModel.downloads.onPhoneCount) { await model.loadBooks() }
        .onChange(of: model.isOnline) { model.networkChanged() }
        .navigationDestination(isPresented: $findsBook) {
            FindBookView(model: findModel, allowsOwnBooks: false)
        }
    }
}

/// The note strip right under the tabs, on both tabs.
private struct StartOrJoinNote: View {
    let model: StartOrJoinModel
    let tab: StartOrJoinModel.Tab
    let onTryAgain: () async -> Void

    var body: some View {
        if model.isOffline {
            NoteStrip(icon: "wifi.slash", text: "No internet. You need it to start or join a club.")
                .padding(.top, 16)
        } else if model.problem == .didntWork(tab) {
            NoteStrip(icon: "exclamationmark.triangle.fill", text: "That didn’t work.", buttonTitle: "Try again") {
                await onTryAgain()
            }
            .padding(.top, 16)
        }
    }
}

// MARK: Start a club

private struct StartClubTab: View {
    @Bindable var model: StartOrJoinModel
    let onFindBook: () -> Void
    let onOpen: (Club) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StartOrJoinNote(model: model, tab: .start, onTryAgain: start)

                ClubSectionName(text: "Name your club")
                    .padding(.horizontal, Spacing.screenEdge)
                    .padding(.top, 20)
                    .padding(.bottom, 10)
                ClubNameField(name: $model.clubName)

                ClubSectionName(text: "Pick a book")
                    .padding(.horizontal, Spacing.screenEdge)
                    .padding(.top, 28)
                    .padding(.bottom, 6)
                bookList
            }
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            StartBar(isOn: model.canStart, isStarting: model.isStarting) {
                Task { await start() }
            }
        }
    }

    @ViewBuilder
    private var bookList: some View {
        if let books = model.books {
            if books.isEmpty {
                Text("No free book on your shelf yet. Find one first.")
                    .textStyle(.hint)
                    .foregroundStyle(Color.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Spacing.screenEdge)
                    .padding(.top, 4)
            } else {
                VStack(spacing: 0) {
                    ForEach(books) { book in
                        PickBookRow(book: book, isPicked: book.id == model.pickedBookID) { model.pick(book) }
                    }
                }
            }
            Button(books.isEmpty ? "Find a book" : "Find another book", action: onFindBook)
                .buttonStyle(.paper(.outlined))
                .padding(.horizontal, Spacing.screenEdge)
                .padding(.top, 18)
        }
    }

    private func start() async {
        if let club = await model.start() { onOpen(club) }
    }
}

/// "Club name": a `quiet` bar from edge to edge, 56 pt high, in the typing bar's size.
private struct ClubNameField: View {
    @Binding var name: String

    var body: some View {
        ZStack(alignment: .leading) {
            // Our own placeholder, so it grows and wraps with large text.
            if name.isEmpty {
                Text("Club name")
                    .textStyle(.answer)
                    .foregroundStyle(Color.inkSoft)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            TextField("", text: $name)
                .textStyle(.answer)
                .foregroundStyle(Color.ink)
                .tint(Color.blueSmall)
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .accessibilityLabel("Club name")
        }
        .padding(.horizontal, Spacing.screenEdge)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .background(Color.quiet)
    }
}

/// A free book: cover, title and author, from edge to edge.
/// The picked one is `blueButton` with a checkmark.
private struct PickBookRow: View {
    let book: ClubBookChoice
    let isPicked: Bool
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var checkSize: CGFloat = 22

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.betweenRows) {
                BookCover(id: book.id, title: book.title, pictureURL: book.cover)
                    .pictureEdge(isPicked ? 1 : 0)

                VStack(alignment: .leading, spacing: 0) {
                    Text(book.title)
                        .textStyle(.suggestion)
                        .foregroundStyle(isPicked ? Color.onColor : Color.ink)
                    if let author = book.author {
                        Text(author)
                            .textStyle(.hint)
                            .foregroundStyle(isPicked ? Color.onColor : Color.inkSoft)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

                if isPicked {
                    Image(systemName: "checkmark")
                        .font(.system(size: checkSize, weight: .bold))
                        .foregroundStyle(Color.onColor)
                }
            }
            .padding(.horizontal, Spacing.screenEdge)
            .padding(.vertical, 8)
            .background(isPicked ? Color.blueButton : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(book.author.map { "\(book.title), by \($0)" } ?? book.title)
        .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
    }
}

/// The main action: a bottom bar with a torn edge, like the Find bar.
/// Turned off, it is `quiet` with `inkSoft` words.
private struct StartBar: View {
    let isOn: Bool
    let isStarting: Bool
    let action: () -> Void

    var body: some View {
        let shows = isOn || isStarting
        Button(action: action) {
            Text(isStarting ? "Starting…" : "Start the club")
                .textStyle(.mainButton)
                .multilineTextAlignment(.center)
                .foregroundStyle(shows ? Color.onColor : Color.inkSoft)
                .padding(.horizontal, Spacing.screenEdge)
                .padding(.top, TornEdge.depth)
                .frame(maxWidth: .infinity, minHeight: 72)
                .contentShape(Rectangle())
        }
        .buttonStyle(StartBarStyle())
        .disabled(!isOn)
        .allowsHitTesting(!isStarting)
        .background {
            // The shadow only moves up, onto the page.
            TornEdge(side: .top)
                .fill(shows ? Color.pinkAction : Color.quiet)
                .compositingGroup()
                .shadow(color: .paperShadow, radius: 0, x: 0, y: -Size.shadowOffset)
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

/// Only dims while pressed. A plain button would also fade its words when turned off,
/// and the words must stay `inkSoft`.
private struct StartBarStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.85 : 1)
    }
}

// MARK: Join with a code

private struct JoinClubTab: View {
    let model: StartOrJoinModel
    let onOpen: (Club) -> Void

    @FocusState private var isTyping: Bool
    /// What was typed, as typed. The bar shows `model.code` on top of it, in capitals.
    /// It is never changed back while someone types, because that loses their next keys.
    @State private var typedCode = ""
    /// As tall as a capital letter of the code, growing with the text size.
    @ScaledMetric(relativeTo: .title) private var cursorHeight: CGFloat = 30
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StartOrJoinNote(model: model, tab: .join, onTryAgain: join)

                Text("Type the code your friend sent you.")
                    .textStyle(.greeting)
                    .foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Spacing.screenEdge)
                    .padding(.top, 22)
                    .padding(.bottom, 14)

                codeBar

                if case .wrongCode(let code) = model.problem {
                    NoteStrip(icon: "exclamationmark.triangle.fill", text: "No club has the code “\(code)”.")
                        .padding(.top, 16)
                }

                Text(model.codeHint)
                    .textStyle(.hint)
                    .foregroundStyle(Color.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Spacing.screenEdge)
                    .padding(.top, 12)
            }
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            typedCode = model.code
            isTyping = true
        }
        .onChange(of: typedCode) { model.type(code: typedCode) }
    }

    /// The code in capitals, with a cursor after it while typing.
    private var shownCode: some View {
        HStack(spacing: 1) {
            Text(model.code)
                .textStyle(.screenTitle)
                .kerning(6)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(Color.ink)
            if isTyping && model.code.count < StartOrJoinModel.codeLength {
                Rectangle()
                    .fill(Color.blueSmall)
                    .frame(width: 2, height: cursorHeight)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    /// A `quiet` field ("Code"), then a pink "Join", edge to edge.
    private var codeBar: some View {
        // At the largest text sizes "Join" goes under the field, full width, as in the search bar.
        let layout = isStacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            ZStack(alignment: .leading) {
                if model.code.isEmpty {
                    Text("Code")
                        .textStyle(.answer)
                        .foregroundStyle(Color.inkSoft)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
                TextField("", text: $typedCode)
                    .textStyle(.screenTitle)
                    .kerning(6)
                    // The words and the cursor are drawn by `shownCode` instead.
                    .foregroundStyle(.clear)
                    .tint(.clear)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .submitLabel(.join)
                    .focused($isTyping)
                    .onSubmit { Task { await join() } }
                    .accessibilityLabel("Code")
                    .accessibilityHint("6 letters and numbers")
                shownCode
            }
            .padding(.horizontal, Spacing.screenEdge)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)

            Button {
                Task { await join() }
            } label: {
                // Both words take the room of the wider one, so the button never changes size.
                ZStack {
                    Text("Joining…").hidden()
                    Text(model.isJoining ? "Joining…" : "Join")
                }
                .textStyle(.mainButton)
                .lineLimit(1)
                .frame(maxWidth: isStacked ? .infinity : nil)
            }
            .buttonStyle(BarButtonStyle(isLoading: model.isJoining))
            .disabled(!model.canJoin)
            .allowsHitTesting(!model.isJoining)
            .accessibilityAddTraits(model.isJoining ? .updatesFrequently : [])
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.quiet)
    }

    private var isStacked: Bool { typeSize.isAccessibilitySize }

    private func join() async {
        if let club = await model.join() { onOpen(club) }
    }
}

#if DEBUG
#Preview("Start") {
    NavigationStack {
        StartOrJoinView(
            model: StartOrJoinModel(
                clubs: MyClubs(service: FakeClubService(myUserID: UUID()), cache: ClubCache(folder: .temporaryDirectory)),
                shelf: PreviewShelf(),
                network: FakeNetworkStatus()
            ),
            findModel: FindBookModel(bookSearch: FakeBookSearch(), downloads: BookDownloads(downloader: FakeBookDownloader())),
            onOpen: { _ in }
        )
    }
}

private struct PreviewShelf: BookShelf {
    func remove(_ book: ShelfBook) async throws {}

    func books() async throws -> [ShelfBook] {
        [
            ShelfBook(id: "gutenberg-2852", title: "The Hound of the Baskervilles", author: "Arthur Conan Doyle", file: .temporaryDirectory),
            ShelfBook(id: "gutenberg-1342", title: "Pride and Prejudice", author: "Jane Austen", file: .temporaryDirectory),
        ]
    }
}
#endif
