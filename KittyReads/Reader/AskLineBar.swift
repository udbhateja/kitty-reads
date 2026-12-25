import SwiftUI

/// "Ask about this line" and "Translate" (DESIGN.md, Reader, Ask bar). It replaces the
/// bottom row while a line is selected and the finger is up. `pinkAction` paper with a
/// torn top, the member's picture, and an X that unselects.
struct AskLineBar: View {
    let member: AIMember
    let onAsk: () -> Void
    let onTranslate: () -> Void
    let onClear: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title3) private var pictureSize: CGFloat = 60
    @ScaledMetric(relativeTo: .title3) private var closeSize: CGFloat = 22

    var body: some View {
        Group {
            // With very large text the two don't fit side by side.
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        ask
                        close
                    }
                    Rectangle().frame(height: 1).opacity(0.5)
                        .padding(.horizontal, Spacing.screenEdge)
                        .accessibilityHidden(true)
                    translate
                        .padding(.horizontal, Spacing.screenEdge)
                }
            } else {
                HStack(spacing: 0) {
                    ask
                    Rectangle().frame(width: 1, height: 32).opacity(0.5)
                        .padding(.leading, 10)
                        .accessibilityHidden(true)
                    translate
                        .padding(.horizontal, 12)
                    close
                }
            }
        }
        // The bar lies over the bottom row, which is lower. Without this the words get cut.
        .fixedSize(horizontal: false, vertical: true)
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

    private var ask: some View {
        Button(action: onAsk) {
            HStack(spacing: 10) {
                // At the largest text sizes: two lines at most, so the bar doesn't hide the page.
                Text("Ask about this line")
                    .textStyle(.mainButton)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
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
    }

    private var translate: some View {
        Button(action: onTranslate) {
            Text("Translate")
                .textStyle(.mainButton)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(minHeight: 52)
                .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Translate this line")
    }

    private var close: some View {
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
}

#Preview {
    VStack {
        Spacer()
        AskLineBar(member: .margo, onAsk: {}, onTranslate: {}, onClear: {})
    }
    .background(Color.page)
}
