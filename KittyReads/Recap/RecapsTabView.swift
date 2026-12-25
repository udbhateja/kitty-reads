import SwiftUI

/// "Recaps", the third tab in the club (DESIGN.md, Meeting recap, "Recaps tab"):
/// my waiting recordings first, then the club's recaps, newest first, and the record bar.
/// The agree message and the recap warning are drawn by the club screen, over everything.
struct RecapsTabView: View {
    let model: RecapsModel

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                notes
                    .padding(.top, 16)

                if model.isEmpty {
                    EmptyRecaps()
                        .padding(.top, 6)
                }

                VStack(alignment: .leading, spacing: Spacing.betweenRows) {
                    ForEach(model.pending) { meeting in
                        WaitingRow(meeting: meeting) { model.finish(meeting) }
                    }
                    ForEach(model.recaps) { recap in
                        RecapRow(recap: recap, details: model.details(of: recap), spoken: model.spoken(recap)) {
                            model.open(recap)
                        }
                    }
                }
                .padding(.horizontal, Spacing.screenEdge)
            }
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            recordBar
        }
        // Runs each time the tab shows, also after a meeting's screens close.
        .task { await model.load() }
        // Back from Settings with the microphone turned on.
        .onChange(of: scenePhase) {
            if scenePhase == .active { model.refreshPermission() }
        }
    }

    /// At most these, above the rows. Each is a note strip.
    @ViewBuilder
    private var notes: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.micIsOff {
                NoteStrip(icon: "mic.slash.fill", text: RecapWords.micOff, buttonTitle: RecapWords.openSettings) {
                    if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
                }
            }
            if model.isDailyLimit {
                NoteStrip(icon: "cup.and.saucer.fill", text: RecapWords.dailyLimit)
            }
            if model.isOffline {
                NoteStrip(icon: "wifi.slash", text: RecapWords.offline)
            }
            if model.startFailed {
                NoteStrip(icon: "exclamationmark.triangle.fill", text: "The microphone didn't start.")
            }
        }
        .padding(.bottom, hasNotes ? 16 : 0)
    }

    private var hasNotes: Bool {
        model.micIsOff || model.isDailyLimit || model.isOffline || model.startFailed
    }

    /// Pink "Record a meeting". Turned off with the mic off ("Microphone is off") and at the daily limit.
    private var recordBar: some View {
        RecapBar(
            icon: model.micIsOff ? "mic.slash.fill" : "mic.fill",
            title: model.micIsOff ? RecapWords.micIsOff : RecapWords.recordMeeting,
            isOn: model.canRecord
        ) {
            model.tapRecord()
        }
    }
}

/// One meeting with a recap. The whole row opens it. Chapter number only.
private struct RecapRow: View {
    let recap: MeetingRecap
    let details: String
    let spoken: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        dateText
                        Spacer(minLength: 0)
                        chapterText
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        dateText
                        chapterText
                    }
                }
                Text(details)
                    .textStyle(.hint)
                    .foregroundStyle(Color.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: Size.listRow, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isButton)
    }

    private var dateText: some View {
        Text(RecapWords.date(recap.createdAt))
            .textStyle(.suggestion)
            .foregroundStyle(Color.ink)
    }

    private var chapterText: some View {
        Text("Chapter \(recap.chapter)")
            .textStyle(.label)
            .foregroundStyle(Color.ink)
    }
}

/// A meeting whose recap isn't ready, because the reader left before it was.
/// Only the button can be tapped. No chapter: a meeting has none before the names.
private struct WaitingRow: View {
    let meeting: PendingMeeting
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(RecapWords.date(meeting.recordedAt))
                    .textStyle(.suggestion)
                    .foregroundStyle(Color.ink)
                Text("\(RecapWords.length(meeting.seconds)). Not finished yet.")
                    .textStyle(.hint)
                    .foregroundStyle(Color.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            Button(RecapWords.finish, action: action)
                .buttonStyle(.paper(.normal))
                .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// No recaps yet: the tea-and-books picture (220 pt wide) and one sentence.
private struct EmptyRecaps: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Image(.teaAndBooks)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 220)
                .compositingGroup()
                .dimmedInDark()
                .pictureEdge(colorScheme == .dark ? 1.5 : 0)
                .paperShadow()
                .accessibilityHidden(true)

            Text(RecapWords.empty)
                .textStyle(.greeting)
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Spacing.screenEdge)
        .padding(.bottom, 20)
    }
}

/// The agree message and the recap warning, built like the skip message.
struct RecapsMessageView: View {
    let model: RecapsModel

    var body: some View {
        switch model.message {
        case .agree:
            PaperMessage(
                title: RecapWords.agreeTitle,
                text: RecapWords.agreeText,
                mainButton: RecapWords.agreeYes,
                otherButton: RecapWords.notNow,
                onMain: { Task { await model.agree() } },
                onOther: { model.message = nil }
            )
        case .warning(let recap):
            PaperMessage(
                title: RecapWords.warningTitle(chapter: recap.chapter),
                text: RecapWords.warningText(myChapter: model.room.myChapter, chapter: recap.chapter),
                mainButton: RecapWords.openRecap,
                otherButton: RecapWords.notNow,
                onMain: { model.openAnyway(recap) },
                onOther: { model.message = nil }
            )
        case nil:
            EmptyView()
        }
    }
}
