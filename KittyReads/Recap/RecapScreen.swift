import SwiftUI

/// A finished recap (DESIGN.md, Meeting recap, "Recap"): the big header with the meeting's chapter,
/// the summary, and who said what. No AI member hosts it, and it has no bottom bar.
/// Scrolled, the header shrinks to the thin header, with no animation.
struct RecapScreen: View {
    let recap: MeetingRecap
    let room: ClubRoom
    let onBack: () -> Void

    @State private var isScrolled = false
    @State private var clockSpace: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                RecapHeader(recap: recap, clockSpace: clockSpace, onBack: onBack)

                SectionTitle(text: RecapWords.summary)
                    .padding(.top, 22 - TornEdge.depth)
                Text(recap.summary)
                    .textStyle(.answer)
                    .foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                    .padding(.horizontal, Spacing.screenEdge)

                SectionTitle(text: RecapWords.whoSaidWhat)
                    .padding(.top, 24)
                VStack(alignment: .leading, spacing: Spacing.betweenMessages) {
                    ForEach(Array(recap.people.enumerated()), id: \.offset) { _, person in
                        PersonPart(person: person, room: room)
                    }
                }
                .padding(.top, 10)
                .padding(.horizontal, Spacing.screenEdge)
                .padding(.bottom, 32)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .ignoresSafeArea(edges: .top)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > 150
        } action: { _, scrolled in
            isScrolled = scrolled
        }
        .overlay(alignment: .top) {
            if isScrolled {
                ThinHeader(title: RecapWords.recapTitle, onBack: onBack)
            }
        }
        .background(Color.page)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { clockSpace = $0 }
    }
}

/// `blueHeader` with a torn edge: back arrow and "Meeting recap", then "Chapter" and the big
/// chapter number, then the date, the length and how many friends.
private struct RecapHeader: View {
    let recap: MeetingRecap
    let clockSpace: CGFloat
    let onBack: () -> Void

    @ScaledMetric(relativeTo: .title) private var arrowSize: CGFloat = 22

    /// A picture, not text: it stays 140 pt, like the reader's big chapter number.
    private static let numberFont = Font.custom(FontName.anek, fixedSize: 140).weight(.heavy)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: arrowSize, weight: .bold))
                        .frame(minWidth: Spacing.minTouch, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Back")
                Text(RecapWords.recapTitle)
                    .textStyle(.screenTitle)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityLabel("\(RecapWords.recapTitle). This meeting was on Chapter \(recap.chapter).")
                Spacer(minLength: 0)
            }
            .padding(.leading, 8)
            .frame(minHeight: Size.thinHeader)

            HStack(alignment: .lastTextBaseline, spacing: 10) {
                Text("Chapter")
                    .textStyle(.memberName)
                Text(recap.chapter, format: .number.grouping(.never))
                    .font(Self.numberFont)
                    .tracking(-5)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .shadow(color: .paperShadow, radius: 0, x: 4, y: 5)
            }
            .padding(.horizontal, Spacing.screenEdge)
            .padding(.top, -24)
            .accessibilityHidden(true)

            Text("\(RecapWords.date(recap.createdAt)). \(RecapWords.details(recap)).")
                .textStyle(.hint)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, -14)
                .padding(.horizontal, Spacing.screenEdge)
        }
        .foregroundStyle(Color.onColor)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, clockSpace)
        .padding(.bottom, 16 + TornEdge.depth)
        .background {
            TornEdge(side: .bottom)
                .fill(Color.blueHeader)
                .compositingGroup()
                .shadow(color: .paperShadow, radius: 0, x: 0, y: Size.shadowOffset)
                // Pulled up past the top, so it is still blue when the page bounces.
                .padding(.top, -300)
        }
    }
}

/// "Summary" and "Who said what", as section names.
private struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .textStyle(.mainButton)
            .foregroundStyle(Color.ink)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, Spacing.screenEdge)
    }
}

/// One person: their tile and name, like a friend's message in the club chat, then their points.
private struct PersonPart: View {
    let person: RecapPerson
    let room: ClubRoom

    var body: some View {
        let who = RecapPeople.tile(for: person.name, in: room)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                PersonTile(kind: who.tile, size: 30)
                Text(who.title)
                    .textStyle(.label)
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
            }
            Text(person.points.joined(separator: " "))
                .textStyle(.answer)
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
