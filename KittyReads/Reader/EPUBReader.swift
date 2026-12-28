import OSLog
import ReadiumNavigator
import ReadiumShared
import SwiftUI
import UIKit.UIGestureRecognizerSubclass
import WebKit

/// Readium's EPUB view, in the app's look: `bookText` in Atkinson Hyperlegible Next,
/// `ink` on `page`, scrolling. Text grows with the iPhone's text size, and with "Aa".
///
/// A sideways flick turns to the next file only at the end of a page, and back only at
/// its top. Anywhere else the page nudges and stays (ticket 3.4). Into a chapter already
/// reached, the flick turns from anywhere on the page (ticket 3.6).
///
/// Tells `onMove` about every new place, after each page turn or scroll, `onBottom`
/// about the bottom of the screen, so the quiz knows when a chapter is finished, and
/// `scroll` about how far the page on screen has scrolled, for the header.
/// Tells `selection` what the reader selected, with the iPhone's own text selection.
struct EPUBReader: UIViewControllerRepresentable {
    let publication: Publication
    /// Where to open. nil opens at the beginning.
    let start: ReadingPlace?
    /// The files where a chapter starts. They leave room for the big header.
    let chapterStartFiles: Set<String>
    /// The files where a chapter ends. They leave room for "Next chapter".
    let chapterEndFiles: Set<String>
    let insets: ReaderInsets
    let textSize: BookTextSize
    /// A chapter picked in the chapter list, or a link the reader said yes to.
    let jump: ChapterJump?
    let scroll: ReaderScroll
    let selection: LineSelection
    /// `BookChapters.firstChapterHref`: where a new text size goes when it loses the place.
    var firstChapterHref: String? = nil
    let onMove: (ReadingPlace) -> Void
    /// The last file on screen, and how far into it the bottom of the screen is, from 0 to 1.
    var onBottom: (_ href: String, _ bottom: Double) -> Void = { _, _ in }
    /// Whether a file holds several chapters, so `onRead` should follow the reader in it.
    var followsReading: (_ href: String) -> Bool = { _ in false }
    /// The last paragraph shown whole: its number in the file, and how it and the few
    /// before it start.
    var onRead: (_ href: String, _ paragraph: Int, _ starts: [String]) -> Void = { _, _, _ in }
    /// A tapped link in the book. `ahead` as in `ReaderModel.followsLink`.
    /// Returns true when the page should go there now.
    var onLink: (_ href: String, _ ahead: Int?) -> Bool = { _, _ in true }
    /// Whether a flick may turn to the file `href` from anywhere on the page, not only at
    /// its end or top. `ReaderModel.turnsFreely(to:)` decides.
    var turnsFreely: (_ href: String) -> Bool = { _ in false }
    /// Where the chapters that start in a file begin, as `BookChapters.listedStarts` gives them,
    /// when the page should tell which of them the reader has passed. Empty: nothing to ask.
    var listedStarts: (_ href: String) -> [String] = { _ in [] }
    /// How many of `listedStarts` start above the middle of the screen (ticket 3.7).
    var onPassed: (_ href: String, _ passed: Int) -> Void = { _, _ in }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func makeCoordinator() -> Coordinator {
        Coordinator(
            files: publication.readingOrder.map { ReadiumBookOpener.href($0.url()) },
            chapterStartFiles: chapterStartFiles,
            chapterEndFiles: chapterEndFiles,
            scroll: scroll,
            selection: selection,
            onMove: onMove,
            onBottom: onBottom
        )
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let look = BookLook(colorScheme: colorScheme, dynamicTypeSize: dynamicTypeSize, textSize: textSize)
        let coordinator = context.coordinator
        coordinator.insets = insets
        coordinator.lastJump = jump?.serial
        coordinator.lastClear = selection.clearRequest
        coordinator.followsReading = followsReading
        coordinator.onRead = onRead
        coordinator.onLink = onLink
        coordinator.turnsFreely = turnsFreely
        coordinator.listedStarts = listedStarts
        coordinator.onPassed = onPassed
        do {
            let navigator = try EPUBNavigatorViewController(
                publication: publication,
                initialLocation: start?.readiumLocator,
                config: EPUBNavigatorViewController.Configuration(
                    preferences: look.preferences,
                    // The iPhone's own menu over a selection: Copy and Look Up, as drawn.
                    editingActions: [.copy, .lookup],
                    // Readium would turn on any flick. `Coordinator.flicked` decides instead.
                    disablePageTurnsWhileScrolling: true,
                    fontFamilyDeclarations: BookLook.fontDeclarations,
                    readiumCSSRSProperties: CSSRSProperties(pageGutter: CSSPxLength(Spacing.screenEdge))
                )
            )
            navigator.delegate = coordinator
            // Selection handles in `blueSmall` (DESIGN.md, Colors). iOS draws the
            // selection itself, in a pale shade of this color: it ignores CSS `::selection`.
            navigator.view.tintColor = UIColor(resource: .blueSmall)
            navigator.view.addGestureRecognizer(coordinator.fingers)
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
        coordinator.onBottom = onBottom
        coordinator.followsReading = followsReading
        coordinator.onRead = onRead
        coordinator.onLink = onLink
        coordinator.turnsFreely = turnsFreely
        coordinator.listedStarts = listedStarts
        coordinator.onPassed = onPassed
        guard let navigator = controller as? EPUBNavigatorViewController else { return }

        if insets != coordinator.insets {
            coordinator.insets = insets
            coordinator.updatePages()
        }

        // A chapter picked in the list, or a link the reader said yes to.
        if let jump, jump.serial != coordinator.lastJump, navigator.publication.readingOrder.indices.contains(jump.file) {
            coordinator.lastJump = jump.serial
            let link = jump.link.flatMap { Self.link(to: $0, in: navigator.publication) }
            coordinator.go(to: link ?? navigator.publication.readingOrder[jump.file])
        }

        // The X on the Ask bar, or the line went to the chat.
        if selection.clearRequest != coordinator.lastClear {
            coordinator.lastClear = selection.clearRequest
            navigator.clearSelection()
        }

        // Light or dark mode, the iPhone's text size, or "Aa" changed.
        let look = BookLook(colorScheme: colorScheme, dynamicTypeSize: dynamicTypeSize, textSize: textSize)
        guard look != coordinator.look else { return }
        let reflows = coordinator.look.map { $0.fontSize != look.fontSize } ?? false
        coordinator.look = look
        coordinator.watchNewPages()
        guard reflows else {
            navigator.submitPreferences(look.preferences)
            return
        }
        // A new size reflows the text: stay on the same passage (ticket 3.8).
        coordinator.firstChapterHref = firstChapterHref
        coordinator.keepPlace { navigator.submitPreferences(look.preferences) }
    }

    /// A link to `href`, "#fragment" and all, as Readium makes one for a tapped link.
    private static func link(to href: String, in publication: Publication) -> ReadiumShared.Link? {
        guard let url = AnyURL(string: href), var link = publication.linkWithHREF(url) else { return nil }
        link.href = href
        return link
    }

    final class Coordinator: EPUBNavigatorDelegate {
        var onMove: (ReadingPlace) -> Void
        var onBottom: (String, Double) -> Void
        var followsReading: (String) -> Bool = { _ in false }
        var onRead: (String, Int, [String]) -> Void = { _, _, _ in }
        var onLink: (String, Int?) -> Bool = { _, _ in true }
        var turnsFreely: (String) -> Bool = { _ in false }
        var listedStarts: (String) -> [String] = { _ in [] }
        var onPassed: (String, Int) -> Void = { _, _ in }
        var look: BookLook?
        var insets = ReaderInsets(chapterStart: 0, other: ReaderInsets.gapUnderHeader)
        var lastJump: Int?
        var lastClear = 0
        var firstChapterHref: String?
        /// Keeps the passage through a new text size. Meanwhile the page's reports are left out.
        let textSizePlace = TextSizePlace()
        weak var navigator: EPUBNavigatorViewController?
        /// Follows the finger, so the Ask bar waits until it lifts.
        private(set) lazy var fingers = FingerWatcher { [weak self] isDown in
            self?.fingerChanged(isDown: isDown)
        } onFlick: { [weak self] flick in
            self?.flicked(flick)
        }
        /// A turn to another file is under way.
        private var isTurning = false

        private let pages: PageWatcher
        private let selection: LineSelection
        private var selectionCheck: Task<Void, Never>?
        private var readCheck: Task<Void, Never>?

        init(
            files: [String],
            chapterStartFiles: Set<String>,
            chapterEndFiles: Set<String>,
            scroll: ReaderScroll,
            selection: LineSelection,
            onMove: @escaping (ReadingPlace) -> Void,
            onBottom: @escaping (String, Double) -> Void
        ) {
            self.onMove = onMove
            self.onBottom = onBottom
            self.selection = selection
            pages = PageWatcher(
                files: files,
                chapterStartFiles: chapterStartFiles,
                chapterEndFiles: chapterEndFiles,
                scroll: scroll
            )
        }

        // MARK: Selecting a line

        private func fingerChanged(isDown: Bool) {
            if isDown {
                selectionCheck?.cancel()
                selection.fingerDown()
            } else {
                selection.fingerUp()
                checkSelection()
            }
        }

        /// Reads the page's selection a moment later. The page reports a new
        /// selection late, and a cleared one (a tap on the page) not at all.
        func checkSelection() {
            selectionCheck?.cancel()
            selectionCheck = Task { [weak self] in
                do {
                    try await Task.sleep(for: .milliseconds(250))
                } catch {
                    return // A finger came down again.
                }
                self?.report(self?.navigator?.currentSelection)
            }
        }

        private func report(_ found: ReadiumNavigator.Selection?) {
            selection.changed(
                to: found?.locator.text.highlight,
                in: found.map { ReadiumBookOpener.href($0.locator.href) }
            )
        }

        /// Readium has a new selection, also while the finger drags. The iPhone's
        /// own menu (Copy, Look Up) still shows.
        func navigator(_ navigator: any SelectableNavigator, shouldShowMenuForSelection selection: ReadiumNavigator.Selection) -> Bool {
            report(selection)
            return true
        }

        // MARK: Flicks

        /// Turns to the next file when the end of this one shows, and to the previous one
        /// when its top shows. Into a file `turnsFreely` allows, it turns from anywhere.
        /// Anywhere else the flick is a slip while scrolling: the page nudges, and nothing
        /// is unlocked.
        private func flicked(_ flick: Flick) {
            // A finger pulling a text selection's handle is not a flick.
            guard let navigator, !isTurning, navigator.currentSelection == nil else { return }
            let forward = (flick == .left) == (navigator.presentation.readingProgression == .ltr)
            let files = navigator.publication.readingOrder
            guard let file = pages.fileOnScreen,
                  let here = files.firstIndex(where: { ReadiumBookOpener.href($0.url()) == file }),
                  files.indices.contains(here + (forward ? 1 : -1))
            else {
                nudge(flick) // The start or the end of the book.
                return
            }
            let next = files[here + (forward ? 1 : -1)]
            // Into a chapter already reached, from anywhere on the page (ticket 3.6).
            let edges = pages.edgesOnScreen
            let atEdge = forward ? edges.end : edges.top
            guard atEdge || turnsFreely(ReadiumBookOpener.href(next.url())) else {
                nudge(flick)
                return
            }
            turn(to: next, forward: forward, after: flick)
        }

        /// Goes to the next file's start, or the previous file's end. Not Readium's
        /// `goForward`, because with `go(to:)` `didJumpTo` tells the app where it landed.
        private func turn(to next: ReadiumShared.Link, forward: Bool, after flick: Flick) {
            guard let navigator else { return }
            let place = Locator(
                href: next.url(),
                mediaType: next.mediaType ?? .xhtml,
                locations: Locator.Locations(progression: forward ? 0 : 1)
            )
            isTurning = true
            watchNewPages()
            Task { @MainActor in
                let moved = await navigator.go(to: place, options: .animated)
                isTurning = false
                if moved {
                    // A line selected on the old page doesn't come along.
                    navigator.clearSelection()
                    checkSelection()
                } else {
                    nudge(flick)
                }
            }
        }

        /// The page moves 30 points with the finger and springs back, with a light tap,
        /// like a list row that won't move. With Reduce Motion it only taps.
        private func nudge(_ flick: Flick) {
            guard let view = navigator?.view else { return }
            UIImpactFeedbackGenerator(style: .light, view: view).impactOccurred()
            guard !UIAccessibility.isReduceMotionEnabled else { return }
            let distance: CGFloat = flick == .left ? -30 : 30
            // On the layer, so the page's place and layout stay as they are.
            let nudge = CAKeyframeAnimation(keyPath: "transform.translation.x")
            nudge.values = [0, distance, -distance * 0.15, 0]
            nudge.keyTimes = [0, 0.35, 0.75, 1]
            nudge.timingFunctions = [
                CAMediaTimingFunction(name: .easeOut),
                CAMediaTimingFunction(name: .easeInEaseOut),
                CAMediaTimingFunction(name: .easeInEaseOut),
            ]
            nudge.duration = 0.4
            nudge.isAdditive = true
            view.layer.add(nudge, forKey: "nudge")
        }

        // MARK: Text size

        /// Sends a new text size with `apply`, and stays on the same passage (ticket 3.8).
        /// Once there, that place is saved as the new size gives it, so the book opens there.
        func keepPlace(whileApplying apply: @escaping () -> Void) {
            guard let navigator else { return apply() }
            Task { @MainActor in
                await textSizePlace.change(on: navigator, firstChapterHref: firstChapterHref, apply: apply)
                guard !textSizePlace.isKeeping, let here = navigator.currentLocation else { return }
                show(here)
            }
        }

        // MARK: Pages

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
            show(locator)
        }

        /// A jump or a turn is done. Readium reports the new place only after it has loaded
        /// the pages around it, which takes seconds, so the app is told now.
        func navigator(_ navigator: any Navigator, didJumpTo locator: Locator) {
            show(locator)
        }

        private func show(_ locator: Locator) {
            guard let place = ReadingPlace(locator) else { return }
            pages.currentFile = place.href
            updatePages()
            pages.pageShown()
            // A new text size passes other places on its way back: not the reader's.
            guard !textSizePlace.isKeeping else { return }
            onMove(place)
        }

        /// The bottom of the screen moved. The last file on screen tells if a chapter's end shows.
        func navigator(_ navigator: any ViewportObservingNavigator, viewportDidChange viewport: NavigatorViewport?) {
            guard let last = viewport?.resources.last, !textSizePlace.isKeeping else { return }
            let href = ReadiumBookOpener.href(last.href)
            onBottom(href, last.progression.upperBound)
            findReading(in: href)
        }

        /// Where a file holds several chapters, asks the page how far it has been read.
        /// Only once it has been still a moment: while it loads, everything looks near the top.
        ///
        /// Asked once more when the page gives nothing, such as while it is still loading.
        /// The page only moves when the reader scrolls, so without a second try a reader who
        /// asks before scrolling would get "the book doesn't tell" about their chapter.
        ///
        /// Where several chapters start in the file, also asks which of them the reader has passed,
        /// for the header (ticket 3.7).
        private func findReading(in href: String) {
            readCheck?.cancel()
            var reads = followsReading(href)
            let placeScript = Self.placeScript(starts: listedStarts(href))
            guard reads || placeScript != nil else { return }
            readCheck = Task { [weak self] in
                var placed = placeScript == nil
                for wait in Self.readingWaits {
                    do {
                        try await Task.sleep(for: wait)
                    } catch {
                        return // The page moved again.
                    }
                    guard let navigator = self?.navigator, self?.textSizePlace.isKeeping == false else { return }
                    if !placed, let placeScript,
                       case .success(let value) = await navigator.evaluateJavaScript(placeScript),
                       let passed = value as? Int {
                        self?.onPassed(href, passed)
                        placed = true
                    }
                    if reads, case .success(let value) = await navigator.evaluateJavaScript(Self.readingScript),
                       let found = value as? [Any], found.count == 2,
                       let paragraph = found[0] as? Int, let starts = found[1] as? [String] {
                        self?.onRead(href, paragraph, starts)
                        reads = false
                    }
                    if !reads && placed { return }
                }
            }
        }

        /// Gives how many of `starts` begin above the middle of the screen, or null while the page
        /// loads. A start is an element's id, or "" for the top of the file. The ids come from the
        /// book, so they go into the script as JSON, never as code. nil when there is nothing to ask.
        private static func placeScript(starts: [String]) -> String? {
            guard !starts.isEmpty,
                  let data = try? JSONEncoder().encode(starts.map { $0.removingPercentEncoding ?? $0 })
            else { return nil }
            let ids = String(decoding: data, as: UTF8.self)
            return """
            (() => {
              if (document.readyState !== "complete" || window.innerHeight <= 0) return null;
              let passed = 0;
              for (const id of \(ids)) {
                if (id !== "") {
                  const start = document.getElementById(id) || document.getElementsByName(id)[0];
                  if (!start || start.getBoundingClientRect().top > window.innerHeight / 2) break;
                }
                passed++;
              }
              return passed;
            })()
            """
        }

        /// How long to wait before each try of `readingScript`.
        private static let readingWaits: [Duration] = [.milliseconds(600), .milliseconds(1500)]

        /// Gives [number of the last paragraph that ends on the screen or above it, the starts
        /// of the last few such paragraphs], or null. A start is lowercase letters and digits.
        /// Several, because some, like a printer's note, are not in the AI member's text.
        /// Short lines like "Yes." are passed over, because they can't be told apart, and
        /// so is Gutenberg's own text.
        private static let readingScript = """
        (() => {
          if (document.readyState !== "complete" || window.innerHeight <= 0) return null;
          const all = document.getElementsByTagName("p");
          const starts = [];
          let last = -1;
          for (let i = all.length - 1; i >= 0 && starts.length < 8; i--) {
            const box = all[i].getBoundingClientRect();
            if (box.height <= 0 || box.bottom > window.innerHeight) continue;
            if (all[i].closest("#pg-header, #pg-footer, .pg-boilerplate")) continue;
            const letters = Array.from(all[i].textContent.toLowerCase().replace(/[^\\p{L}\\p{N}]/gu, ""));
            if (letters.length < 40) continue;
            if (last < 0) last = i;
            starts.push(letters.slice(0, 60).join(""));
          }
          return starts.length ? [last, starts] : null;
        })()
        """

        /// Room for the big header at the top. `PageWatcher` then gives pages that
        /// don't start a chapter less, and pages that end one room for "Next chapter".
        /// The bottom row sits under the page, so elsewhere only a small gap.
        func navigatorContentInset(_ navigator: any VisualNavigator) -> UIEdgeInsets? {
            UIEdgeInsets(top: insets.chapterStart, left: 0, bottom: ReaderInsets.gapUnderPage, right: 0)
        }

        /// A link in the book. Readium would jump at once; the app asks the reader first
        /// when it goes further on. A link to a page the reader leaves out, like the
        /// book's own "Contents", does nothing.
        func navigator(_ navigator: any VisualNavigator, shouldNavigateToLink link: ReadiumShared.Link) -> Bool {
            guard navigator.publication.readingOrder.firstIndexWithHREF(link.url()) != nil else { return false }
            Task { await follow(link) }
            return false
        }

        private func follow(_ link: ReadiumShared.Link) async {
            let ahead = await paragraphAhead(of: link)
            if onLink(ReadiumBookOpener.href(link.url()), ahead) {
                go(to: link)
            }
        }

        func go(to link: ReadiumShared.Link) {
            guard let navigator else { return }
            watchNewPages()
            Task { @MainActor in _ = await navigator.go(to: link, options: NavigatorGoOptions()) }
            // A line selected on the old page doesn't come along.
            navigator.clearSelection()
            checkSelection()
        }

        /// Stands for "further on, we don't know how far", so that the reader is asked.
        private static let farAhead = 99_999

        /// For a link further on than the screen: the number of its paragraph in its file,
        /// or 0 when it is in a later file. nil when it is on screen or behind.
        private func paragraphAhead(of link: ReadiumShared.Link) async -> Int? {
            guard let navigator, let place = navigator.currentLocation else { return Self.farAhead }
            let files = navigator.publication.readingOrder
            guard let here = files.firstIndexWithHREF(place.href),
                  let there = files.firstIndexWithHREF(link.url())
            else { return Self.farAhead }
            if there != here { return there > here ? 0 : nil }

            // In the file on screen. Without a "#fragment", a link goes to its top.
            guard let anchor = link.url().fragment else { return nil }
            guard let script = Self.aheadScript(anchor: anchor),
                  case .success(let value) = await navigator.evaluateJavaScript(script)
            else { return Self.farAhead }
            return value as? Int
        }

        /// Gives the number of the first paragraph at or after the element with id `anchor`,
        /// when that element is below the screen; else null. The id comes from the book,
        /// so it goes into the script as a JSON string, never as code.
        private static func aheadScript(anchor: String) -> String? {
            let id = anchor.removingPercentEncoding ?? anchor
            guard let data = try? JSONEncoder().encode(id) else { return nil }
            let name = String(decoding: data, as: UTF8.self)
            return """
            (() => {
              const target = document.getElementById(\(name)) || document.getElementsByName(\(name))[0];
              if (!target || target.getBoundingClientRect().top < window.innerHeight) return null;
              const all = document.getElementsByTagName("p");
              for (let i = 0; i < all.length; i++) {
                if (target.compareDocumentPosition(all[i]) & Node.DOCUMENT_POSITION_FOLLOWING) return i;
              }
              return all.length;
            })()
            """
        }

        /// Readium's errors here are about copying protected text. Our books are never protected.
        func navigator(_ navigator: any Navigator, presentError error: NavigatorError) {}
    }
}

/// Follows fingers on the page without getting in the way: it never wins,
/// and it never stops another gesture, like text selection or scrolling.
final class FingerWatcher: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private let onChange: (_ isDown: Bool) -> Void
    private let onFlick: (Flick) -> Void
    private var fingers = 0
    /// Where and when the one finger came down. nil once a second one joins.
    private var start: (point: CGPoint, time: TimeInterval)?

    init(onChange: @escaping (_ isDown: Bool) -> Void, onFlick: @escaping (Flick) -> Void) {
        self.onChange = onChange
        self.onFlick = onFlick
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if fingers == 0 {
            onChange(true)
            start = touches.count == 1 ? touches.first.map { ($0.location(in: view), $0.timestamp) } : nil
        } else {
            start = nil
        }
        fingers += touches.count
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let start, let touch = touches.first,
           let flick = Flick(from: start.point, to: touch.location(in: view), duration: touch.timestamp - start.time) {
            onFlick(flick)
        }
        start = nil
        lifted(touches.count)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        start = nil
        lifted(touches.count)
    }

    private func lifted(_ count: Int) {
        fingers = max(0, fingers - count)
        guard fingers == 0 else { return }
        onChange(false)
        // Ready for the next touch.
        state = .failed
    }

    override func reset() {
        super.reset()
        start = nil
        if fingers > 0 {
            fingers = 0
            onChange(false)
        }
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    /// Only swipe back stops it: once that starts, the same swipe is not a flick too.
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        preventingGestureRecognizer.delegate is SwipeBack
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        !(otherGestureRecognizer.delegate is SwipeBack)
    }
}

/// Where the end of a page's text is on the screen. No views here, so it can be tested.
nonisolated enum PageEnd {
    /// Points of empty room showing under the end of the text. Below 0 while the end is further down.
    ///
    /// A short page's content is as tall as the screen, however little text it has.
    /// There `textEnd`, asked from the page itself, says where the text really ends.
    static func room(offset: CGFloat, screen: CGFloat, content: CGFloat, textEnd: CGFloat?) -> CGFloat {
        var end = content
        if let textEnd, content <= screen + 0.5 {
            end = min(textEnd, content)
        }
        return offset + screen - end
    }
}

/// Watches Readium's pages: one web view per book file.
///
/// - Gives each page its room at the top: the big header's at the start of a chapter,
///   a small gap anywhere else. And at the bottom, room for "Next chapter" at the end
///   of a chapter. Readium sets one inset for every page, so this sets them again, and
///   again whenever Readium changes them.
/// - Tells `ReaderScroll` how far the page on screen has scrolled, and whether its end
///   shows. That page's web view changes with the file, so it is found again after every move.
/// - Hides Readium's own spinner. DESIGN.md: no spinners; "Opening your book" shows instead.
@MainActor
private final class PageWatcher {
    /// The book's files in reading order, as `ReadiumBookOpener.href` writes them.
    private let files: [String]
    private let chapterStartFiles: Set<String>
    private let chapterEndFiles: Set<String>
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
        var bottom: CGFloat
        /// Points from the top of the page to the end of its text. Only for a chapter's last file.
        var textEnd: CGFloat?
        var observations: [NSKeyValueObservation]
    }
    private var watched: [ObjectIdentifier: Page] = [:]
    private weak var current: UIScrollView?

    init(files: [String], chapterStartFiles: Set<String>, chapterEndFiles: Set<String>, scroll: ReaderScroll) {
        self.files = files
        self.chapterStartFiles = chapterStartFiles
        self.chapterEndFiles = chapterEndFiles
        self.scroll = scroll
    }

    /// Whether the top and the end of the text on screen show. Neither while it loads.
    var edgesOnScreen: (top: Bool, end: Bool) {
        guard let page = webViewOnScreen?.scrollView, page.alpha > 0, page.contentSize.height > 0 else {
            return (false, false)
        }
        // A one-screen page, like the cover, shows both wherever it rests. Turning
        // back onto it leaves it scrolled down a little.
        if page.contentSize.height <= page.bounds.height { return (true, true) }
        return (top: page.contentOffset.y <= 1, end: Self.room(underTextOf: page, textEnd: nil) >= -1)
    }

    /// The book file on screen now.
    var fileOnScreen: String? { webViewOnScreen.flatMap(file(of:)) }

    /// Found by where it is, not by `currentFile`, which follows a move a moment late.
    private var webViewOnScreen: WKWebView? {
        guard let root else { return nil }
        let middle = CGPoint(x: root.bounds.midX, y: root.bounds.midY)
        return root.allSubviews
            .compactMap { $0 as? WKWebView }
            .first { $0.convert($0.bounds, to: root).contains(middle) }
    }

    private static func room(underTextOf scrollView: UIScrollView, textEnd: CGFloat?) -> CGFloat {
        PageEnd.room(
            offset: scrollView.contentOffset.y,
            screen: scrollView.bounds.height,
            content: scrollView.contentSize.height,
            textEnd: textEnd
        )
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
            let endsChapter = file.map(chapterEndFiles.contains) ?? false
            let bottom = endsChapter ? max(insets.chapterEnd, ReaderInsets.gapUnderPage) : ReaderInsets.gapUnderPage
            watch(webView.scrollView, top: top, bottom: bottom)
            // Asked again on every update: a new text size moves the end.
            if endsChapter { findTextEnd(of: webView) }
            if let file, file == currentFile.map(Self.withoutFragment) {
                current = webView.scrollView
                if webView.scrollView.alpha > 0 { showPage() }
                if scroll.atChapterStart != startsChapter { scroll.atChapterStart = startsChapter }
            }
        }
        report()
    }

    /// Asks the page where its text ends, so "Next chapter" shows on a short page
    /// without a scroll. Until it answers, the page's full height counts.
    private func findTextEnd(of webView: WKWebView) {
        webView.evaluateJavaScript(Self.textEndScript) { [weak self, weak webView] value, _ in
            guard let self, let scrollView = webView?.scrollView, let end = value as? Double else { return }
            let id = ObjectIdentifier(scrollView)
            guard watched[id]?.textEnd != end else { return }
            watched[id]?.textEnd = end
            if scrollView === current { report() }
        }
    }

    /// Points from the top of the page to the end of its last line, or null while it loads.
    private static let textEndScript = """
    (() => {
      if (document.readyState !== "complete" || !document.body) return null;
      const range = document.createRange();
      range.selectNodeContents(document.body);
      return range.getBoundingClientRect().bottom + window.scrollY;
    })()
    """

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

    private func watch(_ scrollView: UIScrollView, top: CGFloat, bottom: CGFloat) {
        let id = ObjectIdentifier(scrollView)
        if watched[id] == nil {
            let inset = scrollView.observe(\.contentInset) { [weak self] scrollView, _ in
                MainActor.assumeIsolated { self?.insetChanged(scrollView) }
            }
            let offset = scrollView.observe(\.contentOffset) { [weak self] scrollView, _ in
                MainActor.assumeIsolated { self?.offsetChanged(scrollView) }
            }
            let size = scrollView.observe(\.contentSize) { [weak self] scrollView, _ in
                MainActor.assumeIsolated { self?.offsetChanged(scrollView) }
            }
            watched[id] = Page(scrollView: scrollView, top: top, bottom: bottom, observations: [inset, offset, size])
        } else {
            watched[id]?.top = top
            watched[id]?.bottom = bottom
        }
        Self.setRoom(top: top, bottom: bottom, of: scrollView)
    }

    /// Readium set its own insets again: put ours back.
    private func insetChanged(_ scrollView: UIScrollView) {
        guard let page = watched[ObjectIdentifier(scrollView)] else { return }
        Self.setRoom(top: page.top, bottom: page.bottom, of: scrollView)
        if scrollView === current { report() }
    }

    private func offsetChanged(_ scrollView: UIScrollView) {
        if scrollView === current { report() }
    }

    private func report() {
        guard let current else { return }
        let scrolled = current.contentOffset.y + current.contentInset.top
        if scroll.scrolled != scrolled { scroll.scrolled = scrolled }
        let isDrawn = current.alpha > 0 && current.contentSize.height > 0
        let textEnd = watched[ObjectIdentifier(current)]?.textEnd
        let endRoom = isDrawn ? min(max(Self.room(underTextOf: current, textEnd: textEnd), 0), insets.chapterEnd) : 0
        if scroll.endRoom != endRoom { scroll.endRoom = endRoom }
    }

    /// Changes the room at the top and the bottom. A page that was at its top stays at its top.
    private static func setRoom(top: CGFloat, bottom: CGFloat, of scrollView: UIScrollView) {
        if abs(scrollView.contentInset.bottom - bottom) > 0.5 {
            scrollView.contentInset.bottom = bottom
        }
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
