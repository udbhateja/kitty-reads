import OSLog
import ReadiumNavigator
import ReadiumShared
import SwiftUI

/// Readium's EPUB view, in the app's look: `bookText` in Atkinson Hyperlegible Next,
/// `ink` on `page`, scrolling. Text grows with the iPhone's text size.
///
/// Tells `onMove` about every new place, after each page turn or scroll.
struct EPUBReader: UIViewControllerRepresentable {
    let publication: Publication
    /// Where to open. nil opens at the beginning.
    let start: ReadingPlace?
    let onMove: (ReadingPlace) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func makeCoordinator() -> Coordinator {
        Coordinator(onMove: onMove)
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let look = BookLook(colorScheme: colorScheme, dynamicTypeSize: dynamicTypeSize)
        do {
            let navigator = try EPUBNavigatorViewController(
                publication: publication,
                initialLocation: start?.readiumLocator,
                config: EPUBNavigatorViewController.Configuration(
                    preferences: look.preferences,
                    fontFamilyDeclarations: BookLook.fontDeclarations,
                    readiumCSSRSProperties: CSSRSProperties(pageGutter: CSSPxLength(Spacing.screenEdge))
                )
            )
            navigator.delegate = context.coordinator
            context.coordinator.look = look
            return navigator
        } catch {
            // ReadiumBookOpener turns away protected books, so this shouldn't happen.
            // The page stays empty rather than crash.
            return UIViewController()
        }
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        context.coordinator.onMove = onMove
        // Light or dark mode, or the iPhone's text size, changed.
        let look = BookLook(colorScheme: colorScheme, dynamicTypeSize: dynamicTypeSize)
        guard look != context.coordinator.look,
              let navigator = controller as? EPUBNavigatorViewController
        else { return }
        context.coordinator.look = look
        navigator.submitPreferences(look.preferences)
    }

    final class Coordinator: EPUBNavigatorDelegate {
        var onMove: (ReadingPlace) -> Void
        var look: BookLook?

        init(onMove: @escaping (ReadingPlace) -> Void) {
            self.onMove = onMove
        }

        func navigator(_ navigator: any Navigator, locationDidChange locator: Locator) {
            guard let place = ReadingPlace(locator) else { return }
            onMove(place)
        }

        /// The header sits above the page, so only a small gap at the top.
        /// At the bottom, room for the home bar.
        func navigatorContentInset(_ navigator: any VisualNavigator) -> UIEdgeInsets? {
            let bottom = navigator.view.window?.safeAreaInsets.bottom ?? 0
            return UIEdgeInsets(top: TornEdge.depth + 14, left: 0, bottom: bottom + 16, right: 0)
        }

        /// Readium's errors here are about copying protected text. Our books are never protected.
        func navigator(_ navigator: any Navigator, presentError error: NavigatorError) {}
    }
}

/// The book's look for one color scheme and text size (DESIGN.md, `bookText`).
struct BookLook: Equatable {
    let isDark: Bool
    /// The iPhone's text size, as a factor of the normal size.
    let textScale: Double

    init(colorScheme: ColorScheme, dynamicTypeSize: DynamicTypeSize) {
        isDark = colorScheme == .dark
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(dynamicTypeSize))
        let size = BookTextSize.normal.rawValue
        textScale = UIFontMetrics(forTextStyle: .body).scaledValue(for: size, compatibleWith: traits) / size
    }

    static let fontFamily = FontFamily(rawValue: "Atkinson Hyperlegible Next")

    /// Readium's 100% is 16 pt. `bookText` is 18 pt.
    static let normalFontSize = Double(BookTextSize.normal.rawValue) / 16

    var preferences: EPUBPreferences {
        let style = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        return EPUBPreferences(
            backgroundColor: ReadiumNavigator.Color(uiColor: UIColor(resource: .page).resolvedColor(with: style)),
            fontFamily: Self.fontFamily,
            fontSize: Self.normalFontSize * textScale,
            hyphens: false,
            lineHeight: 1.5,
            paragraphSpacing: Double(Spacing.betweenParagraphs) / Double(BookTextSize.normal.rawValue),
            publisherStyles: false,
            scroll: true,
            textAlign: .start,
            textColor: ReadiumNavigator.Color(uiColor: UIColor(resource: .ink).resolvedColor(with: style)),
            theme: isDark ? .dark : .light
        )
    }

    /// Atkinson Hyperlegible Next from the app, for Readium's pages.
    /// Empty if the font can't be found: the book then shows in the default font.
    static let fontDeclarations: [AnyHTMLFontFamilyDeclaration] = {
        guard let file = fontFileForReadium() else { return [] }
        return [
            CSSFontFamilyDeclaration(
                fontFamily: fontFamily,
                fontFaces: [CSSFontFace(file: file, style: .normal, weight: .variable(200...800))]
            ).eraseToAnyHTMLFontFamilyDeclaration(),
        ]
    }()

    /// Readium crashes on a font file with "[" in its name, like Google's
    /// "AtkinsonHyperlegibleNext[wght].ttf". So Readium gets a copy with a plain name.
    private static func fontFileForReadium() -> FileURL? {
        guard let font = Bundle.main.url(forResource: "AtkinsonHyperlegibleNext[wght]", withExtension: "ttf") else {
            return nil
        }
        let copy = URL.cachesDirectory.appending(path: "ReaderFonts/AtkinsonHyperlegibleNext.ttf", directoryHint: .notDirectory)
        let files = FileManager.default
        if !files.fileExists(atPath: copy.path(percentEncoded: false)) {
            do {
                try files.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
                try files.copyItem(at: font, to: copy)
            } catch {
                log.error("Book font not copied, the default font is used: \(error)")
                return nil
            }
        }
        return FileURL(url: copy)
    }

    private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Reader")
}
