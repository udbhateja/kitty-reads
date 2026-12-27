import Foundation
import ReadiumNavigator
import ReadiumShared
import Testing
@testable import KittyReads

/// Pride and Prejudice (Gutenberg 1342): the title page, the preface and Chapters I to X
/// are in one file, so a new text size there could show the preface (ticket 3.8).
private nonisolated enum Pride {
    static let firstFile = "OEBPS/1342-h-0.htm.xhtml"
    static let laterFile = "OEBPS/1342-h-3.htm.xhtml"
    static let firstChapterHref = firstFile + "#chap01"

    /// A block on the page, as `TextSizePlace.passageScript` gives it.
    struct Block: Equatable {
        let selector: String
        let text: String
    }

    static let chapterOne = Block(selector: ":root > :nth-child(2) > :nth-child(31)", text: "It is a truth universally acknowledged")
    static let preface = Block(selector: ":root > :nth-child(2) > :nth-child(12)", text: "Walt Whitman has somewhere a fine and just distinction")

    static func progression(_ value: Double, in file: String = firstFile) -> Locator {
        Locator(href: AnyURL(string: file)!, mediaType: .xhtml, locations: .init(progression: value))
    }
}

/// Readium's navigator, as far as `TextSizePlace` uses it. A new text size makes the page
/// show other text at the same scroll offset, a moment after it is sent, as Readium does.
private final class FakeNavigator: PlaceKeepingNavigator {
    /// The first block with text on screen. nil when the page gives none.
    var onScreen: Pride.Block?
    var currentLocation: Locator?
    /// Whether Readium finds a place to go to.
    var finds: (Locator) -> Bool = { _ in true }
    private(set) var wentTo: [Locator] = []
    private(set) var refused = 0
    private var isJumping = false
    private var fontSize = "100%"
    /// How many more looks until the new size is in the page.
    private var newSizeIn = 0

    init(onScreen: Pride.Block?, file: String = Pride.firstFile) {
        self.onScreen = onScreen
        currentLocation = Pride.progression(0.12, in: file)
    }

    /// What `apply` does: sends a new size to Readium.
    func sendNewSize() {
        newSizeIn = 2
    }

    func evaluateJavaScript(_ script: String) async -> Result<Any, Error> {
        if script == TextSizePlace.passageScript {
            return .success(onScreen.map { [$0.selector, $0.text] as Any } ?? NSNull())
        }
        #expect(script == TextSizePlace.fontSizeScript)
        if newSizeIn > 0 {
            newSizeIn -= 1
            if newSizeIn == 0 {
                // The new size is in: the same scroll offset shows the preface.
                fontSize = fontSize == "100%" ? "117%" : "100%"
                onScreen = Pride.preface
            }
        }
        return .success(fontSize)
    }

    func go(to locator: Locator, options: NavigatorGoOptions) async -> Bool {
        // Going back before the new size is in would land on the old layout.
        #expect(newSizeIn == 0)
        // Like Readium, a second jump is turned away while one is under way.
        guard !isJumping else {
            refused += 1
            return false
        }
        isJumping = true
        defer { isJumping = false }
        await Task.yield()
        wentTo.append(locator)
        guard finds(locator) else { return false }
        if let text = locator.text.highlight, let selector = locator.locations.cssSelector {
            onScreen = Pride.Block(selector: selector, text: text)
        }
        return true
    }
}

private extension Locator {
    var block: Pride.Block? {
        guard let text = text.highlight, let selector = locations.cssSelector else { return nil }
        return Pride.Block(selector: selector, text: text)
    }
}

struct TextSizePlaceTests {
    private let place = TextSizePlace(settle: .zero, poll: .zero)

    @Test func staysOnThePassageThroughAllThreeSizes() async {
        let page = FakeNavigator(onScreen: Pride.chapterOne)
        // 18 to 21, 21 to 24, and 24 back to 18.
        for _ in 1...3 {
            let landed = await place.change(on: page, firstChapterHref: Pride.firstChapterHref) { page.sendNewSize() }
            #expect(landed?.block == Pride.chapterOne)
            #expect(landed?.href.string == Pride.firstFile)
            #expect(page.onScreen == Pride.chapterOne)
        }
        #expect(page.wentTo.map(\.block) == [Pride.chapterOne, Pride.chapterOne, Pride.chapterOne])
    }

    @Test func findsThePassageBeforeTheNewSizeGoesIn() async {
        let page = FakeNavigator(onScreen: Pride.chapterOne)
        var sent = 0
        await place.change(on: page, firstChapterHref: Pride.firstChapterHref) {
            sent += 1
            page.sendNewSize()
        }
        #expect(sent == 1)
        #expect(page.wentTo.first?.block == Pride.chapterOne)
    }

    @Test func aLostPassageGoesToChapterOneNotThePreface() async throws {
        let page = FakeNavigator(onScreen: Pride.chapterOne)
        page.finds = { $0.text.highlight == nil } // Readium can't find the text again.
        let landed = try #require(await place.change(on: page, firstChapterHref: Pride.firstChapterHref) { page.sendNewSize() })
        #expect(landed.href.string == Pride.firstFile)
        #expect(landed.locations.fragments == ["chap01"])
        #expect(landed.locations.progression == 0)
        #expect(landed.text.highlight == nil)
    }

    @Test func aLostPassageInALaterFileGoesToTheTopOfThatFile() async throws {
        let later = Pride.Block(selector: ":root > :nth-child(2) > :nth-child(40)", text: "Elizabeth, feeling really anxious")
        let page = FakeNavigator(onScreen: later, file: Pride.laterFile)
        page.finds = { $0.text.highlight == nil }
        let landed = try #require(await place.change(on: page, firstChapterHref: Pride.firstChapterHref) { page.sendNewSize() })
        #expect(landed.href.string == Pride.laterFile)
        #expect(landed.locations.fragments.isEmpty)
        #expect(landed.locations.progression == 0)
    }

    /// The Hound of the Baskervilles (2852): each chapter has its file, and Chapter 1 has no
    /// fragment to start at.
    @Test func noPassageInHoundGoesToTheTopOfItsChapter() async throws {
        let file = "OEBPS/2852-h-5.htm.xhtml"
        let page = FakeNavigator(onScreen: nil, file: file)
        let landed = try #require(await place.change(on: page, firstChapterHref: nil) { page.sendNewSize() })
        #expect(landed.href.string == file)
        #expect(landed.locations.fragments.isEmpty)
        #expect(landed.locations.progression == 0)
    }

    @Test func aPassageNeedsItsTextAndItsBlock() {
        let file = Pride.progression(0.3)
        // Readium can't go back to a block by its selector alone: it would go to the top of
        // the file, which shows the preface.
        #expect(TextSizePlace.passage(from: [":root > :nth-child(2) > :nth-child(30)", "  \n"], in: file) == nil)
        #expect(TextSizePlace.passage(from: ["body", "All the text"], in: file) == nil)
        #expect(TextSizePlace.passage(from: NSNull(), in: file) == nil)
        #expect(TextSizePlace.passage(from: nil, in: file) == nil)

        let passage = TextSizePlace.passage(from: [Pride.chapterOne.selector, Pride.chapterOne.text], in: file)
        #expect(passage?.block == Pride.chapterOne)
        #expect(passage?.href.string == Pride.firstFile)
        #expect(passage?.locations.progression == nil) // Readium then goes by the text.
    }

    @Test func aPageAtItsTopStaysAtItsTop() async throws {
        // The big chapter header shows at the top of a chapter's page, so the page goes
        // back to its top rather than put the first paragraph at the top of the screen.
        let top = try #require(TextSizePlace.passage(from: "top", in: Pride.progression(0, in: Pride.laterFile)))
        #expect(top.href.string == Pride.laterFile)
        #expect(top.locations.progression == 0)
        #expect(top.text.highlight == nil)
    }

    @Test func pageReportsAreLeftOutOnlyWhileKeeping() async {
        let page = FakeNavigator(onScreen: Pride.chapterOne)
        #expect(!place.isKeeping)
        var keepingWhileSent = false
        await place.change(on: page, firstChapterHref: Pride.firstChapterHref) {
            keepingWhileSent = place.isKeeping
            page.sendNewSize()
        }
        #expect(keepingWhileSent)
        #expect(!place.isKeeping)
    }

    @Test func quickTapsTakeTurns() async {
        let page = FakeNavigator(onScreen: Pride.chapterOne)
        let place = place
        let taps = (1...3).map { _ in
            Task { await place.change(on: page, firstChapterHref: Pride.firstChapterHref) { page.sendNewSize() } }
        }
        var landed: [Pride.Block?] = []
        for tap in taps {
            landed.append(await tap.value?.block)
        }
        #expect(landed == [Pride.chapterOne, Pride.chapterOne, Pride.chapterOne])
        #expect(page.refused == 0)
        #expect(page.onScreen == Pride.chapterOne)
        #expect(!place.isKeeping)
    }
}

/// A new text size is only a look: the reader model saves no place and unlocks nothing.
struct TextSizeKeepsProgressTests {
    @Test func changingTheSizeLeavesTheChapterAndProgressAlone() async throws {
        let defaults = try #require(UserDefaults(suiteName: "TextSizeKeepsProgressTests-\(UUID())"))
        let folder = URL.temporaryDirectory.appending(path: "TextSizeKeepsProgressTests-\(UUID())")
        let places = ReadingPlaceStore(folder: folder)
        let model = ReaderModel(
            book: ReaderBook(id: "gutenberg-1342", title: "Pride and Prejudice", file: folder),
            opener: FakeBookOpener(),
            places: places,
            chapterStore: ChapterProgressStore(folder: folder),
            textSizes: BookTextSizeStore(defaults: defaults)
        )
        await model.open()
        let before = (model.reachedChapter, model.finishedChapter, model.currentChapter)
        for _ in 1...3 { model.changeTextSize() }
        await model.saved()
        #expect(model.textSize == .normal)
        #expect((model.reachedChapter, model.finishedChapter, model.currentChapter) == before)
        #expect(try await places.place(for: "gutenberg-1342") == nil)
    }
}
