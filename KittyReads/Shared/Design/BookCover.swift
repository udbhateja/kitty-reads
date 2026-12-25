import SwiftUI

/// Book cover, 64 × 96 pt, cut paper with a paper shadow (DESIGN.md, section 5).
/// While the picture loads it shows a `track` piece. With no picture it shows the paper cover.
/// Hidden from VoiceOver, because the title is next to it.
struct BookCover: View {
    let id: Int
    let title: String
    var pictureURL: URL?

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        AsyncImage(url: pictureURL) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFill()
            case .empty where pictureURL != nil:
                Color.track
            default:
                PaperCover(id: id, title: title)
            }
        }
        .frame(width: Size.coverWidth, height: Size.coverHeight)
        .clipShape(PaperShape(.cover))
        // One layer, so the edge goes only around the outside, not around each paper layer.
        .compositingGroup()
        .dimmedInDark()
        .pictureEdge(colorScheme == .dark ? 1 : 0)
        .paperShadow()
        .accessibilityHidden(true)
    }
}

/// For a book with no cover picture: paper layers on one of the three
/// "No scene" color pairs, and the title's first letter on top.
/// The same ID always gives the same colors.
struct PaperCover: View {
    let id: Int
    let title: String

    /// Shadow of the hills and the letter, like the big chapter number.
    private static let shadow = SceneColor.navy.opacity(0.26)
    // A picture with a fixed size, so the letter doesn't grow with the text setting.
    private static let letterFont = Font.custom(FontName.anek, fixedSize: 56).weight(.heavy)

    var body: some View {
        let pair = ScenePair.plain(for: id)
        ZStack(alignment: .topLeading) {
            pair.sky
            hill(.back, color: SceneColor.orange)
            hill(.front, color: SceneColor.white)
            letterText(Self.shadow).offset(x: 2, y: 2.5)
            letterText(pair.number)
        }
        .frame(width: Size.coverWidth, height: Size.coverHeight)
    }

    private func letterText(_ color: Color) -> some View {
        Text(Self.letter(for: title))
            .font(Self.letterFont)
            .foregroundStyle(color)
            .padding(.leading, 6)
            .padding(.top, 4)
    }

    private func hill(_ shape: HillShape, color: Color) -> some View {
        ZStack {
            shape.fill(Self.shadow).offset(x: 2, y: 2.5)
            shape.fill(color)
        }
    }

    /// First letter of the title, skipping "The", "A" and "An" at the start.
    static func letter(for title: String) -> String {
        var words = title.split(separator: " ")
        if words.count > 1, let first = words.first,
           ["the", "a", "an"].contains(first.lowercased()) {
            words.removeFirst()
        }
        let rest = words.joined(separator: " ")
        guard let character = rest.first(where: { $0.isLetter || $0.isNumber }) else { return "?" }
        return String(character).uppercased()
    }
}

/// A hill from the drawing, made for a 64 × 96 cover and stretched to fit.
nonisolated private struct HillShape: Shape {
    let points: [CGPoint]

    static let back = HillShape(points: [(18, 97), (28, 84), (38, 79), (48, 68), (56, 65), (65, 60), (65, 97)])
    static let front = HillShape(points: [(36, 97), (44, 88), (52, 84), (59, 77), (65, 75), (65, 97)])

    init(points: [(CGFloat, CGFloat)]) {
        self.points = points.map { CGPoint(x: $0.0, y: $0.1) }
    }

    func path(in rect: CGRect) -> Path {
        let scaleX = rect.width / 64
        let scaleY = rect.height / 96
        return Path { path in
            path.addLines(points.map { CGPoint(x: rect.minX + $0.x * scaleX, y: rect.minY + $0.y * scaleY) })
            path.closeSubpath()
        }
    }
}

#Preview {
    HStack(spacing: 16) {
        BookCover(id: 2852, title: "The Hound of the Baskervilles",
                  pictureURL: URL(string: "https://www.gutenberg.org/cache/epub/2852/pg2852.cover.medium.jpg"))
        BookCover(id: 139, title: "The Lost World")
        BookCover(id: 140, title: "A Study in Scarlet")
        BookCover(id: 141, title: "Emma")
    }
    .padding()
    .background(Color.page)
}
