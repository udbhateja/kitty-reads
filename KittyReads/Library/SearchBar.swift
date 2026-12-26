import SwiftUI

/// Edge-to-edge search bar, built like the typing bar: a `quiet` field with
/// `magnifyingglass`, an X to clear it, and a pink "Search" (DESIGN.md, Library).
/// Search starts only on "Search" or the keyboard's Search key.
struct SearchBar: View {
    @Binding var text: String
    let hasWords: Bool
    let isSearching: Bool
    let onSearch: () -> Void
    let onClear: () -> Void
    /// True while something covers the screen, such as the paywall or Files. The keyboard goes down.
    var hidesKeyboard = false

    @FocusState private var isFocused: Bool
    /// The cursor goes in once, when Find a book opens. Not again on the way back from a book.
    @State private var hasFocused = false
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 20
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At the largest text sizes the field and "Search" don't fit side by side,
        // so "Search" goes under the field, full width.
        let layout = isStacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            field
            searchButton
        }
        .fixedSize(horizontal: false, vertical: true)
        // The keyboard comes up with the screen, so the reader can type straight away.
        .task {
            guard !hasFocused else { return }
            hasFocused = true
            isFocused = true
        }
        .onChange(of: hidesKeyboard) { _, hides in
            if hides { isFocused = false }
        }
    }

    private var isStacked: Bool { typeSize.isAccessibilitySize }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: iconSize, weight: .bold))
                .foregroundStyle(Color.inkSoft)
                .accessibilityHidden(true)

            TextField("Title or author", text: $text, prompt: Text("Title or author").foregroundStyle(Color.inkSoft))
                .textStyle(.answer)
                .foregroundStyle(Color.ink)
                .tint(Color.blueText)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($isFocused)
                .onSubmit(search)

            if !text.isEmpty {
                Button {
                    onClear()
                    isFocused = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: iconSize * 0.8, weight: .bold))
                        .foregroundStyle(Color.inkSoft)
                        .frame(minWidth: Spacing.minTouch, minHeight: Spacing.minTouch)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Clear the search")
            }
        }
        .padding(.leading, Spacing.screenEdge)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color.quiet)
    }

    private var searchButton: some View {
        Button(action: search) {
            // Sized for the longer word, so the button never changes size.
            ZStack {
                Text("Searching…").hidden()
                Text(isSearching ? "Searching…" : "Search")
            }
            .textStyle(.mainButton)
            .lineLimit(1)
            .frame(maxWidth: isStacked ? .infinity : nil)
        }
        .buttonStyle(BarButtonStyle(isLoading: isSearching))
        .disabled(!hasWords)
        .allowsHitTesting(!isSearching)
        .accessibilityAddTraits(isSearching ? .updatesFrequently : [])
    }

    private func search() {
        guard hasWords, !isSearching else { return }
        isFocused = false
        onSearch()
    }
}

/// The pink button at the end of a bar: full height, no cut corners.
/// Turned off: `quiet` with `inkSoft` text. Loading keeps the pink.
/// Login's name bar uses it too.
struct BarButtonStyle: ButtonStyle {
    let isLoading: Bool

    func makeBody(configuration: Configuration) -> some View {
        BarButtonBody(configuration: configuration, isLoading: isLoading)
    }
}

private struct BarButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let isLoading: Bool

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let isOn = isEnabled || isLoading
        configuration.label
            .foregroundStyle(isOn ? Color.onColor : Color.inkSoft)
            .padding(.horizontal, 20)
            .frame(minHeight: 58)
            .frame(maxHeight: .infinity)
            .background(isOn ? Color.pinkAction : Color.quiet)
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

#Preview {
    @Previewable @State var text = "doyle"
    VStack(spacing: 20) {
        SearchBar(text: $text, hasWords: true, isSearching: false, onSearch: {}, onClear: { text = "" })
        SearchBar(text: .constant("doyle"), hasWords: true, isSearching: true, onSearch: {}, onClear: {})
        SearchBar(text: .constant(""), hasWords: false, isSearching: false, onSearch: {}, onClear: {})
    }
    .background(Color.page)
}
