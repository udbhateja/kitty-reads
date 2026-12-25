import SwiftUI

/// "Ask" with the member's picture, in the reader's bottom row (DESIGN.md, Reader, Bottom row).
/// A normal paper button. It opens the AI member chat.
struct AskMemberButton: View {
    let member: AIMember
    let action: () -> Void

    @ScaledMetric(relativeTo: .title3) private var pictureSize: CGFloat = 38

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                MemberPicture(member: member, size: pictureSize, edge: 1.5)
                Text("Ask")
                    .textStyle(.myQuestion)
            }
            .foregroundStyle(Color.onColor)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(minWidth: 124, minHeight: 56)
            .background(PaperShape(.button).fill(Color.blueButton))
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
