import SwiftUI

extension View {
    /// Paper shadow: the same shape again in `paperShadow`, moved 5 pt, no blur.
    /// Only for headers, bottom bars, member pictures, the tea-and-books picture,
    /// book covers and the big chapter number. Not for buttons, strips or messages.
    func paperShadow(offset: CGFloat = Size.shadowOffset) -> some View {
        compositingGroup()
            .shadow(color: .paperShadow, radius: 0, x: offset, y: offset)
    }

    /// Thin `onColor` edge around a picture, so it doesn't disappear on blue,
    /// pink or dark backgrounds. 2.5 pt on the big picture, 1 pt on small ones.
    func pictureEdge(_ width: CGFloat = 1) -> some View {
        self
            .shadow(color: .onColor, radius: 0, x: width, y: 0)
            .shadow(color: .onColor, radius: 0, x: -width, y: 0)
            .shadow(color: .onColor, radius: 0, x: 0, y: width)
            .shadow(color: .onColor, radius: 0, x: 0, y: -width)
    }

    /// Dims member pictures and covers a little in dark mode.
    func dimmedInDark() -> some View {
        modifier(DimmedInDark())
    }

    /// Puts a piece of cut paper behind the view.
    func paperBackground<S: ShapeStyle>(_ style: S, cuts: CornerCuts = .button) -> some View {
        background(PaperShape(cuts).fill(style))
    }

    /// A strip from the left or right edge, with the strip padding from DESIGN.md.
    func strip<S: ShapeStyle>(_ style: S, from edge: HorizontalEdge) -> some View {
        padding(.vertical, Spacing.stripVertical)
            .padding(.horizontal, Spacing.stripHorizontal)
            .background(PaperShape(edge == .leading ? .stripFromLeft : .stripFromRight).fill(style))
    }
}

private struct DimmedInDark: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.colorMultiply(colorScheme == .dark ? Color(white: 0.94) : .white)
    }
}
