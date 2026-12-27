import SwiftUI

/// Login (DESIGN.md, Login): "Continue with Apple" or "Continue as guest" (ticket 11.7),
/// then the name step for a guest, or for a new Apple account that came with no name.
struct LoginView: View {
    @Bindable var model: LoginModel

    var body: some View {
        if model.showsChoices {
            LoginChoices(model: model)
        } else {
            LoginNameStep(model: model)
        }
    }
}

/// The big header, a line on what Apple sign-in gives, and the two choices at the bottom.
private struct LoginChoices: View {
    let model: LoginModel

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { space in
                // Scrolls only when it doesn't fit, for example with very large text.
                ScrollView {
                    VStack(spacing: 0) {
                        LoginBigHeader(minHeight: space.size.height * 0.65)
                        ChoicesWords(model: model)
                            .padding(.vertical, 16)
                            .frame(maxHeight: .infinity, alignment: .center)
                    }
                    .frame(minHeight: space.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            // Blue stays behind the status bar when the page scrolls.
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear
                    .frame(height: 0)
                    .background(Color.blueHeader)
            }

            ChoiceButtons(model: model)
        }
        .background(Color.page)
        .onChange(of: model.isOffline) { model.clearFailure() }
    }
}

/// "With Apple, your clubs come back on a new phone.", and under it the note strip when something is wrong.
private struct ChoicesWords: View {
    let model: LoginModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(LoginWords.appleGives)
                .textStyle(.label)
                .foregroundStyle(Color.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Spacing.screenEdge)
                .frame(maxWidth: .infinity, alignment: .leading)

            if model.isOffline {
                NoteStrip(icon: "wifi.slash", text: LoginWords.offlineChoices)
            } else if model.appleFailed {
                // No button: Apple's button is the way to try again.
                NoteStrip(icon: "exclamationmark.triangle.fill", text: LoginWords.didntWork)
            }
        }
    }
}

/// Apple's own button, then an outlined "Continue as guest", at the bottom.
private struct ChoiceButtons: View {
    let model: LoginModel

    var body: some View {
        VStack(spacing: 10) {
            if model.isSigningInWithApple {
                // Apple's button can't say what is happening, so a paper button of the same size does.
                Button {} label: {
                    Text(LoginWords.signingIn).frame(maxWidth: .infinity, minHeight: AppleButtonWords.labelHeight)
                }
                .buttonStyle(.paper(.normal))
                .paperLoading(true)
            } else {
                AppleButton { result in
                    Task { await model.appleSheetEnded(result) }
                }
                .disabled(!model.canSignInWithApple)
            }

            Button(action: model.chooseGuest) {
                Text(LoginWords.continueAsGuest).frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.paper(.outlined))
            .disabled(model.isSigningInWithApple)
        }
        .padding(.horizontal, Spacing.screenEdge)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .background(Color.page)
    }
}

/// Today's name step: the question, and the name bar at the bottom. The big header
/// shrinks to the thin one while the keyboard is up. A guest can go back to the two choices.
private struct LoginNameStep: View {
    @Bindable var model: LoginModel

    /// True while the keyboard is up. Then the big header shrinks to the thin one.
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(spacing: 0) {
            if isTyping {
                LoginThinHeader(onBack: back)
                    .zIndex(1)
            }

            GeometryReader { space in
                // Scrolls only when it doesn't fit, for example with very large text.
                ScrollView {
                    VStack(spacing: 0) {
                        if !isTyping {
                            LoginBigHeader(minHeight: space.size.height * 0.65, onBack: back)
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

    /// Nil hides the back arrow: a new Apple account is already signed in.
    private var back: (() -> Void)? {
        model.showsBack ? { model.goBack() } : nil
    }
}

/// The blue top with the tea-and-books picture, about 60% of the screen.
private struct LoginBigHeader: View {
    let minHeight: CGFloat
    /// Shows the back arrow at the top left when set.
    var onBack: (() -> Void)?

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
        .overlay(alignment: .topLeading) {
            if let onBack {
                LoginBackButton(action: onBack)
                    .padding(.leading, 8)
            }
        }
        .background { LoginHeaderPaper() }
    }
}

/// The back arrow on the blue header, as in the thin header.
private struct LoginBackButton: View {
    let action: () -> Void

    @ScaledMetric(relativeTo: .title) private var arrowSize: CGFloat = 22

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: arrowSize, weight: .bold))
                .foregroundStyle(Color.onColor)
                .frame(minWidth: Spacing.minTouch, minHeight: 48)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(LoginWords.back)
    }
}

/// The thin header, shown while the keyboard is up.
private struct LoginThinHeader: View {
    /// Shows the back arrow when set.
    var onBack: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            if let onBack {
                LoginBackButton(action: onBack)
                    .padding(.leading, -16)
                    .padding(.trailing, -8)
            }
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
                Text(LoginWords.question)
                    .textStyle(.screenTitle)
                    .foregroundStyle(Color.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(model.nameStep == .guest ? LoginWords.guestHint : LoginWords.appleHint)
                    .textStyle(.hint)
                    .foregroundStyle(Color.inkSoft)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Spacing.screenEdge)
            .frame(maxWidth: .infinity, alignment: .leading)

            if model.isOffline {
                NoteStrip(icon: "wifi.slash", text: LoginWords.offlineName)
            } else if model.phase == .failed {
                NoteStrip(
                    icon: "exclamationmark.triangle.fill",
                    text: LoginWords.didntWork,
                    buttonTitle: LoginWords.tryAgain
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
            // The reader just chose to type a name, so the keyboard opens.
            .onAppear { isTyping.wrappedValue = true }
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

/// The words on Login (DESIGN.md, Login).
nonisolated enum LoginWords {
    static let appleGives = "With Apple, your clubs come back on a new phone."
    static let continueAsGuest = "Continue as guest"
    static let signingIn = "Signing in…"
    static let offlineChoices = "No internet. You need it to sign in."
    static let question = "What is your name?"
    static let guestHint = "Your club will see this name.\nNo email or password."
    static let appleHint = "Your club will see this name."
    static let offlineName = "No internet. You need it to save your name."
    static let didntWork = "That didn't work."
    static let tryAgain = "Try again"
    static let back = "Back"
}

#Preview("First open") {
    LoginView(model: LoginModel(auth: FakeBackend(signedIn: false), profile: FakeProfileService(),
                                network: FakeNetworkStatus()))
}

#Preview("No internet") {
    LoginView(model: LoginModel(auth: FakeBackend(signedIn: false), profile: FakeProfileService(),
                                network: FakeNetworkStatus(isOnline: false)))
}

#Preview("Guest name, didn't work") {
    let backend = FakeBackend(signedIn: false)
    let model = LoginModel(auth: backend, profile: FakeProfileService(), network: FakeNetworkStatus())
    return LoginView(model: model)
        .task {
            await backend.setSignInError(.server(status: 500))
            model.userChanged(to: nil)
            model.chooseGuest()
            model.name = "Neha"
            await model.submit()
        }
}
