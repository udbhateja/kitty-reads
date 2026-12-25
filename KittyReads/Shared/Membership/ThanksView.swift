import SwiftUI

/// Thank you: shows after buying, and after "Restore" on the paywall finds a membership
/// (DESIGN.md, section 5, "Thank you"). No back arrow: the bar at the bottom is the only button.
struct ThanksView: View {
    let plan: MemberPlan
    /// "Back to The Lost World", or "Go to my books".
    let backTitle: String
    let onBack: () -> Void

    var body: some View {
        GeometryReader { space in
            // Scrolls only when it doesn't fit, for example with very large text.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ThanksHeader(plan: plan, minHeight: space.size.height * 0.5)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(MembershipWords.whatYouGetNow)
                            .textStyle(.mainButton)
                            .foregroundStyle(Color.ink)
                            .accessibilityAddTraits(.isHeader)
                        MemberTable(rows: MembershipWords.rows, kind: .thanks)
                    }
                    .padding(.horizontal, Spacing.screenEdge)
                    .padding(.top, 26)
                    .padding(.bottom, 20)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        // Blue stays behind the status bar when the page scrolls.
        .safeAreaInset(edge: .top, spacing: 0) {
            Color.clear
                .frame(height: 0)
                .background(Color.blueHeader)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            BackBar(title: backTitle, action: onBack)
        }
        .background(Color.page)
    }
}

/// `blueHeader` with a torn edge, the tea-and-books picture, "Thank you" and the plan.
private struct ThanksHeader: View {
    let plan: MemberPlan
    let minHeight: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Image(.teaAndBooks)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 250)
                .dimmedInDark()
                .pictureEdge(2.5)
                .paperShadow()
                .frame(maxWidth: .infinity)
                .padding(.bottom, 20)
                .accessibilityHidden(true)

            Text(MembershipWords.thankYou)
                .textStyle(.memberName)
                .accessibilityAddTraits(.isHeader)

            Text(MembershipWords.youAre(plan))
                .textStyle(.greeting)
        }
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(Color.onColor)
        .padding(.horizontal, Spacing.screenEdge)
        .padding(.top, 24)
        .padding(.bottom, 20 + TornEdge.depth)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .bottomLeading)
        .background {
            TornEdge(side: .bottom)
                .fill(Color.blueHeader)
                .compositingGroup()
                .shadow(color: .paperShadow, radius: 0, x: 0, y: Size.shadowOffset)
        }
        .zIndex(1)
    }
}

/// The main action: a `pinkAction` bottom bar with a torn edge, like the Find bar.
private struct BackBar: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // Long titles are cut with "…".
            Text(title)
                .textStyle(.mainButton)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(Color.onColor)
                .padding(.horizontal, Spacing.screenEdge)
                .padding(.top, TornEdge.depth)
                .frame(maxWidth: .infinity, minHeight: 72)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background {
            // The shadow only moves up, onto the page.
            TornEdge(side: .top)
                .fill(Color.pinkAction)
                .compositingGroup()
                .shadow(color: .paperShadow, radius: 0, x: 0, y: -Size.shadowOffset)
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

#Preview("Annual") {
    ThanksView(plan: .annual, backTitle: "Back to The Lost World", onBack: {})
}

#Preview("Lifetime, long title") {
    ThanksView(plan: .lifetime, backTitle: "Back to The Adventures of Sherlock Holmes and Other Stories", onBack: {})
}
