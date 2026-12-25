import SwiftUI

/// The translation of a picked line, on a paper piece from the bottom, built like the
/// skip message. Its title is a menu of languages. (Not drawn in the design.)
struct LineTranslationView: View {
    let model: LineTranslation
    let onDone: () -> Void

    var body: some View {
        PaperPiece(onOutside: onDone) {
            VStack(alignment: .leading, spacing: 0) {
                languageMenu
                    .padding(.bottom, 8)

                words
                    .padding(.bottom, 18)

                Button(action: onDone) {
                    Text("Done").frame(maxWidth: .infinity)
                }
                .buttonStyle(.paper(.outlined))
            }
        }
        .task(id: model.language) { await model.load() }
    }

    private var languageMenu: some View {
        Menu {
            Picker("Language", selection: Binding(get: { model.language }, set: { model.pick($0) })) {
                ForEach(AILanguage.allCases, id: \.self) { language in
                    Text(language.name).tag(language)
                }
            }
        } label: {
            HStack(spacing: 10) {
                Text("In \(model.language.name)")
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
        .accessibilityLabel("In \(model.language.name). Change the language")
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var words: some View {
        switch model.state {
        case .loading:
            sentence("Translating…", color: .inkSoft)
        case .translated(let translation):
            Text(translation)
                .textStyle(.answer)
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        case .tooLong:
            sentence("Pick a shorter line.")
        case .limit:
            sentence("You’ve translated all your lines for today. More come tomorrow.")
        case .offline:
            problem("No internet. You can still read your book.")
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

#Preview {
    LineTranslationView(
        model: LineTranslation(
            line: BookPassage(chapter: 1, text: "Mr. Sherlock Holmes sat down."),
            reachedChapter: 1,
            translator: FakeLineTranslator()
        ),
        onDone: {}
    )
    .background(Color.page)
}
