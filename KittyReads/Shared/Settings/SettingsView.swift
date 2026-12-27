import StoreKit
import SwiftUI

/// Settings: my name, my membership, Restore, my account, Sign out, Delete my account, Terms and Privacy.
/// It opens from the settings icon on Home (DESIGN.md, section 5, "Settings").
struct SettingsView: View {
    @State private var model: SettingsModel
    /// Apple's own screen for Annual.
    @State private var isManaging = false
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: SettingsModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        VStack(spacing: 0) {
            ThinHeader(title: SettingsWords.title) { dismiss() }
                .zIndex(1)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let note = model.note {
                        SettingsNote(note: note, model: model)
                            .padding(.bottom, 20)
                    }
                    NamePart(model: model)
                    MembershipPart(model: model, onManage: { isManaging = true })
                        .padding(.top, 28)
                    if model.signInKind != nil {
                        AccountPart(model: model)
                            .padding(.top, 28)
                    }
                    SignOutButton(model: model, onTap: askToSignOut)
                        .padding(.top, 28)
                    DeleteAccountButton(model: model, onTap: askToDelete)
                        .padding(.top, 10)
                }
                // A strip sits 14 pt under the header.
                .padding(.top, model.note == nil ? 20 : 14)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Tucks under the header's torn edge.
            .padding(.top, -TornEdge.depth)
            .contentMargins(.top, TornEdge.depth, for: .scrollContent)
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // The name bar sits on the keyboard. The bottom row hides behind it.
                if model.isEditing {
                    SettingsNameBar(model: model, isTyping: $isTyping)
                } else {
                    SettingsFooter()
                }
            }
        }
        .background(Color.page)
        .toolbar(.hidden, for: .navigationBar)
        .task { await model.loadName() }
        .task { await model.loadSignInKind() }
        // Runs again when the plan changes and when Apple's own screen closes.
        .task(id: RenewalKey(plan: model.plan, isManaging: isManaging)) {
            if !isManaging { await model.loadRenewal() }
        }
        // The name bar opens the keyboard itself, once it is on screen.
        .onChange(of: model.isEditing) { if !model.isEditing { isTyping = false } }
        .onChange(of: model.restoredPlan) {
            if let plan = model.restoredPlan {
                AccessibilityNotification.Announcement(MembershipWords.youAre(plan)).post()
            }
        }
        .onChange(of: model.note) {
            if let note = model.note {
                AccessibilityNotification.Announcement(SettingsNote.words(for: note)).post()
            }
        }
        // The screen behind doesn't change. A tap outside means cancel.
        .overlay {
            if model.asksToSignOut {
                PaperMessage(
                    title: SettingsWords.signOutTitle,
                    text: model.signOutText,
                    mainButton: SettingsWords.signOut,
                    otherButton: SettingsWords.cancel,
                    onMain: confirmSignOut,
                    onOther: cancelSignOut
                )
                .transition(.move(edge: .bottom))
            } else if model.asksToSwitch {
                PaperMessage(
                    title: SettingsWords.switchTitle,
                    text: SettingsWords.switchText,
                    mainButton: SettingsWords.switchButton,
                    otherButton: SettingsWords.cancel,
                    onMain: confirmSwitch,
                    onOther: cancelSwitch
                )
                .transition(.move(edge: .bottom))
            } else if model.asksToDelete {
                PaperMessage(
                    title: SettingsWords.deleteTitle,
                    text: model.deleteText,
                    mainButton: SettingsWords.deleteAccount,
                    otherButton: SettingsWords.cancel,
                    onMain: confirmDelete,
                    onOther: cancelDelete
                )
                .transition(.move(edge: .bottom))
            }
        }
        .manageSubscriptionsSheet(isPresented: $isManaging)
        .fullScreenCover(item: $model.paywall) { paywall in
            PaywallView(model: paywall, onClose: model.closePaywall)
        }
    }

    private func askToSignOut() {
        withMotion(Motion.removeMessage, reduceMotion: reduceMotion) { model.askToSignOut() }
    }

    private func cancelSignOut() {
        withMotion(Motion.removeMessage, reduceMotion: reduceMotion) { model.cancelSignOut() }
    }

    private func confirmSignOut() {
        Task { await model.confirmSignOut() }
    }

    private func askToDelete() {
        withMotion(Motion.removeMessage, reduceMotion: reduceMotion) { model.askToDelete() }
    }

    private func cancelDelete() {
        withMotion(Motion.removeMessage, reduceMotion: reduceMotion) { model.cancelDelete() }
    }

    private func confirmDelete() {
        Task { await model.confirmDelete() }
    }

    private func cancelSwitch() {
        withMotion(Motion.removeMessage, reduceMotion: reduceMotion) { model.cancelSwitch() }
    }

    private func confirmSwitch() {
        Task { await model.confirmSwitch() }
    }

    private struct RenewalKey: Equatable {
        let plan: MemberPlan?
        let isManaging: Bool
    }
}

// MARK: - Parts

/// One strip at a time, 14 pt under the header.
private struct SettingsNote: View {
    let note: SettingsModel.Note
    let model: SettingsModel

    var body: some View {
        switch note {
        case .offline:
            NoteStrip(icon: "wifi.slash", text: Self.words(for: note))
        case .nothingToRestore:
            NoteStrip(icon: "magnifyingglass", text: Self.words(for: note))
        case .restoreFailed:
            NoteStrip(icon: "exclamationmark.triangle.fill", text: Self.words(for: note))
        case .nameNotSaved:
            NoteStrip(icon: "exclamationmark.triangle.fill", text: Self.words(for: note),
                      buttonTitle: SettingsWords.tryAgain) { await model.save() }
        case .nameNotLoaded:
            NoteStrip(icon: "exclamationmark.triangle.fill", text: Self.words(for: note),
                      buttonTitle: SettingsWords.tryAgain) { await model.loadName() }
        case .signOutFailed:
            NoteStrip(icon: "exclamationmark.triangle.fill", text: Self.words(for: note),
                      buttonTitle: SettingsWords.tryAgain) { await model.confirmSignOut() }
        case .appleFailed:
            // No button: Apple's button is the way to try again.
            NoteStrip(icon: "exclamationmark.triangle.fill", text: Self.words(for: note))
        case .deleteFailed:
            NoteStrip(icon: "exclamationmark.triangle.fill", text: Self.words(for: note),
                      buttonTitle: SettingsWords.tryAgain) { await model.confirmDelete() }
        }
    }

    static func words(for note: SettingsModel.Note) -> String {
        switch note {
        case .offline: SettingsWords.offline
        case .nothingToRestore: MembershipWords.nothingToRestore
        case .restoreFailed: MembershipWords.didntGoThrough
        case .nameNotSaved, .nameNotLoaded, .signOutFailed, .appleFailed, .deleteFailed: SettingsWords.didntWork
        }
    }
}

/// "Your name", the name with "Change" (or "Cancel"), and "Your club sees this name."
private struct NamePart: View {
    let model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionName(text: SettingsWords.yourName)
            WordsWithButton {
                nameText
            } button: {
                if model.isEditing {
                    Button(action: model.cancelChange) {
                        Text(SettingsWords.cancel).frame(minWidth: 56)
                    }
                    .buttonStyle(.paper(.outlined))
                    .disabled(model.isSaving)
                    .accessibilityLabel(SettingsWords.cancelSpoken)
                } else {
                    Button(action: model.startChange) {
                        // 92 pt wide with the button's own padding.
                        Text(SettingsWords.change).frame(minWidth: 56)
                    }
                    .buttonStyle(.paper(.outlined))
                    .disabled(!model.canChange)
                    .accessibilityLabel(SettingsWords.changeSpoken)
                }
            }
            Text(SettingsWords.clubSeesName)
                .textStyle(.hint)
                .foregroundStyle(Color.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Spacing.screenEdge)
    }

    @ViewBuilder
    private var nameText: some View {
        if let name = model.name {
            Text(name)
                .textStyle(.greeting)
                .foregroundStyle(Color.ink)
                .lineLimit(1)
                .truncationMode(.tail)
        } else {
            // A still shape while the name loads, like a price on the paywall.
            PaperShape(.button)
                .fill(Color.track)
                .frame(width: 120, height: 22)
                .accessibilityLabel(SettingsWords.loadingName)
        }
    }
}

/// "Membership", the plan with "Manage" for Annual, the date, "Become a member" and "Restore".
private struct MembershipPart: View {
    let model: SettingsModel
    let onManage: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionName(text: SettingsWords.membership)
            WordsWithButton {
                Text(model.planName)
                    .textStyle(.greeting)
                    .foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
            } button: {
                if model.showsManage {
                    Button(action: onManage) {
                        Text(SettingsWords.manage).frame(minWidth: 56)
                    }
                    .buttonStyle(.paper(.outlined, cuts: Self.manageCuts))
                    .disabled(!model.canManage)
                    .accessibilityLabel(SettingsWords.manageSpoken)
                }
            }
            if let term = model.term() {
                Text(term)
                    .textStyle(.hint)
                    .foregroundStyle(Color.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 8)
            }
            VStack(spacing: 10) {
                if model.showsJoin {
                    Button(action: model.openPaywall) {
                        Text(MembershipWords.buy)
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.paper(.main))
                    .disabled(!model.canJoin)
                }
                Button {
                    Task { await model.restore() }
                } label: {
                    Text(model.isRestoring ? MembershipWords.restoring : MembershipWords.restore)
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.paper(.outlined))
                .disabled(!model.canRestore && !model.isRestoring)
                .paperLoading(model.isRestoring)
            }
            .padding(.top, 10)
        }
        .padding(.horizontal, Spacing.screenEdge)
    }

    /// Cut the other way from "Change", so the two don't look copied.
    private static let manageCuts = CornerCuts(
        topLeft: CGSize(width: 3, height: 0),
        topRight: CGSize(width: 0, height: 3),
        bottomRight: CGSize(width: 3, height: 0),
        bottomLeft: CGSize(width: 0, height: 3)
    )
}

/// "Account" (ticket 11.7). A guest gets "Guest", a line on what Apple gives, and Apple's own button.
/// An Apple user gets "Signed in with Apple", and nothing to tap.
private struct AccountPart: View {
    let model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionName(text: SettingsWords.account)
            Text(model.isGuest ? SettingsWords.guest : SettingsWords.signedInWithApple)
                .textStyle(.greeting)
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: Size.buttonHeight, alignment: .leading)
            if model.isGuest {
                Text(SettingsWords.appleKeepsClubs)
                    .textStyle(.hint)
                    .foregroundStyle(Color.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 18)
                if model.isLinking {
                    // Apple's button can't say what is happening, so a paper button of the same size does.
                    Button {} label: {
                        Text(SettingsWords.signingIn).frame(maxWidth: .infinity, minHeight: AppleButtonWords.labelHeight)
                    }
                    .buttonStyle(.paper(.normal))
                    .paperLoading(true)
                } else {
                    AppleButton { result in
                        Task { await model.appleSheetEnded(result) }
                    }
                    .disabled(!model.canLinkApple)
                }
            }
        }
        .padding(.horizontal, Spacing.screenEdge)
    }
}

/// "Sign out": full width, outlined, 50 pt high. It opens the sign-out message.
private struct SignOutButton: View {
    let model: SettingsModel
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Text(SettingsWords.signOut)
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.paper(.outlined))
        .disabled(!model.canSignOut && !model.isSigningOut)
        .paperLoading(model.isSigningOut)
        .padding(.horizontal, Spacing.screenEdge)
    }
}

/// "Delete my account": full width, outlined, 50 pt high, under "Sign out" (ticket 11.8).
/// It opens the delete message. Turned off with no internet.
private struct DeleteAccountButton: View {
    let model: SettingsModel
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Text(model.isDeleting ? SettingsWords.deleting : SettingsWords.deleteAccount)
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.paper(.outlined))
        .disabled(!model.canDelete && !model.isDeleting)
        .paperLoading(model.isDeleting)
        .padding(.horizontal, Spacing.screenEdge)
    }
}

/// "Your name" and "Membership".
private struct SettingsSectionName: View {
    let text: String

    var body: some View {
        Text(text)
            .textStyle(.mainButton)
            .foregroundStyle(Color.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Words with a button at the right edge, on one line 46 pt high.
/// With very large text, the button goes under the words.
private struct WordsWithButton<Words: View, Trailing: View>: View {
    @ViewBuilder let words: Words
    @ViewBuilder let button: Trailing

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                words
                button
            }
            .padding(.vertical, 4)
        } else {
            HStack(spacing: 12) {
                words
                    .frame(maxWidth: .infinity, alignment: .leading)
                button
            }
            .frame(minHeight: Size.buttonHeight)
        }
    }
}

/// "Terms", "Privacy" and the app version, at the bottom of the screen.
private struct SettingsFooter: View {
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 24) {
                links
                Spacer(minLength: 0)
                version
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 24) { links }
                version
            }
        }
        .padding(.horizontal, Spacing.screenEdge)
        .padding(.top, 4)
        .padding(.bottom, 4)
        // Full width, so the middle never shows beside it when it scrolls under.
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.page.ignoresSafeArea(.container, edges: .bottom))
    }

    @ViewBuilder
    private var links: some View {
        link(MembershipWords.terms, to: MembershipLinks.terms)
        link(MembershipWords.privacy, to: MembershipLinks.privacy)
    }

    private var version: some View {
        Text(SettingsWords.version)
            .textStyle(.hint)
            .foregroundStyle(Color.inkSoft)
            .lineLimit(1)
    }

    @ViewBuilder
    private func link(_ title: String, to url: URL?) -> some View {
        if let url {
            Link(destination: url) {
                Text(title)
                    .underline()
                    .textStyle(.hint)
                    .foregroundStyle(Color.blueText)
                    .lineLimit(1)
                    .frame(minWidth: Spacing.minTouch, minHeight: Spacing.minTouch, alignment: .leading)
                    .contentShape(Rectangle())
            }
        }
    }
}

/// The name field and "Save", on top of the keyboard. Built like the name bar in Login.
private struct SettingsNameBar: View {
    @Bindable var model: SettingsModel
    var isTyping: FocusState<Bool>.Binding

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At the largest text sizes "Save" goes under the field, full width.
        let layout = isStacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            field
            saveButton
        }
        .fixedSize(horizontal: false, vertical: true)
        .background {
            // The color runs behind the home bar.
            Color.quiet.ignoresSafeArea(.container, edges: .bottom)
        }
    }

    private var isStacked: Bool { typeSize.isAccessibilitySize }

    private var field: some View {
        TextField(SettingsWords.yourName, text: $model.draft,
                  prompt: Text(SettingsWords.yourName).foregroundStyle(Color.inkSoft))
            .textStyle(.answer)
            .foregroundStyle(Color.ink)
            .tint(Color.blueText)
            .textInputAutocapitalization(.words)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .focused(isTyping)
            .onSubmit(save)
            .onChange(of: model.draft) { model.limitDraft() }
            .accessibilityLabel(SettingsWords.yourName)
            .padding(.leading, Spacing.screenEdge)
            .padding(.trailing, 12)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 64, maxHeight: .infinity, alignment: .leading)
            // A tap anywhere in the field's area opens the keyboard.
            .contentShape(Rectangle())
            .onTapGesture { isTyping.wrappedValue = true }
            // Focus set in the same change that adds the field is sometimes missed.
            .onAppear { isTyping.wrappedValue = true }
    }

    private var saveButton: some View {
        Button(action: save) {
            // Sized for both words, so the button never changes size.
            ZStack {
                Text(SettingsWords.save).hidden()
                Text(SettingsWords.saving).hidden()
                Text(model.isSaving ? SettingsWords.saving : SettingsWords.save)
            }
            .frame(maxWidth: isStacked ? .infinity : nil, minHeight: isStacked ? 58 : nil)
        }
        .buttonStyle(ClubBarButtonStyle(kind: .normal))
        .disabled(!model.canSave && !model.isSaving)
        .paperLoading(model.isSaving)
    }

    private func save() {
        Task { await model.save() }
    }
}

// MARK: - Previews

#if DEBUG
#Preview("Free") {
    NavigationStack {
        SettingsView(model: SettingsPreview.model())
    }
}

#Preview("Annual") {
    NavigationStack {
        SettingsView(model: SettingsPreview.model(
            store: FakeMembershipStore(plan: .annual, renewal: Renewal(date: .now.addingTimeInterval(3e7), willRenew: true))
        ))
    }
}

#Preview("Lifetime, dark") {
    NavigationStack {
        SettingsView(model: SettingsPreview.model(store: FakeMembershipStore(plan: .lifetime)))
    }
    .preferredColorScheme(.dark)
}

#Preview("No internet") {
    NavigationStack {
        SettingsView(model: SettingsPreview.model(online: false))
    }
}

private enum SettingsPreview {
    static func model(store: FakeMembershipStore = FakeMembershipStore(), online: Bool = true) -> SettingsModel {
        let membership = Membership(store: store)
        Task { await membership.check() }
        let defaults = UserDefaults(suiteName: "SettingsPreview") ?? .standard
        let folder = URL.temporaryDirectory.appending(path: "SettingsPreview", directoryHint: .isDirectory)
        let clubs = MyClubs(service: FakeClubService(myUserID: UUID()),
                            cache: ClubCache(folder: folder.appending(path: "Clubs")))
        return SettingsModel(
            membership: membership,
            profile: FakeProfileService(),
            network: FakeNetworkStatus(isOnline: online),
            signOut: SignOut(auth: FakeBackend(), cleanup: SignOutCleanup(
                clubs: clubs, recaps: RecapStore(folder: folder.appending(path: "Recaps")),
                chats: ChatStore(folder: folder.appending(path: "Chats")), defaults: defaults)),
            defaults: defaults
        )
    }
}
#endif
