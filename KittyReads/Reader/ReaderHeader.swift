import SwiftUI

// The reader's header (DESIGN.md, Reader): big at the start of a chapter,
// thin as soon as you scroll, with no animation.
//
// How it works: the book is a web view inside Readium, so the big header can't
// be part of the page. It floats over the page instead. The page gets room for it
// at the top of each chapter's first file, and the big header moves up with the
// page as you scroll, like the drawing, so there is no gap and no jump. The thin
// bar stays at the top and shows as soon as the page has moved.

/// How far the page on screen has scrolled. `EPUBReader` writes it; only the header reads it,
/// so scrolling redraws the header and nothing else.
@MainActor
@Observable
final class ReaderScroll {
    /// Points the page has moved up from the top of its file. 0 at the top, below 0 when pulled down.
    var scrolled: CGFloat = 0
    /// The file on screen starts a chapter, so the big header shows at its top.
    var atChapterStart = false
    /// The first page is on screen. Until then "Opening your book" covers it.
    var pageShown = false
    /// Points of empty room showing under the end of the page's text. 0 until the end shows.
    var endRoom: CGFloat = 0
}

/// Which header shows, from how far the page has scrolled. No views here, so it can be tested.
nonisolated struct HeaderPosition: Equatable, Sendable {
    /// Points scrolled past the top of the file.
    let scrolled: CGFloat
    /// The file on screen starts a chapter.
    let atChapterStart: Bool

    /// The page counts as scrolled after this many points, so a small bounce
    /// at the top doesn't switch the header.
    static let thinAfter: CGFloat = 10

    /// The thin bar shows as soon as you scroll, and everywhere but the top of a chapter.
    var isThin: Bool { !atChapterStart || scrolled > Self.thinAfter }

    /// How far the big header has moved up with the page.
    /// Pulling down at the top doesn't move it down.
    var bigHeaderShift: CGFloat { atChapterStart ? max(0, scrolled) : 0 }
}

/// Room the page leaves at the top, under the header.
nonisolated struct ReaderInsets: Equatable, Sendable {
    /// At the top of a chapter's first file: room for the big header.
    var chapterStart: CGFloat
    /// Any other file: a small gap under the thin bar.
    var other: CGFloat
    /// Under a chapter's last file: room for "Next chapter".
    var chapterEnd: CGFloat = 0

    static let gapUnderPage: CGFloat = 16

    static let gapUnderHeader: CGFloat = 14
}

/// The header over the page, once the book shows.
struct ChapterHeader: View {
    let book: ReaderBook
    let bookScene: BookScene
    let chapter: BookChapters.Chapter
    let scroll: ReaderScroll
    let onBack: () -> Void
    let onTextSize: () -> Void
    let textSize: BookTextSize
    /// The big header's height from the top of the safe area, with its torn edge.
    let onBigHeight: (CGFloat) -> Void
    /// The thin bar's height below the safe area, without its torn edge.
    let onThinHeight: (CGFloat) -> Void

    /// The row over the scene. It grows with the text size, and the scene grows with it.
    @State private var topRowHeight: CGFloat = Size.thinHeader

    var body: some View {
        let position = HeaderPosition(scrolled: scroll.scrolled, atChapterStart: scroll.atChapterStart)
        let scene = ChapterScene(chapter: chapter.number, book: bookScene)
        ZStack(alignment: .top) {
            BigChapterHeader(book: book, chapter: chapter, scene: scene, topRowHeight: topRowHeight)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onBigHeight($0) }
                .offset(y: -position.bigHeaderShift)
                .opacity(scroll.atChapterStart ? 1 : 0)
                .accessibilityHidden(position.isThin)
                // The page scrolls under it, so a drag here still scrolls the page.
                .allowsHitTesting(false)

            TopRow(
                book: book,
                chapter: chapter,
                scene: scene,
                isThin: position.isThin,
                textSize: textSize,
                onBack: onBack,
                onTextSize: onTextSize,
                onThinHeight: onThinHeight,
                onTopRowHeight: { topRowHeight = $0 }
            )
        }
    }
}

/// The row that stays at the top. Over the scene at the start of a chapter
/// (back arrow, book name, "Aa"); the thin `blueHeader` bar everywhere else
/// (back arrow, number, title, "Aa").
private struct TopRow: View {
    let book: ReaderBook
    let chapter: BookChapters.Chapter
    let scene: ChapterScene
    let isThin: Bool
    let textSize: BookTextSize
    let onBack: () -> Void
    let onTextSize: () -> Void
    let onThinHeight: (CGFloat) -> Void
    let onTopRowHeight: (CGFloat) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Both rows are always laid out, so the thin bar's height is known
            // before it shows. Only one can be seen and tapped.
            thinBar
                .opacity(isThin ? 1 : 0)
                .accessibilityHidden(!isThin)
                .allowsHitTesting(isThin)
            overScene
                .opacity(isThin ? 0 : 1)
                .accessibilityHidden(isThin)
                .allowsHitTesting(!isThin)
        }
    }

    private var thinBar: some View {
        HeaderRow(color: .onColor, onBack: onBack, textSize: textSize, onTextSize: onTextSize) {
            HStack(spacing: 8) {
                Text(chapter.number, format: .number)
                    .textStyle(.memberName)
                    .accessibilityHidden(true)
                Text(title)
                    .textStyle(.label)
                    .lineLimit(2)
                    .truncationMode(.tail)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(chapterLabel)
            .accessibilityAddTraits(.isHeader)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onThinHeight($0) }
        .padding(.bottom, TornEdge.depth)
        .background {
            TornEdge(side: .bottom)
                .fill(Color.blueHeader)
                .compositingGroup()
                .shadow(color: .paperShadow, radius: 0, x: 0, y: Size.shadowOffset)
                .ignoresSafeArea(edges: .top)
        }
    }

    private var overScene: some View {
        // With very large text the words don't fit beside the arrow and "Aa",
        // so they go under them, in full.
        HeaderRow(
            color: scene.topInk,
            onBack: onBack,
            textSize: textSize,
            onTextSize: onTextSize,
            middleBelow: dynamicTypeSize.isAccessibilitySize
        ) {
            // "No chapter name: book name on the band, author in the top row."
            Text(chapter.name.isEmpty ? (book.author ?? "") : book.title)
                .textStyle(.label)
                .fixedSize(horizontal: false, vertical: true)
                .allowsHitTesting(false)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onTopRowHeight($0) }
    }

    private var title: String { chapter.name.isEmpty ? book.title : chapter.name }

    private var chapterLabel: String {
        chapter.name.isEmpty ? "Chapter \(chapter.number)" : "Chapter \(chapter.number), \(chapter.name)"
    }
}

/// Back arrow, something in the middle, and the "Aa" box. 54 pt high at least.
/// With `middleBelow` the middle gets its own line under the other two.
private struct HeaderRow<Middle: View>: View {
    let color: Color
    let onBack: () -> Void
    var textSize: BookTextSize?
    var onTextSize: (() -> Void)?
    var middleBelow = false
    @ViewBuilder let middle: Middle

    @ScaledMetric(relativeTo: .title) private var arrowSize: CGFloat = 22

    var body: some View {
        Group {
            if middleBelow {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        back
                        Spacer()
                        textSizeBox
                    }
                    middle
                        .padding(.leading, Spacing.screenEdge - 8)
                        .padding(.bottom, 4)
                }
            } else {
                HStack(spacing: 4) {
                    back
                    middle
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, 12)
                    textSizeBox
                }
            }
        }
        .foregroundStyle(color)
        .padding(.leading, 8)
        .padding(.trailing, 16)
        .frame(minHeight: Size.thinHeader)
    }

    private var back: some View {
        Button(action: onBack) {
            Image(systemName: "chevron.left")
                .font(.system(size: arrowSize, weight: .bold))
                .frame(minWidth: Spacing.minTouch, minHeight: 48)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Back")
    }

    @ViewBuilder private var textSizeBox: some View {
        if let textSize, let onTextSize {
            TextSizeBox(size: textSize, action: onTextSize)
        }
    }
}

/// The "Aa" box: `onColor` paper with `onYellow` letters. Each tap picks the next
/// book text size: 18, 21, 24, then 18 again.
struct TextSizeBox: View {
    let size: BookTextSize
    let action: () -> Void

    @ScaledMetric(relativeTo: .title3) private var side: CGFloat = 48

    var body: some View {
        Button(action: action) {
            Text("Aa")
                .textStyle(.myQuestion)
                .foregroundStyle(Color.onYellow)
                .frame(minWidth: side, minHeight: side)
                .background(PaperShape(.button).fill(Color.onColor))
                .contentShape(PaperShape(.button))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Change text size")
        .accessibilityValue("\(Int(size.rawValue)) points")
    }
}

/// The big header: the scene with the big chapter number, then the title on a
/// `blueHeader` band with a torn edge. The top row sits over it, so the scene
/// leaves room for it.
private struct BigChapterHeader: View {
    let book: ReaderBook
    let chapter: BookChapters.Chapter
    let scene: ChapterScene
    /// The row over the scene, below the safe area.
    let topRowHeight: CGFloat

    /// The scene below the safe area, as drawn (200 pt with a 46 pt status bar).
    private static let sceneHeight: CGFloat = 154
    /// With large text the row over the scene grows. The scene grows by as much,
    /// so the row never covers the big number.
    private var height: CGFloat { Self.sceneHeight + max(0, topRowHeight - Size.thinHeader) }
    /// The band starts this much above the scene's bottom, over the number's foot.
    private static let bandOverlap: CGFloat = 10

    var body: some View {
        VStack(spacing: -Self.bandOverlap) {
            Color.clear
                .frame(height: height)
                .background(alignment: .bottom) { sceneArt }
                .overlay(alignment: .bottomLeading) { BigNumber(number: chapter.number, color: scene.number) }

            band
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chapter.name.isEmpty
            ? "Chapter \(chapter.number), \(book.title)"
            : "Chapter \(chapter.number), \(chapter.name)")
        .accessibilityAddTraits(.isHeader)
    }

    /// Sky behind everything, up under the status bar, and the picture at the bottom.
    private var sceneArt: some View {
        ZStack(alignment: .bottom) {
            scene.sky
            Image(scene.picture)
                .resizable()
                .aspectRatio(390.0 / 200.0, contentMode: .fit)
        }
        .ignoresSafeArea(edges: .top)
    }

    /// The title, in full. Long titles get a smaller size (DESIGN.md, Growing text).
    private var band: some View {
        let title = chapter.name.isEmpty ? book.title : chapter.name
        return Text(title)
            .textStyle(.chapterTitle(for: title))
            .foregroundStyle(Color.onColor)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .padding(.top, 14)
            .padding(.bottom, 12)
            .padding(.horizontal, Spacing.screenEdge)
            .padding(.bottom, TornEdge.depth)
            .background {
                TornEdge(side: .bottom)
                    .fill(Color.blueHeader)
                    .overlay(alignment: .top) {
                        // The band's top is torn too, into the scene.
                        TornEdge(side: .top)
                            .fill(Color.blueHeader)
                            .frame(height: TornEdge.depth)
                            .offset(y: 1 - TornEdge.depth)
                    }
                    .compositingGroup()
                    .shadow(color: .paperShadow, radius: 0, x: 0, y: Size.shadowOffset)
            }
    }
}

/// The 140 pt chapter number with its paper shadow. A picture: it doesn't grow
/// with the text size, and VoiceOver skips it.
private struct BigNumber: View {
    let number: Int
    let color: Color

    private static let font = Font.custom(FontName.anek, fixedSize: 140).weight(.heavy)
    private static let shadow = SceneColor.navy.opacity(0.28)

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            digits.foregroundStyle(Self.shadow).offset(x: 4, y: 5)
            digits.foregroundStyle(color)
        }
        .padding(.leading, 22)
        .alignmentGuide(.bottom) { $0[.lastTextBaseline] }
        .accessibilityHidden(true)
    }

    private var digits: some View {
        Text(number, format: .number.grouping(.never))
            .font(Self.font)
            .tracking(-5)
            .fixedSize()
    }
}

/// The picture and colors behind the big chapter number.
///
/// The app doesn't know a book's type yet, so every book uses "No scene":
/// plain paper layers on the three color pairs, by turn.
struct ChapterScene {
    let sky: Color
    let number: Color
    /// The back arrow and the top row's words over the sky.
    let topInk: Color
    let picture: ImageResource

    init(chapter: Int, book: BookScene) {
        let pair: ScenePair
        switch book {
        case .mystery:
            pair = .mystery
            picture = .sceneMystery
        case .loveStory:
            pair = .loveStory
            picture = .sceneLoveStory
        case .plain:
            // "No scene" pairs by turn, one per chapter.
            let pairs = ScenePair.plain
            pair = pairs[(max(chapter, 1) - 1) % pairs.count]
            picture = .scenePlain
        }
        sky = pair.sky
        number = pair.number
        // As drawn: white words on navy and pink, navy on yellow and pale blue.
        topInk = pair.sky == SceneColor.navy || pair.sky == SceneColor.pink ? SceneColor.white : SceneColor.navy
    }
}

/// The thin bar for "Opening your book" and "This book didn't open":
/// back arrow, the book's name in `label`, and the "Aa" box while it opens.
struct BookNameHeader: View {
    let title: String
    var textSize: BookTextSize?
    var onTextSize: (() -> Void)?
    let onBack: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HeaderRow(
            color: .onColor,
            onBack: onBack,
            textSize: textSize,
            onTextSize: onTextSize,
            middleBelow: dynamicTypeSize.isAccessibilitySize
        ) {
            Text(title)
                .textStyle(.label)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.bottom, TornEdge.depth)
        .background {
            TornEdge(side: .bottom)
                .fill(Color.blueHeader)
                .compositingGroup()
                .shadow(color: .paperShadow, radius: 0, x: 0, y: Size.shadowOffset)
                .ignoresSafeArea(edges: .top)
        }
    }
}
