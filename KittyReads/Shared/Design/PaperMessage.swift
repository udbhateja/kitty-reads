import SwiftUI

/// A message from the bottom that asks once, built like the skip message (DESIGN.md):
/// a title, a few words, a main button and an outlined one. A tap outside means no.
struct PaperMessage: View {
    let title: String
    let text: String
    let mainButton: String
    let otherButton: String
    let onMain: () -> Void
    let onOther: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            // A tap outside the message means no.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(perform: onOther)
                .accessibilityHidden(true)

            // With very large text, the message scrolls.
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }
            }
            .background {
                TornEdge(side: .top)
                    .fill(Color.quiet)
                    .compositingGroup()
                    .shadow(color: .paperShadow, radius: 0, x: 0, y: -Size.shadowOffset)
                    .padding(.top, -TornEdge.depth)
                    .ignoresSafeArea(edges: .bottom)
            }
            .padding(.top, 80)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { onOther() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .textStyle(.screenTitle)
                .foregroundStyle(Color.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 8)

            Text(text)
                .textStyle(.suggestion)
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 18)

            Button(action: onMain) {
                Text(mainButton).frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(.paper(.main))

            Button(action: onOther) {
                Text(otherButton).frame(maxWidth: .infinity)
            }
            .buttonStyle(.paper(.outlined))
            .padding(.top, 10)
        }
        .padding(.top, 12)
        .padding(.bottom, 30)
        .padding(.horizontal, Spacing.screenEdge)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview {
    PaperMessage(title: "Remove this book?", text: "It comes off this phone.",
                 mainButton: "Remove it", otherButton: "Keep it", onMain: {}, onOther: {})
        .background(Color.page)
}
