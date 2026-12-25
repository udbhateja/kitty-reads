import Foundation
import Observation

/// The line the reader selected in the book, for "Ask about this line" (ticket 3.3).
///
/// The iPhone's own text selection does the selecting. This only follows it:
/// what is selected, and whether a finger is on the page. The Ask bar shows once
/// the finger is up (DESIGN.md, Reader, Selecting a line).
@MainActor
@Observable
final class LineSelection {
    /// The selected words with their chapter. nil when nothing is selected.
    private(set) var line: BookPassage?
    /// True while a finger touches the page: pressing, dragging a handle, or scrolling.
    private(set) var isFingerDown = false
    /// Goes up by one each time the page should drop its selection.
    private(set) var clearRequest = 0

    /// The chapter a book file is in, or nil for a file outside the chapters.
    private let chapterAt: (String) -> Int?

    init(chapterAt: @escaping (String) -> Int?) {
        self.chapterAt = chapterAt
    }

    /// "Ask about this line" replaces the bottom row.
    var showsAskBar: Bool { line != nil && !isFingerDown }

    /// The page's selection changed. `text` is nil when nothing is selected,
    /// `file` is the book file it is in.
    func changed(to text: String?, in file: String?) {
        let words = text.map(Self.tidy) ?? ""
        guard !words.isEmpty, let file, let chapter = chapterAt(file) else {
            if line != nil { line = nil }
            return
        }
        let new = BookPassage(chapter: chapter, text: words.prefix(utf16: ServerLimits.passage))
        if new != line { line = new }
    }

    func fingerDown() {
        if !isFingerDown { isFingerDown = true }
    }

    func fingerUp() {
        if isFingerDown { isFingerDown = false }
    }

    /// The X on the Ask bar, or the line went to the chat.
    func clear() {
        line = nil
        clearRequest += 1
    }

    /// The words on one line: line breaks and runs of spaces become one space.
    nonisolated static func tidy(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
