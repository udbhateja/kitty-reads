import SwiftUI

// Xcode makes a Swift name for every color in Colors.xcassets, but it drops
// the word "Color" at the end, so `onColor` becomes `on`.
// This keeps the design's name for it.
extension ShapeStyle where Self == Color {
    static var onColor: Color { Color(.on) }
}
