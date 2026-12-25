import Foundation
import Testing
@testable import KittyReads

/// Ticket 3.3: select a line, see "Ask about this line", and the line goes to the chat.
/// The iPhone does the selecting; these test what the app does with it.
@MainActor
struct LineSelectionTests {
    private func selection() -> LineSelection {
        let chapters = ["OEBPS/ch1.xhtml": 1, "OEBPS/ch2.xhtml": 2]
        return LineSelection { chapters[$0] }
    }

    @Test func askBarWaitsUntilTheFingerLifts() {
        let selection = selection()
        selection.fingerDown()
        selection.changed(to: "But", in: "OEBPS/ch2.xhtml")
        #expect(selection.line != nil)
        #expect(!selection.showsAskBar, "No bar while pressing and holding")

        selection.changed(to: "But one false statement was made by", in: "OEBPS/ch2.xhtml")
        #expect(!selection.showsAskBar, "No bar while dragging")

        selection.fingerUp()
        #expect(selection.showsAskBar)
        #expect(selection.line == BookPassage(chapter: 2, text: "But one false statement was made by"))
    }

    @Test func lineKeepsItsChapter() {
        let selection = selection()
        selection.changed(to: "Mr. Sherlock Holmes", in: "OEBPS/ch1.xhtml")
        #expect(selection.line?.chapter == 1)
    }

    @Test func lineBreaksAndSpacesBecomeOneSpace() {
        let selection = selection()
        selection.changed(to: "  “Footprints?”\n\n“Footprints.”\t ", in: "OEBPS/ch2.xhtml")
        #expect(selection.line?.text == "“Footprints?” “Footprints.”")
    }

    @Test func nothingSelectedHidesTheBar() {
        let selection = selection()
        selection.changed(to: "inquest.", in: "OEBPS/ch2.xhtml")
        #expect(selection.showsAskBar)

        // A tap on the page unselects.
        selection.changed(to: nil, in: nil)
        #expect(selection.line == nil)
        #expect(!selection.showsAskBar)
    }

    @Test func onlySpacesIsNotALine() {
        let selection = selection()
        selection.changed(to: " \n ", in: "OEBPS/ch2.xhtml")
        #expect(selection.line == nil)
    }

    @Test func pagesOutsideTheChaptersGiveNoLine() {
        let selection = selection()
        selection.changed(to: "THE FULL PROJECT GUTENBERG LICENSE", in: "OEBPS/license.xhtml")
        #expect(selection.line == nil)
        #expect(!selection.showsAskBar)
    }

    @Test func xUnselectsAndAsksThePageToDropItsSelection() {
        let selection = selection()
        selection.changed(to: "inquest.", in: "OEBPS/ch2.xhtml")
        let before = selection.clearRequest

        selection.clear()
        #expect(selection.line == nil)
        #expect(!selection.showsAskBar)
        #expect(selection.clearRequest == before + 1)
    }

    @Test func aLongSelectionIsCutToWhatTheServerTakes() throws {
        let selection = selection()
        let long = String(repeating: "The hound howled on the moor. ", count: 200)
        selection.changed(to: long, in: "OEBPS/ch2.xhtml")
        let line = try #require(selection.line)
        #expect(line.text.utf16Length <= ServerLimits.passage)
    }

    @Test func barComesBackAfterScrollingWithTheLineStillSelected() {
        let selection = selection()
        selection.changed(to: "inquest.", in: "OEBPS/ch2.xhtml")
        selection.fingerDown()
        #expect(!selection.showsAskBar)
        selection.fingerUp()
        #expect(selection.showsAskBar)
    }
}
