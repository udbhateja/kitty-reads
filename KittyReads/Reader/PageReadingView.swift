import SwiftUI

/// The words on a scanned PDF page, on a paper piece from the bottom, built like a picked
/// line's translation (ticket 2.3.2, not drawn in the design). Its title is a menu of the
/// languages the page can be written in. Listen reads the words aloud.
struct PageReadingView: View {
    let model: PageReading
    let onDone: () -> Void

    var body: some View {
        PaperPiece(onOutside: done) {
            VStack(alignment: .leading, spacing: 0) {
                languageMenu
                    .padding(.bottom, 8)

                words
                    .padding(.bottom, 18)

                Button(action: done) {
                    Text("Done").frame(maxWidth: .infinity)
                }
                .buttonStyle(.paper(.outlined))
            }
        }
        .task(id: model.language) { await model.load() }
        .onDisappear { model.stopListening() }
    }

    private func done() {
        model.stopListening()
        onDone()
    }

    private var languageMenu: some View {
        Menu {
            Picker("Written in", selection: Binding(get: { model.language }, set: { model.pick($0) })) {
                ForEach(AILanguage.allCases, id: \.self) { language in
                    Text(language.name).tag(language)
                }
            }
        } label: {
            HStack(spacing: 10) {
                Text("Page \(model.page), in \(model.language.name)")
                    .textStyle(.screenTitle)
                    .multilineTextAlignment(.leading)
                Image(systemName: "chevron.down")
                    .font(.headline.weight(.heavy))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.ink)
            .frame(minHeight: Spacing.minTouch)
            .contentShape(Rectangle())
        }
        // Without this the menu lists the languages backwards when it opens upwards.
        .menuOrder(.fixed)
        .accessibilityLabel("Page \(model.page), in \(model.language.name). Change the language")
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var words: some View {
        switch model.state {
        case .loading:
            sentence(PageWords.reading, color: .inkSoft)
        case .read(let text):
            VStack(alignment: .leading, spacing: Spacing.insideAnswer) {
                Text(text)
                    .textStyle(.answer)
                    .foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                ListenButton(state: model.listen) { model.tapListen() }
                if let problem = model.voiceProblem {
                    NoteStrip(
                        icon: "exclamationmark.triangle.fill",
                        text: problem == .usedUp ? PageWords.voiceUsedUp : PageWords.voiceFailed
                    )
                }
            }
        case .empty:
            sentence(PageWords.noWords)
        case .limit:
            sentence(PageWords.limit)
        case .offline:
            problem(ChatWords.offline)
        case .failed:
            problem(ChatWords.didntWork)
        }
    }

    private func sentence(_ text: String, color: Color = .ink) -> some View {
        Text(text)
            .textStyle(.suggestion)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func problem(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.insideAnswer) {
            sentence(text)
            Button("Try again") {
                Task { await model.load() }
            }
            .buttonStyle(.paper())
        }
    }
}

/// The words for "Read page". Not drawn; the manager may change them.
enum PageWords {
    static let button = "Read page"
    static let reading = "Reading the page…"
    static let noWords = "There are no words on this page."
    static let limit = "You’ve read all your pages for today. More come tomorrow."
    static let voiceFailed = "The voice isn’t working. You can still read the page."
    static let voiceUsedUp = "Spoken replies are used up for today. You can still read the page."
}

/// "Read page" in the PDF reader's bottom row, in the place of "Ask", on a page with no
/// words: a paper button like Ask, with a page-and-viewfinder picture.
struct ReadPageButton: View {
    let action: () -> Void

    @ScaledMetric(relativeTo: .title3) private var iconSize: CGFloat = 26

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "text.viewfinder")
                    .font(.system(size: iconSize, weight: .semibold))
                    .accessibilityHidden(true)
                Text(PageWords.button)
                    .textStyle(.myQuestion)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color.onColor)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(minWidth: 124, minHeight: 56)
            .background(PaperShape(.button).fill(Color.blueButton))
            .contentShape(PaperShape(.button))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Sends a picture of this page to be read.")
    }
}

#Preview {
    PageReadingView(
        model: PageReading(
            page: 12,
            pages: FakePDFPages(),
            reader: FakePageReader(),
            voice: FakeVoiceService(),
            member: .shubh,
            player: FakeVoicePlayer()
        ),
        onDone: {}
    )
    .background(Color.page)
}
