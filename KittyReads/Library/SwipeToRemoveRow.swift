import SwiftUI
import UIKit

/// How far a book row has moved. 0 is closed; the row never moves past "Remove".
nonisolated enum RowSwipe {
    static let openOffset: CGFloat = -84
    static let buttonWidth: CGFloat = 96

    /// Where the row is while the finger is down. `drag` is how far the finger moved sideways.
    /// A long swipe stops here too: it only shows "Remove", it never removes.
    static func offset(isOpen: Bool, drag: CGFloat) -> CGFloat {
        min(0, max(openOffset, (isOpen ? openOffset : 0) + drag))
    }

    /// Whether the row stays open once the finger lifts: past half way.
    static func staysOpen(isOpen: Bool, drag: CGFloat) -> Bool {
        offset(isOpen: isOpen, drag: drag) < openOffset / 2
    }
}

/// A book row that swipes left to show "Remove" (DESIGN.md, Library, "Remove a book").
struct SwipeToRemoveRow<Content: View>: View {
    let isOpen: Bool
    /// The reader swiped the row open or closed.
    let onSwipe: (_ opens: Bool) -> Void
    /// "Remove" asks first.
    let onRemove: () -> Void
    let bookTitle: String
    @ViewBuilder let content: Content

    /// How far the finger has moved sideways in this swipe.
    @State private var drag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let offset = RowSwipe.offset(isOpen: isOpen, drag: drag)
        // 0 closed, 1 open. "Remove" slides in from the edge as the row moves.
        let shown = offset / RowSwipe.openOffset
        content
            .offset(x: offset)
            .overlay(alignment: .topTrailing) {
                if shown > 0 {
                    RemoveButton(bookTitle: bookTitle, action: onRemove)
                        // Past this size the word doesn't fit. It is set out here so the icon
                        // stops growing too.
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .offset(x: RowSwipe.buttonWidth * (1 - shown))
                        // The row has room at its sides; the button touches the screen's edge.
                        .padding(.trailing, -Spacing.screenEdge)
                }
            }
            .gesture(SidewaysPan(onMove: { drag = $0 }, onEnd: end))
            .motion(Motion.bookRow, value: isOpen)
    }

    /// The row slides into place.
    private func end(at moved: CGFloat) {
        let opens = RowSwipe.staysOpen(isOpen: isOpen, drag: moved)
        withMotion(Motion.bookRow, reduceMotion: reduceMotion) {
            drag = 0
            onSwipe(opens)
        }
    }
}

/// A normal button, 96 × 96 pt, cut like a strip from the right.
private struct RemoveButton: View {
    let bookTitle: String
    let action: () -> Void

    @ScaledMetric(relativeTo: .title3) private var iconSize: CGFloat = 22

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: "trash.fill")
                    .font(.system(size: iconSize, weight: .bold))
                Text("Remove")
                    .textStyle(.button)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .foregroundStyle(Color.onColor)
            .padding(.horizontal, 6)
            .frame(width: RowSwipe.buttonWidth)
            .frame(minHeight: RowSwipe.buttonWidth)
            .background(PaperShape(.stripFromRight).fill(Color.blueButton))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // A long press shows it big.
        .accessibilityShowsLargeContentViewer { Label("Remove", systemImage: "trash.fill") }
        .accessibilityLabel("Remove \(bookTitle)")
    }
}

/// A sideways drag that never takes over scrolling up and down:
/// it starts only when the finger moves more sideways than up.
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    /// How far the finger has moved sideways.
    let onMove: (CGFloat) -> Void
    /// Where it ended, with its speed counted in.
    let onEnd: (CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let moved = pan.translation(in: pan.view).x
        switch pan.state {
        case .changed: onMove(moved)
        case .ended: onEnd(moved + pan.velocity(in: pan.view).x * 0.1)
        case .cancelled, .failed: onEnd(0)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y)
        }
    }
}
