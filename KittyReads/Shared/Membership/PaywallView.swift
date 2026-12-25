import SwiftUI

/// The paywall, and Thank you after buying (DESIGN.md, section 5, "Paywall").
/// It has no back arrow: "Not now" is the way out.
struct PaywallView: View {
    let model: PaywallModel
    /// "Not now", and the button on Thank you.
    let onClose: () -> Void

    var body: some View {
        Group {
            if let plan = model.thanks {
                ThanksView(plan: plan, backTitle: model.backTitle, onBack: onClose)
            } else {
                PaywallScreen(model: model, onNotNow: onClose)
            }
        }
        .onAppear { model.membership.isPaywallOpen = true }
        .onDisappear { model.membership.isPaywallOpen = false }
    }
}

private struct PaywallScreen: View {
    let model: PaywallModel
    let onNotNow: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ThinHeader(title: MembershipWords.title)
                .zIndex(1)

            // The part between the header and the buttons scrolls when it doesn't fit.
            GeometryReader { space in
                ScrollView {
                    PaywallMiddle(model: model)
                        .padding(.top, TornEdge.depth)
                        .frame(minHeight: space.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            // Tucks under the header's torn edge.
            .padding(.top, -TornEdge.depth)

            PaywallButtons(model: model, onNotNow: onNotNow)
                // With very large text the buttons grow, so their words never get cut.
                .fixedSize(horizontal: false, vertical: true)
        }
        .background(Color.page)
        // Loads the prices when the paywall opens, and again when the internet comes back.
        .task(id: model.isOffline) { await model.loadPrices() }
        .onChange(of: model.note) { _, note in
            if let note { AccessibilityNotification.Announcement(PaywallNote.text(for: note)).post() }
        }
    }
}

/// The note strip, the table, the cards and the small print.
private struct PaywallMiddle: View {
    let model: PaywallModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let note = model.note {
                PaywallNote(note: note, model: model)
                    .padding(.top, 14)
            }

            // The table sits in the middle of the space above the cards.
            Spacer(minLength: 14)
            VStack(alignment: .leading, spacing: 6) {
                MemberTable(rows: MembershipWords.rows, kind: .paywall)
                if model.showsRoomLine {
                    Text(MembershipWords.roomLine)
                        .textStyle(.hint)
                        .foregroundStyle(Color.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, Spacing.screenEdge)
            Spacer(minLength: 14)

            PlanCards(model: model)
                .padding(.horizontal, Spacing.screenEdge)

            SmallPrint()
                .padding(.horizontal, Spacing.screenEdge)
                .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One strip at a time, 14 pt under the header.
private struct PaywallNote: View {
    let note: PaywallModel.Note
    let model: PaywallModel

    var body: some View {
        switch note {
        case .offline:
            NoteStrip(icon: "wifi.slash", text: Self.text(for: note))
        case .noPrices:
            NoteStrip(icon: "exclamationmark.triangle.fill", text: Self.text(for: note),
                      buttonTitle: MembershipWords.tryAgain) {
                await model.loadPrices()
            }
        case .didntGoThrough:
            // No button: "Become a member" is the way to try again. A tap takes it away.
            NoteStrip(icon: "exclamationmark.triangle.fill", text: Self.text(for: note))
                .contentShape(Rectangle())
                .onTapGesture { model.dismissProblem() }
                .accessibilityAction(named: "Hide") { model.dismissProblem() }
        case .nothingToRestore:
            NoteStrip(icon: "magnifyingglass", text: Self.text(for: note))
        case .waiting:
            NoteStrip(icon: "person.2.fill", text: Self.text(for: note))
        }
    }

    static func text(for note: PaywallModel.Note) -> String {
        switch note {
        case .offline: MembershipWords.offline
        case .noPrices: MembershipWords.noPrices
        case .didntGoThrough: MembershipWords.didntGoThrough
        case .nothingToRestore: MembershipWords.nothingToRestore
        case .waiting: MembershipWords.waiting
        }
    }
}

/// Annual Member and Lifetime Member. One is always picked.
private struct PlanCards: View {
    let model: PaywallModel

    var body: some View {
        VStack(spacing: 10) {
            ForEach(Array(MemberPlan.allCases.enumerated()), id: \.element) { index, plan in
                PlanCard(
                    plan: plan,
                    price: model.price(of: plan),
                    showsPrice: model.showsPrices,
                    isPicked: model.picked == plan,
                    cuts: PlanCard.cuts[index % PlanCard.cuts.count]
                ) {
                    model.pick(plan)
                }
                // While Apple answers, the cards keep their look but can't be tapped.
                .allowsHitTesting(model.canPick)
            }
        }
    }
}

/// The small print Apple asks for, and the Terms and Privacy links.
private struct SmallPrint: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(MembershipWords.smallPrint)
                .textStyle(.hint)
                .foregroundStyle(Color.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 24) {
                link(MembershipWords.terms, to: MembershipLinks.terms)
                link(MembershipWords.privacy, to: MembershipLinks.privacy)
            }
        }
    }

    @ViewBuilder
    private func link(_ title: String, to url: URL?) -> some View {
        if let url {
            Link(destination: url) {
                Text(title)
                    .underline()
                    .textStyle(.hint)
                    .foregroundStyle(Color.blueText)
                    .frame(minWidth: Spacing.minTouch, minHeight: Spacing.minTouch, alignment: .leading)
                    .contentShape(Rectangle())
            }
        }
    }
}

/// "Become a member", then "Restore" and "Not now". Always at the bottom.
private struct PaywallButtons: View {
    let model: PaywallModel
    let onNotNow: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Button {
                Task { await model.buy() }
            } label: {
                Text(model.isBuying ? MembershipWords.buying : MembershipWords.buy)
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(.paper(.main))
            .disabled(!model.canBuy && !model.isBuying)
            .paperLoading(model.isBuying)

            // With very large text, they go under each other.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { restore; notNow }
                VStack(spacing: 10) { restore; notNow }
            }
        }
        .padding(.horizontal, Spacing.screenEdge)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Color.page)
    }

    private var restore: some View {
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

    private var notNow: some View {
        Button(action: onNotNow) {
            Text(MembershipWords.notNow)
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.paper(.outlined, cuts: PaywallButtons.notNowCuts))
        .disabled(!model.canLeave)
    }

    /// Cut the other way from "Restore", so the two don't look copied.
    private static let notNowCuts = CornerCuts(
        topLeft: CGSize(width: 3, height: 0),
        topRight: CGSize(width: 0, height: 3),
        bottomRight: CGSize(width: 3, height: 0),
        bottomLeft: CGSize(width: 0, height: 3)
    )
}

#Preview("Paywall") {
    PaywallView(
        model: PaywallModel(reason: .book(title: "The Lost World"),
                            membership: Membership(store: FakeMembershipStore()),
                            network: FakeNetworkStatus()),
        onClose: {}
    )
}

#Preview("Loading") {
    PaywallView(
        model: PaywallModel(reason: .book(title: "The Lost World"),
                            membership: Membership(store: FakeMembershipStore(priceDelay: .seconds(3600))),
                            network: FakeNetworkStatus()),
        onClose: {}
    )
}

#Preview("Offline") {
    PaywallView(
        model: PaywallModel(reason: .book(title: "The Lost World"),
                            membership: Membership(store: FakeMembershipStore()),
                            network: FakeNetworkStatus(isOnline: false)),
        onClose: {}
    )
}

#Preview("Prices didn't load") {
    PaywallView(
        model: PaywallModel(reason: .book(title: "The Lost World"),
                            membership: Membership(store: FakeMembershipStore(prices: .failure(.badReply))),
                            network: FakeNetworkStatus()),
        onClose: {}
    )
}
