import SwiftUI

/// One club on Home: its name, how many are in it, and its book.
/// The whole row opens the club.
struct ClubRow: View {
    let club: Club
    /// nil while it isn't known.
    let memberCount: Int?
    let onOpen: () -> Void

    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 24

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: iconSize, weight: .bold))
                    .foregroundStyle(Color.blueSmall)

                VStack(alignment: .leading, spacing: 0) {
                    // At large text sizes the count goes under the name.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            name
                            Spacer(minLength: 0)
                            count
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            name
                            count
                        }
                    }
                    Text(club.bookTitle)
                        .textStyle(.hint)
                        .foregroundStyle(Color.inkSoft)
                }
                .multilineTextAlignment(.leading)
                // Long names wrap at large text sizes, instead of being cut.
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 6)
            .frame(minHeight: Size.listRow)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(voiceOverText)
        .accessibilityAction(.default, onOpen)
    }

    private var name: some View {
        Text(club.name)
            .textStyle(.suggestion)
            .foregroundStyle(Color.ink)
    }

    @ViewBuilder
    private var count: some View {
        if let countText {
            Text(countText)
                .textStyle(.hint)
                .foregroundStyle(Color.inkSoft)
        }
    }

    private var countText: String? {
        memberCount.map { $0 == 1 ? "1 member" : "\($0) members" }
    }

    private var voiceOverText: String {
        let members = countText.map { "\($0), " } ?? ""
        return "\(club.name). \(members)reading \(club.bookTitle). Open the club"
    }
}
