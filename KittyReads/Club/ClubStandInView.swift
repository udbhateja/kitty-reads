import SwiftUI

/// Stands in for the club screens until they are built: the design's header
/// (straight edge) and one line.
struct ClubStandInView: View {
    let title: String
    /// The club's book.
    var subtitle: String?
    let message: String

    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .title) private var arrowSize: CGFloat = 22

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: arrowSize, weight: .bold))
                        .frame(minWidth: Spacing.minTouch, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Back")

                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .textStyle(.screenTitle)
                        .lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    if let subtitle {
                        Text(subtitle)
                            .textStyle(.hint)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.onColor)
            .padding(.leading, 8)
            .padding(.trailing, 16)
            .padding(.vertical, 6)
            .frame(minHeight: Size.thinHeader)
            .background {
                Color.blueHeader
                    .compositingGroup()
                    .shadow(color: .paperShadow, radius: 0, x: 0, y: Size.shadowOffset)
                    .ignoresSafeArea(edges: .top)
            }
            .zIndex(1)

            ScrollView {
                Text(message)
                    .textStyle(.greeting)
                    .foregroundStyle(Color.ink)
                    .padding(.top, 24)
                    .padding(.horizontal, Spacing.screenEdge)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color.page)
        .toolbar(.hidden, for: .navigationBar)
    }
}

#Preview {
    ClubStandInView(title: "Sunday Kitty", subtitle: "The Hound of the Baskervilles", message: "Club chat is coming soon.")
}
