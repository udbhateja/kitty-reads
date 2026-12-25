import SwiftUI

/// One meeting's screens (DESIGN.md, Meeting recap): Record, making the recap, Names and the recap.
/// While recording there is no back arrow and swipe-to-go-back is off, so a recording
/// can't be left by mistake. From then on, leaving keeps the recording on the phone.
struct MeetingView: View {
    let model: MeetingModel

    @State private var network = NetworkMonitor()
    @State private var asksToThrow = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            switch model.phase {
            case .recording:
                RecordScreen(model: model) { ask() }
            case .done(let recap):
                RecapScreen(recap: recap, room: model.room) { dismiss() }
            case .gone:
                Color.page
            case .making, .failed, .naming:
                thinHeader
                    .zIndex(1)
                content
                    // Tucks under the header's torn edge.
                    .padding(.top, -TornEdge.depth)
                    .safeAreaPadding(.top, TornEdge.depth)
            }
        }
        .background(Color.page)
        .toolbar(.hidden, for: .navigationBar)
        // Swipe-to-go-back is off while recording (see `SwipeBack`).
        .navigationBarBackButtonHidden(model.phase == .recording)
        // The screen behind doesn't change. While recording, the recording goes on.
        .overlay {
            if asksToThrow {
                PaperMessage(
                    title: RecapWords.throwTitle,
                    text: RecapWords.throwText,
                    mainButton: RecapWords.throwYes,
                    otherButton: RecapWords.keepIt,
                    onMain: {
                        asksToThrow = false
                        model.throwAway()
                    },
                    onOther: { keep() }
                )
                .transition(.move(edge: .bottom))
            }
        }
        .task { await network.watch() }
        .onChange(of: network.isOnline, initial: true) {
            model.isOnline = network.isOnline
        }
        .task { await model.watchRecording() }
        // Sends, waits and makes the recap while the phase is `.making`. Leaving stops it,
        // and the recording waits on the phone.
        .task(id: model.phase) {
            if model.phase == .making { await model.make() }
        }
        .onChange(of: model.phase) {
            if model.phase == .gone { dismiss() }
            // A recap that can't be thrown away any more closes the message.
            if !model.canThrowAway { asksToThrow = false }
        }
        .onDisappear { model.stopListening() }
    }

    private var thinHeader: some View {
        let title = model.phase == .naming ? RecapWords.namesTitle : RecapWords.recapTitle
        return ThinHeader(
            title: title,
            onBack: { back() },
            button: model.canThrowAway ? .throwAway { ask() } : nil
        )
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .making:
            ScrollView {
                NamesPlaceholder(text: model.makingText)
            }
            .scrollBounceBehavior(.basedOnSize)
        case .failed(let failure):
            FailedNote(failure: failure) { model.tryAgain() }
                .padding(.top, 12 + TornEdge.depth)
                .frame(maxHeight: .infinity, alignment: .top)
        case .naming:
            NamesScreen(model: model)
        case .recording, .done, .gone:
            EmptyView()
        }
    }

    /// The back arrow. In Names it goes back one voice; on the first one it leaves.
    private func back() {
        if model.back() { dismiss() }
    }

    private func ask() {
        withMotion(Motion.removeMessage, reduceMotion: reduceMotion) { asksToThrow = true }
    }

    private func keep() {
        withMotion(Motion.removeMessage, reduceMotion: reduceMotion) { asksToThrow = false }
    }
}

/// "That didn't work…", "No internet…", the daily limit strip, or nothing heard. No bottom bar.
private struct FailedNote: View {
    let failure: MeetingFailure
    let onRetry: @MainActor () -> Void

    var body: some View {
        switch failure {
        case .didntWork:
            NoteStrip(icon: "exclamationmark.triangle.fill", text: RecapWords.didntWork,
                      buttonTitle: RecapWords.tryAgain) { onRetry() }
        case .noInternet:
            NoteStrip(icon: "wifi.slash", text: RecapWords.noInternet,
                      buttonTitle: RecapWords.tryAgain) { onRetry() }
        case .dailyLimit:
            NoteStrip(icon: "cup.and.saucer.fill", text: RecapWords.dailyLimit)
        case .nothingHeard:
            NoteStrip(icon: "exclamationmark.triangle.fill", text: RecapWords.nothingHeard)
        }
    }
}

// MARK: - Record

/// The record header with the big bars and the time, the time left, a few words,
/// and "Stop and make the recap", the only way to stop.
private struct RecordScreen: View {
    let model: MeetingModel
    let onThrowAway: () -> Void

    /// The clock's height. The blue header goes up behind it.
    @State private var clockSpace: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    RecordHeader(elapsed: model.elapsed, clockSpace: clockSpace, onThrowAway: onThrowAway)

                    RecapProgressRow(
                        text: RecapWords.timeLeft(model.timeLeft),
                        trailing: RecapWords.upTo,
                        value: model.recordedPart
                    )
                    .padding(.top, 18 - TornEdge.depth)
                    .padding(.horizontal, Spacing.screenEdge)

                    Text(RecapWords.keepPhone)
                        .textStyle(.greeting)
                        .foregroundStyle(Color.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 22)
                        .padding(.horizontal, Spacing.screenEdge)

                    Text(RecapWords.stopsByItself)
                        .textStyle(.hint)
                        .foregroundStyle(Color.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                        .padding(.horizontal, Spacing.screenEdge)
                        .padding(.bottom, 24)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .ignoresSafeArea(edges: .top)

            RecapBar(icon: "stop.fill", title: RecapWords.stop, look: .live, isOn: model.canStop) {
                Task { await model.stop() }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { clockSpace = $0 }
    }
}

/// `blueHeader` with a torn edge, a little under half the screen: "Recording", the throw-away
/// button, the big bars and the big time number. No back arrow.
private struct RecordHeader: View {
    let elapsed: TimeInterval
    let clockSpace: CGFloat
    let onThrowAway: () -> Void
    @ScaledMetric(relativeTo: .title) private var iconSize: CGFloat = 24

    /// A picture, not text: it stays 84 pt (DESIGN.md, Growing text).
    private static let timeFont = Font.custom(FontName.anek, fixedSize: 84).weight(.heavy)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(RecapWords.recording)
                    .textStyle(.screenTitle)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: onThrowAway) {
                    Image(systemName: "trash.fill")
                        .font(.system(size: iconSize, weight: .bold))
                        .frame(minWidth: 46, minHeight: 46)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(RecapWords.throwAway)
                .padding(.trailing, -4)
            }
            .frame(minHeight: Size.thinHeader)
            .padding(.leading, Spacing.screenEdge)
            .padding(.trailing, 16)

            BigBars()
                .padding(.top, 14)
                .padding(.horizontal, Spacing.screenEdge)

            Text(RecapWords.clock(elapsed))
                .font(Self.timeFont)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .shadow(color: .paperShadow, radius: 0, x: Size.shadowOffset, y: Size.shadowOffset)
                .padding(.top, 6)
                .padding(.horizontal, Spacing.screenEdge)
                .accessibilityLabel(RecapWords.spokenClock(elapsed))
        }
        .foregroundStyle(Color.onColor)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, clockSpace)
        .padding(.bottom, 14 + TornEdge.depth)
        .background {
            TornEdge(side: .bottom)
                .fill(Color.blueHeader)
                .compositingGroup()
                .shadow(color: .paperShadow, radius: 0, x: 0, y: Size.shadowOffset)
                // Pulled up past the top, so it is still blue when the page bounces.
                .padding(.top, -300)
        }
    }
}

// MARK: - Names

/// One voice at a time: "Who is this?", Listen, the names, and "Next voice".
private struct NamesScreen: View {
    let model: MeetingModel

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        RecapProgressRow(text: model.progressText, value: model.voiceProgress)
                            .id("top")

                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .center, spacing: 12) {
                                question
                                Spacer(minLength: 0)
                                listen
                            }
                            VStack(alignment: .leading, spacing: 10) {
                                question
                                listen
                            }
                        }
                        .padding(.top, 20)

                        Text(RecapWords.listenHint)
                            .textStyle(.hint)
                            .foregroundStyle(Color.inkSoft)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 6)

                        VStack(spacing: 10) {
                            ForEach(Array(model.choices.enumerated()), id: \.element) { index, choice in
                                NameChoiceButton(
                                    title: model.title(of: choice),
                                    tile: tile(for: choice),
                                    isPicked: model.picked == choice,
                                    cuts: ChoiceButton.cuts[index % ChoiceButton.cuts.count]
                                ) {
                                    model.pick(choice)
                                }
                            }
                        }
                        .padding(.top, 18)
                    }
                    .padding(.top, 16 + TornEdge.depth)
                    .padding(.horizontal, Spacing.screenEdge)
                    .padding(.bottom, 16)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: model.voiceIndex) { proxy.scrollTo("top", anchor: .top) }
            }

            RecapBar(
                title: model.isSavingNames ? RecapWords.makingShort
                    : (model.isLastVoice ? RecapWords.seeRecap : RecapWords.nextVoice),
                isOn: model.picked != nil,
                isLoading: model.isSavingNames
            ) {
                Task { await model.next() }
            }
        }
    }

    private var question: some View {
        Text(RecapWords.whoIsThis)
            .textStyle(.quizQuestion)
            .foregroundStyle(Color.ink)
            .accessibilityAddTraits(.isHeader)
    }

    private var listen: some View {
        ClipListenButton(isPlaying: model.isListening) { model.toggleListen() }
    }

    private func tile(for choice: NamePick) -> PersonTile.Kind? {
        let room = model.room
        switch choice {
        case .me:
            let name = room.members.first { $0.userID == room.myUserID }?.name ?? RecapWords.you
            return .me(name: name, userID: room.myUserID)
        case .friend(let id):
            return .friend(name: model.title(of: choice), userID: id)
        case .someoneElse:
            return nil
        }
    }
}
