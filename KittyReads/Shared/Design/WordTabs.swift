import SwiftUI

/// Tabs with words only (DESIGN.md, section 5, "Word tabs"): 54 pt high, equal width,
/// a thin `line` between tabs. The selected one is `blueHeader` with a small `page`
/// triangle at the bottom. Used for "Start a club" and "Join with a code",
/// and for "Chat" and "Members".
///
///   WordTabs(tabs: [.init(.chat, "Chat"), .init(.members, "Members")], selected: $tab)
struct WordTabs<ID: Hashable>: View {
    struct Tab {
        let id: ID
        let title: String

        init(_ id: ID, _ title: String) {
            self.id = id
            self.title = title
        }
    }

    let tabs: [Tab]
    @Binding var selected: ID

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(tabs.enumerated()), id: \.offset) { index, tab in
                WordTab(title: tab.title, isSelected: tab.id == selected, hasRule: index > 0) {
                    selected = tab.id
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }
}

private struct WordTab: View {
    let title: String
    let isSelected: Bool
    /// Every tab after the first has a thin line on its left.
    let hasRule: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .textStyle(Self.titleStyle)
                // Past this size a single word such as "Members" would break in two.
                // A long press shows the word big (large content viewer).
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(isSelected ? Color.onColor : Color.ink)
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .padding(.bottom, 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(minHeight: Size.memberTab)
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
        .accessibilityShowsLargeContentViewer()
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private static let titleStyle = TextStyle(fontName: FontName.anek, weight: .bold, size: 16, lineHeight: 20, growsWith: .callout)
}

#Preview {
    @Previewable @State var tab = 0
    VStack(spacing: 0) {
        WordTabs(tabs: [.init(0, "Start a club"), .init(1, "Join with a code")], selected: $tab)
        Spacer()
    }
    .background(Color.page)
}
