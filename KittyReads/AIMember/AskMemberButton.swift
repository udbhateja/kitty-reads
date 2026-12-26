import SwiftUI

/// "Ask" with the member's picture, in the reader's bottom row (DESIGN.md, Reader, Bottom row).
/// A normal paper button. It opens the AI member chat.
/// Turned off, as for a PDF, it is `quiet` with `inkSoft` words, like other turned-off buttons.
struct AskMemberButton: View {
    let member: AIMember
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    @ScaledMetric(relativeTo: .title3) private var pictureSize: CGFloat = 38

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                MemberPicture(member: member, size: pictureSize, edge: 1.5)
                    .opacity(isEnabled ? 1 : 0.5)
                Text("Ask")
                    .textStyle(.myQuestion)
            }
            .foregroundStyle(isEnabled ? Color.onColor : Color.inkSoft)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(minWidth: 124, minHeight: 56)
            .background(PaperShape(.button).fill(isEnabled ? Color.blueButton : Color.quiet))
            .contentShape(PaperShape(.button))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ask \(member.name)")
    }
}

#Preview {
    AskMemberButton(member: .margo) {}
        .padding()
        .background(Color.page)
}
