import SwiftUI

// Cut paper shapes from DESIGN.md, section 4.
// The uneven look is fixed on purpose. Never make it random,
// or shapes jump when the screen redraws.

/// How far each corner moves in from the frame, in points.
nonisolated struct CornerCuts: Sendable, Equatable {
    var topLeft: CGSize
    var topRight: CGSize
    var bottomRight: CGSize
    var bottomLeft: CGSize

    /// Paper button: Listen, Ask, "Aa". All four corners move 2 to 3 pt.
    static let button = CornerCuts(
        topLeft: CGSize(width: 2, height: 3),
        topRight: CGSize(width: 3, height: 2),
        bottomRight: CGSize(width: 2, height: 3),
        bottomLeft: CGSize(width: 3, height: 2)
    )

    /// Book cover and paper cover.
    static let cover = CornerCuts(
        topLeft: CGSize(width: 3, height: 2),
        topRight: CGSize(width: 2, height: 3),
        bottomRight: CGSize(width: 3, height: 2),
        bottomLeft: CGSize(width: 2, height: 2)
    )

    /// Strip from the left: quotes, notes. Touches the left edge, right side is cut.
    static let stripFromLeft = CornerCuts(
        topLeft: CGSize(width: 0, height: 2),
        topRight: CGSize(width: 0, height: 0),
        bottomRight: CGSize(width: 6, height: 2),
        bottomLeft: CGSize(width: 0, height: 0)
    )

    /// Strip from the right: my messages, suggested questions.
    /// Touches the right edge, left side is cut.
    static let stripFromRight = CornerCuts(
        topLeft: CGSize(width: 0, height: 0),
        topRight: CGSize(width: 0, height: 2),
        bottomRight: CGSize(width: 0, height: 0),
        bottomLeft: CGSize(width: 6, height: 2)
    )

    /// A loading bar, like hidden chapter names.
    static let bar = CornerCuts(
        topLeft: CGSize(width: 0, height: 1),
        topRight: CGSize(width: 2, height: 0),
        bottomRight: CGSize(width: 0, height: 1),
        bottomLeft: CGSize(width: 1, height: 0)
    )
}

/// A rectangle with its corners moved in a little. Straight edges, sharp corners.
nonisolated struct PaperShape: Shape {
    var cuts: CornerCuts

    init(_ cuts: CornerCuts = .button) {
        self.cuts = cuts
    }

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX + cuts.topLeft.width, y: rect.minY + cuts.topLeft.height))
            path.addLine(to: CGPoint(x: rect.maxX - cuts.topRight.width, y: rect.minY + cuts.topRight.height))
            path.addLine(to: CGPoint(x: rect.maxX - cuts.bottomRight.width, y: rect.maxY - cuts.bottomRight.height))
            path.addLine(to: CGPoint(x: rect.minX + cuts.bottomLeft.width, y: rect.maxY - cuts.bottomLeft.height))
            path.closeSubpath()
        }
    }
}

/// A full-width rectangle with one torn edge.
/// `.bottom` for headers, `.top` for bottom bars.
/// The tear uses the last `TornEdge.depth` points of the frame, so add that much padding.
nonisolated struct TornEdge: Shape {
    enum Side: Sendable { case top, bottom }

    /// Deepest point of the tear.
    static let depth: CGFloat = 9

    // Left to right at 0%, 23%, 49%, 77%, 100% of the width: 5, 9, 3, 9, 4 pt down.
    private static let points: [(x: CGFloat, down: CGFloat)] = [
        (0, 5), (0.23, 9), (0.49, 3), (0.77, 9), (1, 4),
    ]

    var side: Side = .bottom

    func path(in rect: CGRect) -> Path {
        let points = Self.points
        let depth = Self.depth
        return Path { path in
            switch side {
            case .bottom:
                path.move(to: CGPoint(x: rect.minX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                for point in points.reversed() {
                    path.addLine(to: CGPoint(x: rect.minX + rect.width * point.x, y: rect.maxY - depth + point.down))
                }
            case .top:
                // Same tear, turned over, so bottom bars don't look copied from headers.
                for (index, point) in points.reversed().enumerated() {
                    let location = CGPoint(x: rect.minX + rect.width * (1 - point.x), y: rect.minY + depth - point.down)
                    if index == 0 { path.move(to: location) } else { path.addLine(to: location) }
                }
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            }
            path.closeSubpath()
        }
    }
}
