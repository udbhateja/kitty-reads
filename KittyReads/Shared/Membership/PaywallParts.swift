import SwiftUI

/// "What you get": the Free and Member limits, or on Thank you the Member limits only.
/// The Member column sits on one `quiet` paper piece. No lines between rows.
struct MemberTable: View {
    enum Kind {
        /// "What you get", Free and Member. The paper piece is 88 pt wide.
        case paywall
        /// The Member column only, with no title row. The paper piece is 106 pt wide.
        case thanks
    }

    let rows: [LimitRow]
    let kind: Kind

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var column: CGFloat = 88

    var body: some View {
        if typeSize.isAccessibilitySize {
            stacked
        } else {
            table
        }
    }

    // MARK: Table

    /// The columns grow with the text, but leave the names room.
    private var freeWidth: CGFloat { min(column, 130) }
    private var memberWidth: CGFloat { min(kind == .thanks ? column * 106 / 88 : column, 150) }

    private var table: some View {
        VStack(spacing: 0) {
            if kind == .paywall {
                HStack(alignment: .center, spacing: 0) {
                    Text(MembershipWords.whatYouGet)
                        .textStyle(.mainButton)
                        .accessibilityAddTraits(.isHeader)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    // Each row says "Free" and "Member" to VoiceOver itself.
                    Text(MembershipWords.free)
                        .textStyle(.label)
                        .frame(width: freeWidth)
                        .accessibilityHidden(true)
                    Text(MembershipWords.member)
                        .textStyle(.button)
                        .frame(width: memberWidth)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 2)
            }

            ForEach(rows) { row in
                HStack(alignment: .center, spacing: 0) {
                    Text(row.name)
                        .textStyle(.suggestion)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if kind == .paywall {
                        Text(row.free)
                            .textStyle(.label)
                            .frame(width: freeWidth)
                    }
                    Text(row.member)
                        .textStyle(.button)
                        .frame(width: memberWidth)
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 34)
                .padding(.vertical, kind == .paywall ? 5 : 8)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken(row))
            }
        }
        .padding(.vertical, kind == .paywall ? 1 : 4)
        .foregroundStyle(Color.ink)
        .background(alignment: .trailing) {
            PaperShape(.button)
                .fill(Color.quiet)
                .frame(width: memberWidth)
        }
    }

    // MARK: Very large text

    /// Three columns don't fit with very large text, so each row goes under its name.
    private var stacked: some View {
        VStack(alignment: .leading, spacing: 14) {
            if kind == .paywall {
                Text(MembershipWords.whatYouGet)
                    .textStyle(.mainButton)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 6) {
                    Text(row.name)
                        .textStyle(.suggestion)
                    if kind == .paywall {
                        Text("\(MembershipWords.free): \(row.free)")
                            .textStyle(.label)
                    }
                    Text(kind == .paywall ? "\(MembershipWords.member): \(row.member)" : row.member)
                        .textStyle(.button)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(PaperShape(.button).fill(Color.quiet))
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken(row))
            }
        }
        .foregroundStyle(Color.ink)
    }

    private func spoken(_ row: LimitRow) -> String {
        kind == .paywall ? row.spoken : "\(row.name). \(row.member)."
    }
}

/// One thing to buy: a full-width paper button, built like the quiz choice.
/// Picked: `blueButton` with a checkmark. Not picked: like an outlined button.
struct PlanCard: View {
    let plan: MemberPlan
    /// nil while the price loads.
    let price: String?
    /// False with no internet and when the prices didn't load.
    let showsPrice: Bool
    let isPicked: Bool
    let cuts: CornerCuts
    let action: () -> Void

    /// Two fixed cuts, by turn. Never random.
    static let cuts: [CornerCuts] = [
        CornerCuts(topLeft: CGSize(width: 0, height: 3), topRight: CGSize(width: 3, height: 0),
                   bottomRight: CGSize(width: 0, height: 3), bottomLeft: CGSize(width: 2, height: 0)),
        CornerCuts(topLeft: CGSize(width: 2, height: 0), topRight: CGSize(width: 0, height: 3),
                   bottomRight: CGSize(width: 3, height: 0), bottomLeft: CGSize(width: 0, height: 3)),
    ]

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var checkSize: CGFloat = 20

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                nameAndPrice
                // Kept empty when not picked, so the two prices line up.
                Image(systemName: "checkmark")
                    .font(.system(size: checkSize, weight: .bold))
                    .frame(width: checkSize + 4)
                    .opacity(isPicked ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(isPicked ? Color.onColor : Color.blueText)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(PaperShape(cuts).fill(isPicked ? Color.blueButton : Color.page))
            .overlay {
                if !isPicked {
                    PaperShape(cuts).stroke(Color.blueText, lineWidth: 2).padding(1)
                }
            }
            .contentShape(PaperShape(cuts))
        }
        .buttonStyle(PlanCardPressStyle())
        .accessibilityLabel(spoken)
        .accessibilityValue(isPicked ? MembershipWords.picked : "")
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    /// The price goes under the name with very large text.
    private var nameAndPrice: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return layout {
            Text(plan.name)
                .textStyle(.suggestion)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if showsPrice {
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 0) {
                    if let price {
                        Text(price)
                            .textStyle(.mainButton)
                    } else {
                        // Still, with no spinner.
                        PaperShape(.bar)
                            .fill(Color.track)
                            .frame(width: 64, height: 18)
                            .padding(.vertical, 4)
                    }
                    Text(plan.per)
                        .textStyle(.hint)
                }
            }
        }
    }

    private var spoken: String {
        guard showsPrice else { return plan.name }
        guard let price else { return "\(plan.name), \(MembershipWords.loadingPrice)" }
        return "\(plan.name), \(price) \(plan.per)"
    }
}

/// Pressed: 85% opacity, like the other paper buttons.
private struct PlanCardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.85 : 1)
    }
}
