import SwiftUI

/// "Ask about this line" (DESIGN.md, Reader, Ask bar). It replaces the bottom row
/// while a line is selected and the finger is up. `pinkAction` paper with a torn top,
/// the member's picture, and an X that unselects.
struct AskLineBar: View {
    let member: AIMember
    let onAsk: () -> Void
    let onClear: () -> Void

    @ScaledMetric(relativeTo: .title3) private var pictureSize: CGFloat = 60
    @ScaledMetric(relativeTo: .title3) private var closeSize: CGFloat = 22

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onAsk) {
                HStack(spacing: 12) {
                    // At the largest text sizes: two lines at most, so the bar doesn't hide the page.
                    Text("Ask about this line")
                        .textStyle(.mainButton)
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    MemberPicture(member: member, size: min(pictureSize, 72), edge: 1.5)
                }
                .padding(.leading, Spacing.screenEdge)
                .frame(maxWidth: .infinity, minHeight: 60)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Ask \(member.name) about this line")

            Button(action: onClear) {
                Image(systemName: "xmark")
                    .font(.system(size: min(closeSize, 30), weight: .bold))
                    .frame(width: 46, height: 46)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 14)
            .accessibilityLabel("Unselect the line")
        }
        .foregroundStyle(Color.onColor)
        // A little taller than the bottom row, as drawn. It sits over the page's bottom gap.
        .padding(.top, TornEdge.depth)
        .padding(.bottom, 4)
        .background {
            TornEdge(side: .top)
                .fill(Color.pinkAction)
                .compositingGroup()
                .shadow(color: .paperShadow, radius: 0, x: 0, y: -Size.shadowOffset)
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

#Preview {
    VStack {
        Spacer()
        AskLineBar(member: .margo, onAsk: {}, onClear: {})
    }
    .background(Color.page)
}
