import SwiftUI

/// One 14 pt bar for the whole book. Used in the reader and on Home.
struct PaperProgressBar: View {
    /// 0 to 1.
    let value: Double
    var accessibilityText: String?

    @ScaledMetric(relativeTo: .body) private var height: CGFloat = Size.progressBar

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                PaperShape(.bar).fill(Color.track)
                PaperShape(.bar)
                    .fill(Color.blueSmall)
                    .frame(width: proxy.size.width * min(max(value, 0), 1))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(accessibilityText ?? "Progress")
        .accessibilityValue(Text(min(max(value, 0), 1), format: .percent.precision(.fractionLength(0))))
    }
}

/// A `track` paper bar that stands in for text while it loads. No spinners.
/// Also used for hidden chapter names.
struct PaperPlaceholder: View {
    var widthFraction: CGFloat = 1
    var height: CGFloat = 16

    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    var body: some View {
        GeometryReader { proxy in
            PaperShape(.bar)
                .fill(Color.track)
                .frame(width: proxy.size.width * widthFraction)
        }
        .frame(height: height * scale)
        .accessibilityHidden(true)
    }
}
