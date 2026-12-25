import SwiftUI

/// The main action on Home: a `pinkAction` bottom bar with a torn edge.
struct FindBar: View {
    let action: () -> Void

    @ScaledMetric(relativeTo: .title3) private var iconSize: CGFloat = 20

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.system(size: iconSize, weight: .heavy))
                Text("Find a book")
                    .textStyle(.mainButton)
                    .multilineTextAlignment(.center)
            }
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

#Preview {
    VStack {
        Spacer()
        FindBar {}
    }
    .background(Color.page)
}
