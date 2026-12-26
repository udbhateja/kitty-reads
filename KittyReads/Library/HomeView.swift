import SwiftUI

/// Home: my books and my clubs. The first screen of the app.
struct HomeView: View {
    let model: HomeModel
    let findModel: FindBookModel
    /// Free or Member, for Settings.
    let membership: Membership

    /// The screen Home has opened.
    @State private var opened: Destination?
    /// The book whose row shows "Remove". Only one at a time.
    @State private var swiped: ShelfBook.ID?
    /// The book "Remove this book?" is about.
    @State private var asking: ShelfBook?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Destination: Hashable {
        case findBook
        case book(ReaderBook)
        case club(Club)
        case startOrJoin
        case settings
    }

    var body: some View {
        VStack(spacing: 0) {
            ThinHeader(title: "Kitty Reads", button: HeaderButton(icon: "gearshape.fill", label: "Settings") {
                tap { opened = .settings }
            })
            .zIndex(1)

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    MyBooksSection(
                        model: model,
                        swiped: $swiped,
                        onOpen: { book in tap { opened = .book(book.readerBook) } },
                        onRemove: ask
                    )
                    MyClubsSection(
                        model: model,
                        onOpen: { club in tap { opened = .club(club) } },
                        onStartOrJoin: { tap { opened = .startOrJoin } }
                    )
                }
                .padding(.top, 20)
                .padding(.bottom, 26)
                .frame(maxWidth: .infinity, alignment: .leading)
                // A tap anywhere else closes a swiped row.
                .contentShape(Rectangle())
                .onTapGesture { swiped = nil }
            }
            // Tucks under the header's torn edge.
            .padding(.top, -TornEdge.depth)
            .contentMargins(.top, TornEdge.depth, for: .scrollContent)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                FindBar { tap { opened = .findBook } }
            }
        }
        .background(Color.page)
        .toolbar(.hidden, for: .navigationBar)
        // Covers the Find bar, so "Remove it" is the only pink on the screen.
        .overlay {
            if let asking {
                PaperMessage(
                    title: RemoveWords.title,
                    text: RemoveWords.text(clubBook: model.clubs.hasClub(readingBook: asking.id), ownBook: asking.isOwnBook),
                    mainButton: RemoveWords.remove,
                    otherButton: RemoveWords.keep,
                    onMain: { remove(asking) },
                    onOther: { keep() }
                )
                .transition(.move(edge: .bottom))
            }
        }
        // Runs again when Home comes back, and when a download finishes.
        .task(id: findModel.downloads.onPhoneCount) { await model.loadBooks() }
        // Runs again when Home comes back, and when the internet comes back.
        .task(id: model.isOnline) { await model.loadClubs() }
        // Opening a book, a club or Settings: "That didn't work." is gone on the way back.
        .onDisappear { model.leave() }
        .onChange(of: opened) { swiped = nil }
        .navigationDestination(item: $opened) { destination in
            switch destination {
            case .findBook:
                FindBookView(model: findModel)
            case .book(let book):
                // The skip message says "and your club" for a club's book.
                ReaderView(model: ReaderModel(book: book, inClub: model.clubs.hasClub(readingBook: book.id)))
            case .club(let club):
                ClubView(model: ClubScreenModel(
                    room: model.clubs.room(for: club),
                    downloads: findModel.downloads,
                    places: PhoneBookShelf(),
                    network: model.network
                ))
            case .startOrJoin:
                StartOrJoinView(
                    model: StartOrJoinModel(clubs: model.clubs, shelf: PhoneBookShelf(), network: model.network),
                    findModel: findModel,
                    // The new club opens in place of "Start or join", so back goes to Home.
                    onOpen: { opened = .club($0) }
                )
            case .settings:
                SettingsView(model: SettingsModel(
                    membership: membership,
                    profile: AppProfile.make(),
                    network: model.network,
                    signOut: AppSignOut.make(clubs: model.clubs)
                ))
            }
        }
    }
}

// MARK: - Removing a book

extension HomeView {
    /// With a row swiped open, a tap only closes it.
    private func tap(_ action: () -> Void) {
        if swiped != nil {
            withMotion(Motion.bookRow, reduceMotion: reduceMotion) { swiped = nil }
        } else {
            action()
        }
    }

    private func ask(_ book: ShelfBook) {
        withMotion(Motion.removeMessage, reduceMotion: reduceMotion) {
            swiped = book.id
            asking = book
        }
    }

    private func keep() {
        withMotion(Motion.removeMessage, reduceMotion: reduceMotion) {
            swiped = nil
            asking = nil
        }
    }

    private func remove(_ book: ShelfBook) {
        keep()
        Task {
            await model.remove(book)
            // Find a book and the club then offer it again.
            if !model.removeFailed, let id = book.gutenbergID {
                findModel.downloads.removed(id)
            }
        }
    }
}

/// The section names, "My books" and "My clubs".
private struct SectionName: View {
    let text: String

    var body: some View {
        Text(text)
            .textStyle(.mainButton)
            .foregroundStyle(Color.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct MyBooksSection: View {
    let model: HomeModel
    @Binding var swiped: ShelfBook.ID?
    let onOpen: (ShelfBook) -> Void
    let onRemove: (ShelfBook) -> Void

    var body: some View {
        if model.booksFailed {
            NoteStrip(icon: "exclamationmark.triangle.fill", text: "That didn't work.", buttonTitle: "Try again") {
                await model.loadBooks()
            }
        } else if let books = model.books {
            if books.isEmpty {
                EmptyShelf()
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    SectionName(text: "My books")
                    if model.removeFailed {
                        NoteStrip(icon: "exclamationmark.triangle.fill", text: "That didn't work.")
                            .padding(.horizontal, -Spacing.screenEdge)
                    }
                    LazyVStack(alignment: .leading, spacing: Spacing.betweenRows) {
                        ForEach(books) { book in
                            SwipeToRemoveRow(
                                isOpen: swiped == book.id,
                                onSwipe: { opens in
                                    if opens {
                                        swiped = book.id
                                    } else if swiped == book.id {
                                        swiped = nil
                                    }
                                },
                                onRemove: { onRemove(book) },
                                bookTitle: book.title
                            ) {
                                ShelfBookRow(book: book, onOpen: { onOpen(book) }, onRemove: { onRemove(book) })
                            }
                        }
                    }
                }
                .padding(.horizontal, Spacing.screenEdge)
            }
        }
    }
}

/// No books yet: the tea-and-books picture and one sentence.
private struct EmptyShelf: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Image(.teaAndBooks)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 268)
                .compositingGroup()
                .dimmedInDark()
                .pictureEdge(colorScheme == .dark ? 1.5 : 0)
                .paperShadow()
                .accessibilityHidden(true)

            Text("Your shelf is empty. Find a free classic, or add your own EPUB or PDF.")
                .textStyle(.greeting)
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 14)
        .padding(.horizontal, Spacing.screenEdge)
    }
}

private struct MyClubsSection: View {
    let model: HomeModel
    let onOpen: (Club) -> Void
    let onStartOrJoin: () -> Void

    var body: some View {
        let clubs = model.clubs.clubs
        VStack(alignment: .leading, spacing: 4) {
            titleRow(hasClubs: !clubs.isEmpty)
                .padding(.horizontal, Spacing.screenEdge)

            if model.showsOfflineStrip {
                NoteStrip(icon: "wifi.slash", text: "No internet. Your clubs may not be up to date.")
                    .padding(.vertical, 6)
            } else if model.showsClubsError {
                NoteStrip(icon: "exclamationmark.triangle.fill", text: "That didn't work.", buttonTitle: "Try again") {
                    await model.loadClubs()
                }
                .padding(.vertical, 6)
            }

            if !clubs.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(clubs) { club in
                        ClubRow(club: club, memberCount: model.clubs.memberCounts[club.id]) { onOpen(club) }
                    }
                }
                .padding(.horizontal, Spacing.screenEdge)
            } else if !model.clubs.isLoading {
                noClubs
                    .padding(.horizontal, Spacing.screenEdge)
            }
        }
    }

    /// "My clubs", with "Start or join" on the same line when I have a club.
    private func titleRow(hasClubs: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                SectionName(text: "My clubs")
                Spacer(minLength: 0)
                if hasClubs { startOrJoin("Start or join") }
            }
            VStack(alignment: .leading, spacing: 8) {
                SectionName(text: "My clubs")
                if hasClubs { startOrJoin("Start or join") }
            }
        }
        .frame(minHeight: Size.buttonHeight)
    }

    private var noClubs: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("No clubs yet. Start one, or join a friend’s club with a code.")
                .textStyle(.hint)
                .foregroundStyle(Color.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            startOrJoin("Start or join a club")
        }
    }

    private func startOrJoin(_ title: String) -> some View {
        Button(title, action: onStartOrJoin)
            .buttonStyle(.paper(.outlined))
    }
}
