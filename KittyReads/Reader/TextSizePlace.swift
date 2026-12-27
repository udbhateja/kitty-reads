import ReadiumNavigator
import ReadiumShared

/// What keeping the place through a new text size needs from Readium's navigator.
/// A fake in tests.
protocol PlaceKeepingNavigator: AnyObject {
    /// Where the reader is: the file, and how far into it.
    var currentLocation: Locator? { get }
    func go(to locator: Locator, options: NavigatorGoOptions) async -> Bool
    /// Runs a script in the page on screen.
    func evaluateJavaScript(_ script: String) async -> Result<Any, Error>
}

extension EPUBNavigatorViewController: PlaceKeepingNavigator {}

/// Keeps the reader on the same passage when the text size changes (ticket 3.8).
///
/// Readium only swaps the page's CSS for a new size. The page keeps its scroll offset
/// in points, so bigger text shows earlier text there: in Pride and Prejudice, Chapter I
/// became the preface, which tells the plot. So the paragraph on screen is found first,
/// and the page goes back to it once the new size is in. When Readium can't find it,
/// the page goes to the top of its file, or where Chapter 1 starts when the title page
/// and the preface are in that file: never into the pages before the story.
///
/// While it works, `isKeeping` is true. The places the page passes then are not the
/// reader's, so they are not saved, and nothing counts as read or finished.
final class TextSizePlace {
    private(set) var isKeeping = false
    /// Quick taps take turns: Readium turns away a jump while another is under way.
    private var last: Task<Void, Never>?
    private var changes = 0
    private let settle: Duration
    private let poll: Duration

    /// - Parameters:
    ///   - settle: how long after landing the page's reports are still left out.
    ///     Readium reports the reflow a moment late.
    ///   - poll: how often to look whether the page has the new size yet.
    init(settle: Duration = .milliseconds(500), poll: Duration = .milliseconds(50)) {
        self.settle = settle
        self.poll = poll
    }

    /// Sends a new text size to Readium with `apply`, and goes back to the passage on screen.
    /// - Parameter firstChapterHref: `BookChapters.firstChapterHref`.
    /// - Returns: where the page went. nil when Readium couldn't tell where the reader was.
    @discardableResult
    func change(
        on navigator: some PlaceKeepingNavigator,
        firstChapterHref: String?,
        apply: @escaping () -> Void
    ) async -> Locator? {
        changes += 1
        isKeeping = true
        let previous = last
        let turn = Task<Locator?, Never> {
            await previous?.value
            return await keep(on: navigator, firstChapterHref: firstChapterHref, apply: apply)
        }
        last = Task { _ = await turn.value }
        let landed = await turn.value
        changes -= 1
        if changes == 0 {
            isKeeping = false
        }
        return landed
    }

    private func keep(
        on navigator: some PlaceKeepingNavigator,
        firstChapterHref: String?,
        apply: () -> Void
    ) async -> Locator? {
        // Before the new size goes in, or the page shows other text.
        let file = navigator.currentLocation
        let found = await navigator.evaluateJavaScript(Self.passageScript)
        let passage = file.flatMap { Self.passage(from: try? found.get(), in: $0) }
        let oldSize = await Self.fontSize(on: navigator)
        apply()
        // Readium puts the new size in the page a moment later. Going back before that
        // would land on the old layout.
        for _ in 0..<40 where await Self.fontSize(on: navigator) == oldSize {
            try? await Task.sleep(for: poll)
        }

        var landed: Locator?
        if let passage, await navigator.go(to: passage, options: NavigatorGoOptions()) {
            landed = passage
        } else if let file {
            let start = Self.restart(in: file, firstChapterHref: firstChapterHref)
            if await navigator.go(to: start, options: NavigatorGoOptions()) {
                landed = start
            }
        }
        try? await Task.sleep(for: settle)
        return landed
    }

    /// The text size the page has now, as Readium set it.
    private static func fontSize(on navigator: some PlaceKeepingNavigator) async -> String? {
        guard case .success(let value) = await navigator.evaluateJavaScript(fontSizeScript) else { return nil }
        return value as? String
    }

    static let fontSizeScript = #"document.documentElement.style.getPropertyValue("--USER__fontSize")"#

    /// Gives [a CSS selector, the text] of the first block on screen that has text, or null.
    /// Readium's own `findFirstVisibleLocator` can give an empty block, and Readium can't go
    /// back to a block by its selector alone: it would go to the top of the file instead.
    /// Gives "top" when the page is at its top, so a chapter's big header stays.
    static let passageScript = """
    (() => {
      if (window.scrollY <= 1) return "top";
      const shows = (el) => {
        if (!el.textContent.trim() || getComputedStyle(el).display !== "block") return false;
        const box = el.getBoundingClientRect();
        return box.height > 0 && box.bottom > 0 && box.top < window.innerHeight;
      };
      let found = document.body;
      for (let next = found; next; ) {
        found = next;
        next = Array.from(found.children).find(shows);
      }
      if (found === document.body) return null;
      const path = [];
      for (let el = found; el !== document.documentElement; el = el.parentElement) {
        path.unshift(":nth-child(" + (Array.from(el.parentElement.children).indexOf(el) + 1) + ")");
      }
      return [":root > " + path.join(" > "), found.textContent];
    })()
    """

    /// The passage `passageScript` found, in the file `place` is in, or its top.
    /// nil when it found none.
    static func passage(from found: Any?, in place: Locator) -> Locator? {
        if found as? String == "top" {
            return place.copy(locations: { $0 = Locator.Locations(progression: 0) }, text: { $0 = Locator.Text() })
        }
        guard let found = found as? [Any], found.count == 2,
              let selector = found[0] as? String, let text = found[1] as? String,
              selector.hasPrefix(":root > "), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return place.copy(
            locations: {
                $0 = Locator.Locations()
                $0.cssSelector = selector
            },
            text: { $0 = Locator.Text(highlight: text) }
        )
    }

    /// The top of the file `place` is in, or where Chapter 1 starts when it starts
    /// further down that file, after the title page and the preface.
    static func restart(in place: Locator, firstChapterHref: String?) -> Locator {
        var fragments: [String] = []
        if let firstChapterHref, let hash = firstChapterHref.firstIndex(of: "#"),
           String(firstChapterHref[..<hash]) == ReadiumBookOpener.href(place.href) {
            fragments = [String(firstChapterHref[firstChapterHref.index(after: hash)...])]
        }
        return place.copy(locations: { $0 = Locator.Locations(fragments: fragments, progression: 0) }, text: { $0 = Locator.Text() })
    }
}
