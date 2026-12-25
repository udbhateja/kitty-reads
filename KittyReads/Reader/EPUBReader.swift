import OSLog
import ReadiumNavigator
import ReadiumShared
import SwiftUI
import WebKit

/// Readium's EPUB view, in the app's look: `bookText` in Atkinson Hyperlegible Next,
/// `ink` on `page`, scrolling. Text grows with the iPhone's text size, and with "Aa".
///
/// Tells `onMove` about every new place, after each page turn or scroll, and
/// `scroll` about how far the page on screen has scrolled, for the header.
struct EPUBReader: UIViewControllerRepresentable {
    let publication: Publication
    /// Where to open. nil opens at the beginning.
    let start: ReadingPlace?
    /// The files where a chapter starts. They leave room for the big header.
    let chapterStartFiles: Set<String>
    let insets: ReaderInsets
    let textSize: BookTextSize
    /// A chapter picked in the chapter list.
    let jump: ChapterJump?
    let scroll: ReaderScroll
    let onMove: (ReadingPlace) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func makeCoordinator() -> Coordinator {
        Coordinator(
            files: publication.readingOrder.map { ReadiumBookOpener.href($0.url()) },
            chapterStartFiles: chapterStartFiles,
            scroll: scroll,
            onMove: onMove
        )
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let look = BookLook(colorScheme: colorScheme, dynamicTypeSize: dynamicTypeSize, textSize: textSize)
        let coordinator = context.coordinator
        coordinator.insets = insets
        coordinator.lastJump = jump?.serial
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
            navigator.delegate = coordinator
            coordinator.look = look
            coordinator.navigator = navigator
            return navigator
        } catch {
            // ReadiumBookOpener turns away protected books, so this shouldn't happen.
            // The page stays empty rather than crash.
            return UIViewController()
        }
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        let coordinator = context.coordinator
        coordinator.onMove = onMove
        guard let navigator = controller as? EPUBNavigatorViewController else { return }

        if insets != coordinator.insets {
            coordinator.insets = insets
            coordinator.updatePages()
        }

        // A chapter picked in the list.
        if let jump, jump.serial != coordinator.lastJump, navigator.publication.readingOrder.indices.contains(jump.file) {
            coordinator.lastJump = jump.serial
            let link = navigator.publication.readingOrder[jump.file]
            coordinator.watchNewPages()
            Task { @MainActor in _ = await navigator.go(to: link, options: NavigatorGoOptions()) }
        }

        // Light or dark mode, the iPhone's text size, or "Aa" changed.
        let look = BookLook(colorScheme: colorScheme, dynamicTypeSize: dynamicTypeSize, textSize: textSize)
        guard look != coordinator.look else { return }
        coordinator.look = look
        coordinator.watchNewPages()
        navigator.submitPreferences(look.preferences)
    }

    final class Coordinator: EPUBNavigatorDelegate {
        var onMove: (ReadingPlace) -> Void
        var look: BookLook?
        var insets = ReaderInsets(chapterStart: 0, other: ReaderInsets.gapUnderHeader)
        var lastJump: Int?
        weak var navigator: EPUBNavigatorViewController?

        private let pages: PageWatcher

        init(files: [String], chapterStartFiles: Set<String>, scroll: ReaderScroll, onMove: @escaping (ReadingPlace) -> Void) {
            self.onMove = onMove
            pages = PageWatcher(files: files, chapterStartFiles: chapterStartFiles, scroll: scroll)
        }

        /// Gives each page its room at the top, and follows the one on screen.
        func updatePages() {
            pages.root = navigator?.view
            pages.insets = insets
            pages.update()
        }

        /// Readium is about to make new pages: after a jump, a tapped link, or a new text size.
        func watchNewPages() {
            pages.root = navigator?.view
            pages.insets = insets
            pages.watchNewPages()
        }

        func navigator(_ navigator: any Navigator, locationDidChange locator: Locator) {
            guard let place = ReadingPlace(locator) else { return }
            pages.currentFile = place.href
            updatePages()
            pages.pageShown()
            onMove(place)
        }

        /// Room for the big header at the top. `PageWatcher` then gives pages that
        /// don't start a chapter less. The bottom row sits under the page, so only a small gap.
        func navigatorContentInset(_ navigator: any VisualNavigator) -> UIEdgeInsets? {
            UIEdgeInsets(top: insets.chapterStart, left: 0, bottom: 16, right: 0)
        }

        /// A link in the book. Readium jumps to it, unless it goes to a page the
        /// reader leaves out, like the book's own "Contents".
        func navigator(_ navigator: any VisualNavigator, shouldNavigateToLink link: ReadiumShared.Link) -> Bool {
            guard navigator.publication.readingOrder.firstIndexWithHREF(link.url()) != nil else { return false }
            watchNewPages()
            return true
        }

        func navigator(_ navigator: any Navigator, didJumpTo locator: Locator) {
            updatePages()
        }

        /// Readium's errors here are about copying protected text. Our books are never protected.
        func navigator(_ navigator: any Navigator, presentError error: NavigatorError) {}
    }
}

/// Watches Readium's pages: one web view per book file.
///
/// - Gives each page its room at the top: the big header's at the start of a chapter,
///   a small gap anywhere else. Readium sets one inset for every page, so this sets
///   them again, and again whenever Readium changes them.
/// - Tells `ReaderScroll` how far the page on screen has scrolled. That page's web
///   view changes with the file, so it is found again after every move.
/// - Hides Readium's own spinner. DESIGN.md: no spinners; "Opening your book" shows instead.
@MainActor
private final class PageWatcher {
    /// The book's files in reading order, as `ReadiumBookOpener.href` writes them.
    private let files: [String]
    private let chapterStartFiles: Set<String>
    private let scroll: ReaderScroll
    /// The file on screen.
    var currentFile: String?
    /// The navigator's view, with every page under it.
    weak var root: UIView?
    var insets = ReaderInsets(chapterStart: 0, other: ReaderInsets.gapUnderHeader)
    private var newPagesTask: Task<Void, Never>?

    private struct Page {
        weak var scrollView: UIScrollView?
        var top: CGFloat
        var observations: [NSKeyValueObservation]
    }
    private var watched: [ObjectIdentifier: Page] = [:]
    private weak var current: UIScrollView?

    init(files: [String], chapterStartFiles: Set<String>, scroll: ReaderScroll) {
        self.files = files
        self.chapterStartFiles = chapterStartFiles
        self.scroll = scroll
    }

    func update() {
        guard let root else { return }
        watched = watched.filter { $0.value.scrollView != nil }
        current = nil

        for view in root.allSubviews {
            if let spinner = view as? UIActivityIndicatorView {
                spinner.alpha = 0
                continue
            }
            guard let webView = view as? WKWebView else { continue }
            let file = file(of: webView)
            let startsChapter = file.map(chapterStartFiles.contains) ?? false
            let top = startsChapter ? insets.chapterStart : insets.other
            watch(webView.scrollView, top: top)
            if let file, file == currentFile.map(Self.withoutFragment) {
                current = webView.scrollView
                if webView.scrollView.alpha > 0 { showPage() }
                if scroll.atChapterStart != startsChapter { scroll.atChapterStart = startsChapter }
            }
        }
        report()
    }

    /// Readium makes a new page with its spinner before it tells the app anything.
    /// So for a short while, look for new pages often.
    func watchNewPages() {
        newPagesTask?.cancel()
        newPagesTask = Task { [weak self] in
            for _ in 0..<40 {
                self?.update()
                do {
                    try await Task.sleep(for: .milliseconds(50))
                } catch {
                    return // A newer jump took over.
                }
            }
            // Never leave "Opening your book" up, even if the page didn't say it showed.
            self?.showPage()
        }
    }

    /// Readium knows where the reader is. "Opening your book" goes once the page
    /// on screen is drawn: Readium keeps a page see-through until its text is in.
    func pageShown() {
        guard !scroll.pageShown else { return }
        watchNewPages()
    }

    private func showPage() {
        if !scroll.pageShown { scroll.pageShown = true }
    }

    private func watch(_ scrollView: UIScrollView, top: CGFloat) {
        let id = ObjectIdentifier(scrollView)
        if watched[id] == nil {
            let inset = scrollView.observe(\.contentInset) { [weak self] scrollView, _ in
                MainActor.assumeIsolated { self?.insetChanged(scrollView) }
            }
            let offset = scrollView.observe(\.contentOffset) { [weak self] scrollView, _ in
                MainActor.assumeIsolated { self?.offsetChanged(scrollView) }
            }
            watched[id] = Page(scrollView: scrollView, top: top, observations: [inset, offset])
        } else {
            watched[id]?.top = top
        }
        Self.setTop(top, of: scrollView)
    }

    /// Readium set its own inset again: put ours back.
    private func insetChanged(_ scrollView: UIScrollView) {
        guard let page = watched[ObjectIdentifier(scrollView)] else { return }
        Self.setTop(page.top, of: scrollView)
        if scrollView === current { report() }
    }

    private func offsetChanged(_ scrollView: UIScrollView) {
        if scrollView === current { report() }
    }

    private func report() {
        guard let current else { return }
        let scrolled = current.contentOffset.y + current.contentInset.top
        if scroll.scrolled != scrolled { scroll.scrolled = scrolled }
    }

    /// Changes the room at the top. A page that was at its top stays at its top.
    private static func setTop(_ top: CGFloat, of scrollView: UIScrollView) {
        let old = scrollView.contentInset.top
        guard abs(old - top) > 0.5 else { return }
        let wasAtTop = scrollView.contentOffset.y <= -old + 1
        scrollView.contentInset.top = top
        if wasAtTop {
            scrollView.contentOffset.y = -top
        }
    }

    /// The book file a web view shows, from the address Readium loaded in it.
    private func file(of webView: WKWebView) -> String? {
        guard let address = webView.url?.absoluteString else { return nil }
        let page = Self.withoutFragment(address)
        return files.first { page.hasSuffix("/" + $0) }
    }

    private static func withoutFragment(_ href: String) -> String {
        String(href.prefix { $0 != "#" && $0 != "?" })
    }
}

private extension UIView {
    /// Every view under this one.
    var allSubviews: [UIView] {
        subviews.flatMap { [$0] + $0.allSubviews }
    }
}

/// The book's look for one color scheme and text size (DESIGN.md, `bookText`).
struct BookLook: Equatable {
    let isDark: Bool
    /// The iPhone's text size, as a factor of the normal size.
    let textScale: Double
    /// From the "Aa" box: 18, 21 or 24.
    let textSize: BookTextSize

    init(colorScheme: ColorScheme, dynamicTypeSize: DynamicTypeSize, textSize: BookTextSize = .normal) {
        isDark = colorScheme == .dark
        self.textSize = textSize
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(dynamicTypeSize))
        let size = BookTextSize.normal.rawValue
        textScale = UIFontMetrics(forTextStyle: .body).scaledValue(for: size, compatibleWith: traits) / size
    }

    static let fontFamily = FontFamily(rawValue: "Atkinson Hyperlegible Next")

    /// Readium's 100% is 16 pt. `bookText` is 18, 21 or 24 pt, and the iPhone's text size works on top.
    var fontSize: Double { Double(textSize.rawValue) / 16 * textScale }

    var preferences: EPUBPreferences {
        let style = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        return EPUBPreferences(
            backgroundColor: ReadiumNavigator.Color(uiColor: UIColor(resource: .page).resolvedColor(with: style)),
            fontFamily: Self.fontFamily,
            fontSize: fontSize,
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
