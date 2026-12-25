import SwiftUI

/// The one way to show a problem (DESIGN.md, section 5).
/// A `quiet` strip from the left: icon, one short sentence, at most one button.
/// Never red or pink, never covers the page.
///
///   NoteStrip(icon: "wifi.slash", text: "No internet. You can still read your book.")
///   NoteStrip(icon: "exclamationmark.triangle.fill", text: "That didn't work.",
///             buttonTitle: "Try again") { await retry() }
struct NoteStrip: View {
    let icon: String
    let text: String
    var buttonTitle: String?
    var action: (@MainActor () async -> Void)?

    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 20
    @State private var isRunning = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: iconSize, weight: .bold))
                .foregroundStyle(Color.ink)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Spacing.insideAnswer) {
                Text(text)
                    .textStyle(.suggestion)
                    .foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)

                if let buttonTitle, let action {
                    Button(buttonTitle) {
                        isRunning = true
                        Task {
                            await action()
                            isRunning = false
                        }
                    }
                    .buttonStyle(.paper(.normal))
                    .paperLoading(isRunning)
                }
            }
            Spacer(minLength: 0)
        }
        .strip(Color.quiet, from: .leading)
        .padding(.trailing, Spacing.screenEdge)
        .accessibilityElement(children: .combine)
    }
}
