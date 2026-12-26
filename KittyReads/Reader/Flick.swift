import CoreGraphics
import Foundation

/// A quick sideways stroke with one finger. In the reader it turns to the next or the
/// previous file of the book, but only at the end or the top of the page (ticket 3.4),
/// unless that file's chapter is already reached (ticket 3.6).
nonisolated enum Flick: Equatable, Sendable {
    case left, right

    /// The shortest stroke that counts, in points.
    static let minDistance: CGFloat = 50
    /// Slower than this is a drag, such as picking out text.
    static let maxDuration: TimeInterval = 0.5

    /// nil when the stroke is too short, too slow, or more up and down than sideways.
    init?(from start: CGPoint, to end: CGPoint, duration: TimeInterval) {
        let across = end.x - start.x
        let down = end.y - start.y
        guard duration <= Self.maxDuration,
              abs(across) >= Self.minDistance,
              abs(across) > abs(down) * 1.5
        else { return nil }
        self = across < 0 ? .left : .right
    }
}
