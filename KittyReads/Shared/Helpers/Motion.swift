import SwiftUI

// Motion from DESIGN.md, section 6. Short, and only with a reason.
// With Reduce Motion on, things appear at once and stay still.
enum Motion {
    static let askBar = Animation.easeOut(duration: 0.22)
    static let skipMessage = Animation.easeOut(duration: 0.22)
    /// A book row on Home, sliding into place, and "Remove this book?".
    static let bookRow = Animation.easeOut(duration: 0.22)
    static let removeMessage = Animation.easeOut(duration: 0.22)
    static let myMessage = Animation.easeOut(duration: 0.25)
    static let scrollToAnswer = Animation.easeInOut(duration: 0.3)
    /// Member picture tilts while thinking or speaking.
    static let memberTilt = Animation.easeInOut(duration: 0.7).repeatForever(autoreverses: true)
    /// Mic bars go up and down while listening.
    static let micBars = Animation.easeInOut(duration: 0.8).repeatForever(autoreverses: true)
}

extension View {
    /// Like `.animation(_:value:)`, but turns off with Reduce Motion.
    func motion<V: Equatable>(_ animation: Animation, value: V) -> some View {
        modifier(MotionModifier(animation: animation, value: value))
    }
}

private struct MotionModifier<V: Equatable>: ViewModifier {
    let animation: Animation
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

/// Like `withAnimation`, but turns off with Reduce Motion.
/// Pass the value of `@Environment(\.accessibilityReduceMotion)`.
@MainActor
func withMotion<Result>(_ animation: Animation, reduceMotion: Bool, _ body: () throws -> Result) rethrows -> Result {
    try withAnimation(reduceMotion ? nil : animation, body)
}
