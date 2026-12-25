import SwiftUI

/// Thin `blueHeader` header with a torn edge and a paper shadow (DESIGN.md, sections 4 and 5).
/// The blue runs behind the status bar. The tear takes `TornEdge.depth` points at the bottom,
/// so whatever sits under it can tuck in by that much.
///
///   ThinHeader(title: "Find a book") { dismiss() }
struct ThinHeader: View {
    let title: String
    /// Shows the back arrow when set.
    var onBack: (() -> Void)?

    @ScaledMetric(relativeTo: .title) private var arrowSize: CGFloat = 22

    var body: some View {
        HStack(spacing: 4) {
            if let onBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: arrowSize, weight: .bold))
                        .frame(minWidth: Spacing.minTouch, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Back")
            }

            Text(title)
                .textStyle(.screenTitle)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)
        }
        .foregroundStyle(Color.onColor)
        .padding(.leading, onBack == nil ? Spacing.screenEdge : 8)
        .padding(.trailing, 16)
        .frame(minHeight: Size.thinHeader)
        .padding(.bottom, TornEdge.depth)
        .background {
            // The header's shadow only moves down, so it doesn't leave a gap at the left edge.
            TornEdge(side: .bottom)
                .fill(Color.blueHeader)
                .compositingGroup()
                .shadow(color: .paperShadow, radius: 0, x: 0, y: Size.shadowOffset)
                .ignoresSafeArea(edges: .top)
        }
    }
}

#Preview {
    VStack(spacing: 20) {
        ThinHeader(title: "Find a book") {}
        ThinHeader(title: "Kitty Reads")
        Spacer()
    }
    .background(Color.page)
}
