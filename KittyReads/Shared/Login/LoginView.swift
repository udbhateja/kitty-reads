import SwiftUI

/// Login: type a name and get in as a guest (DESIGN.md, Login).
struct LoginView: View {
    @Bindable var model: LoginModel

    /// True while the keyboard is up. Then the big header shrinks to the thin one.
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(spacing: 0) {
            if isTyping {
                LoginThinHeader()
                    .zIndex(1)
            }

            GeometryReader { space in
                // Scrolls only when it doesn't fit, for example with very large text.
                ScrollView {
                    VStack(spacing: 0) {
                        if !isTyping {
                            LoginBigHeader(minHeight: space.size.height * 0.65)
                        }
                        LoginQuestion(model: model)
                            .padding(.top, isTyping ? 22 : 16)
                            .padding(.bottom, 16)
                            .frame(maxHeight: .infinity, alignment: isTyping ? .top : .center)
                    }
                    .frame(minHeight: space.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
            }
            // Blue stays behind the status bar when the page scrolls.
            .safeAreaInset(edge: .top, spacing: 0) {
                if !isTyping {
                    Color.clear
                        .frame(height: 0)
                        .background(Color.blueHeader)
                }
            }

            LoginNameBar(model: model, isTyping: $isTyping)
        }
        // The design has no animation between the two headers.
        .animation(nil, value: isTyping)
        .background(Color.page)
        .onChange(of: model.isOffline) { model.clearFailure() }
    }
}

/// The blue top with the tea-and-books picture, about 60% of the screen.
private struct LoginBigHeader: View {
    let minHeight: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(.teaAndBooks)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 300)
                .dimmedInDark()
                .pictureEdge(2.5)
                .paperShadow()
                .frame(maxWidth: .infinity)
                .padding(.bottom, 32)
                .accessibilityHidden(true)

            Text("Kitty Reads")
                .textStyle(.memberName)
                .accessibilityAddTraits(.isHeader)

            Text("Read a classic with your friends.")
                .textStyle(.label)
        }
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(Color.onColor)
        .padding(.horizontal, Spacing.screenEdge)
        .padding(.top, 34)
        .padding(.bottom, 32 + TornEdge.depth)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
        .background { LoginHeaderPaper() }
    }
}

/// The thin header, shown while the keyboard is up.
private struct LoginThinHeader: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(.teaAndBooks)
                .resizable()
                .scaledToFit()
                .frame(width: 56)
                .dimmedInDark()
                .pictureEdge(1)
                .paperShadow(offset: 2)
                .accessibilityHidden(true)

            // One line, also with very large text: the keyboard leaves little room.
            Text("Kitty Reads")
                .textStyle(.screenTitle)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)
        }
        .foregroundStyle(Color.onColor)
        .padding(.horizontal, Spacing.screenEdge)
        .frame(minHeight: Size.thinHeader)
        .padding(.bottom, TornEdge.depth)
        .background { LoginHeaderPaper().ignoresSafeArea(edges: .top) }
    }
}

/// `blueHeader` with a torn edge and a paper shadow.
private struct LoginHeaderPaper: View {
    var body: some View {
        TornEdge(side: .bottom)
            .fill(Color.blueHeader)
            .compositingGroup()
            .shadow(color: .paperShadow, radius: 0, x: 0, y: Size.shadowOffset)
    }
}

/// The question, and under it the note strip when something is wrong.
private struct LoginQuestion: View {
    let model: LoginModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("What is your name?")
                    .textStyle(.screenTitle)
                    .foregroundStyle(Color.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Your club will see this name.\nNo email or password.")
                    .textStyle(.hint)
                    .foregroundStyle(Color.inkSoft)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Spacing.screenEdge)
            .frame(maxWidth: .infinity, alignment: .leading)

            if model.isOffline {
                NoteStrip(icon: "wifi.slash", text: "No internet. You need it to save your name.")
            } else if model.phase == .failed {
                NoteStrip(
                    icon: "exclamationmark.triangle.fill",
                    text: "That didn't work.",
                    buttonTitle: "Try again"
                ) {
                    await model.submit()
                }
            }
        }
    }
}

/// The bar at the bottom: a `quiet` name field, then a pink "Continue".
private struct LoginNameBar: View {
    @Bindable var model: LoginModel
    var isTyping: FocusState<Bool>.Binding

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At the largest text sizes "Continue" goes under the field, full width.
        let layout = isStacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            field
            continueButton
        }
        .fixedSize(horizontal: false, vertical: true)
        .background {
            // The color runs behind the home bar.
            Color.quiet.ignoresSafeArea(.container, edges: .bottom)
        }
    }

    private var isStacked: Bool { typeSize.isAccessibilitySize }

    private var field: some View {
        TextField("Your name", text: $model.name, prompt: Text("Your name").foregroundStyle(Color.inkSoft))
            .textStyle(.answer)
            .foregroundStyle(Color.ink)
            .tint(Color.blueText)
            .textInputAutocapitalization(.words)
            .autocorrectionDisabled()
            .submitLabel(.continue)
            .focused(isTyping)
            .onSubmit(submit)
            .onChange(of: model.name) { model.limitName() }
            // Keeps the field named for VoiceOver once a name is typed.
            .accessibilityLabel("Your name")
            .padding(.leading, Spacing.screenEdge)
            .padding(.trailing, 12)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 64, maxHeight: .infinity, alignment: .leading)
            // A tap anywhere in the field's area opens the keyboard.
            .contentShape(Rectangle())
            .onTapGesture { isTyping.wrappedValue = true }
    }

    private var continueButton: some View {
        Button(action: submit) {
            // Sized for both words, so the button never changes size.
            ZStack {
                Text("Continue").hidden()
                Text("Saving…").hidden()
                Text(model.isSaving ? "Saving…" : "Continue")
            }
            .textStyle(.mainButton)
            .lineLimit(1)
            .frame(maxWidth: isStacked ? .infinity : nil)
        }
        .buttonStyle(BarButtonStyle(isLoading: model.isSaving))
        .disabled(!model.canContinue)
        .accessibilityAddTraits(model.isSaving ? .updatesFrequently : [])
    }

    private func submit() {
        Task { await model.submit() }
    }
}

#Preview("First open") {
    LoginView(model: LoginModel(auth: FakeBackend(signedIn: false), network: FakeNetworkStatus()))
}

#Preview("No internet") {
    LoginView(model: LoginModel(auth: FakeBackend(signedIn: false), network: FakeNetworkStatus(isOnline: false)))
}

#Preview("Didn't work") {
    let backend = FakeBackend(signedIn: false)
    let model = LoginModel(auth: backend, network: FakeNetworkStatus())
    model.name = "Neha"
    return LoginView(model: model)
        .task {
            await backend.setSignInError(.server(status: 500))
            model.userChanged(to: nil)
            await model.submit()
        }
}
