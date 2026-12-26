import SwiftUI

// The AI chat's header and member tabs (DESIGN.md, AI chat).
// Always `blueHeader`, always "AI member". While typing it shrinks to one row and the tabs hide.

/// The header: big with the member's picture, or one row while typing.
struct ChatHeader: View {
    let member: AIMember
    /// "AI member. On Chapter 2, like you", for the big header.
    let about: String
    let isThinking: Bool
    /// One row: while typing, and at the accessibility text sizes.
    let isSmall: Bool
    /// One member: no tabs, so the header gets a torn edge. While typing it always has one.
    let hasTornEdge: Bool
    let onBack: () -> Void

    var body: some View {
        Group {
            if isSmall {
                small
            } else {
                big
            }
        }
        .foregroundStyle(Color.onColor)
        .padding(.bottom, hasTornEdge ? TornEdge.depth : 0)
        .background {
            if hasTornEdge {
                TornEdge(side: .bottom)
                    .fill(Color.blueHeader)
                    .compositingGroup()
                    .shadow(color: .paperShadow, radius: 0, x: 0, y: Size.shadowOffset)
                    .ignoresSafeArea(edges: .top)
            } else {
                Color.blueHeader.ignoresSafeArea(edges: .top)
            }
        }
    }

    /// Name and "AI member. On Chapter 2, like you" on the left, the big picture on the right.
    private var big: some View {
        HStack(alignment: .bottom, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(member.name)
                    .textStyle(.memberName)
                Text(about)
                    .textStyle(Self.aboutStyle)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            // Room for the back arrow above the name, at any text size.
            .padding(.top, 50)
            .padding(.leading, Spacing.screenEdge)
            .padding(.bottom, 14)

            Spacer(minLength: 0)

            MemberPicture(member: member, size: Size.bigMemberPicture, edge: 2.5, isThinking: isThinking)
                .padding(.top, 2)
                .padding(.trailing, 18)
                .padding(.bottom, 8)
        }
        .overlay(alignment: .topLeading) {
            BackButton(action: onBack)
                .padding(.top, 2)
                .padding(.leading, 8)
        }
    }

    /// One row: back arrow, small picture, name and "AI member".
    private var small: some View {
        HStack(spacing: 6) {
            BackButton(action: onBack)
            MemberPicture(member: member, size: 42, edge: 1.2, isThinking: isThinking)
            VStack(alignment: .leading, spacing: 0) {
                Text(member.name)
                    .textStyle(Self.smallNameStyle)
                Text("AI member")
                    .textStyle(Self.smallAboutStyle)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .padding(.leading, 8)
        .padding(.trailing, 16)
        .frame(minHeight: 56)
    }

    // Sizes from the drawing. They grow with the text size like the others.
    private static let aboutStyle = TextStyle(fontName: FontName.anek, weight: .medium, size: 16, lineHeight: 20, growsWith: .callout)
    private static let smallNameStyle = TextStyle(fontName: FontName.anek, weight: .heavy, size: 22, lineHeight: 24, growsWith: .title2)
    private static let smallAboutStyle = TextStyle(fontName: FontName.anek, weight: .medium, size: 15, lineHeight: 18, growsWith: .subheadline)
}

private struct BackButton: View {
    let action: () -> Void

    @ScaledMetric(relativeTo: .title) private var arrowSize: CGFloat = 22

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: arrowSize, weight: .bold))
                .frame(minWidth: Spacing.minTouch, minHeight: 48)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Back to the book")
    }
}

/// One tab per member, equal width. Only with two or three members.
struct MemberTabs: View {
    let members: [AIMember]
    let selected: AIMember
    let onSelect: (AIMember) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(members) { member in
                MemberTab(member: member, isSelected: member == selected, hasRule: member != members.first) {
                    onSelect(member)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("AI members")
        // Like the talk bar: past this size the tabs take the chat's room (ticket 10.5).
        // A long press on a tab shows its name big.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

private struct MemberTab: View {
    let member: AIMember
    let isSelected: Bool
    /// Every tab after the first has a thin line on its left.
    let hasRule: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .callout) private var scaledPicture: CGFloat = 30
    /// Grows with the text, but not past 44 pt, so three tabs still fit side by side.
    private var pictureSize: CGFloat { min(scaledPicture, 44) }

    var body: some View {
        Button(action: action) {
            label
                .foregroundStyle(isSelected ? Color.onColor : Color.ink)
                .padding(.horizontal, 4)
                .padding(.vertical, 6)
                .padding(.bottom, 3)
                .frame(maxWidth: .infinity, minHeight: Size.memberTab)
                .background(isSelected ? Color.blueHeader : Color.quiet)
                .overlay(alignment: .leading) {
                    if hasRule {
                        Rectangle().fill(Color.line).frame(width: 1)
                    }
                }
                .overlay(alignment: .bottom) {
                    if isSelected {
                        TabTriangle().fill(Color.page).frame(width: 28, height: 11)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(member.name)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityShowsLargeContentViewer { Text(member.name) }
    }

    /// At the accessibility sizes the picture goes above the name.
    @ViewBuilder
    private var label: some View {
        let picture = MemberPicture(
            member: member,
            size: pictureSize,
            edge: isSelected || colorScheme == .dark ? 1 : nil,
            isThinking: false
        )
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 4) {
                picture
                name
            }
        } else {
            HStack(spacing: 4) {
                picture
                name
            }
        }
    }

    private var name: some View {
        Text(member.name)
            .textStyle(Self.nameStyle)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private static let nameStyle = TextStyle(fontName: FontName.anek, weight: .bold, size: 16, lineHeight: 20, growsWith: .callout)
}

/// The small `page` triangle under the selected tab.
nonisolated struct TabTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * 15 / 28, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

/// A member's picture, with a paper shadow. It tilts left and right while the member thinks,
/// unless Reduce Motion is on.
struct MemberPicture: View {
    let member: AIMember
    let size: CGFloat
    /// The thin `onColor` edge, on blue and dark backgrounds.
    var edge: CGFloat?
    var isThinking = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if isThinking && !reduceMotion {
            picture.phaseAnimator([-7.0, 8.0]) { content, angle in
                content.rotationEffect(.degrees(angle), anchor: UnitPoint(x: 0.5, y: 0.7))
            } animation: { _ in
                .easeInOut(duration: 0.35)
            }
        } else {
            picture
        }
    }

    @ViewBuilder
    private var picture: some View {
        let image = Image(member.picture)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
        Group {
            if let edge {
                image.pictureEdge(edge)
            } else {
                image
            }
        }
        .dimmedInDark()
        .paperShadow(offset: size > 60 ? 4 : 2)
        .accessibilityHidden(true)
    }
}
