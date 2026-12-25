import Foundation
import Testing
@testable import KittyReads

/// Ticket 4.3: passages come only from chapters the reader has reached.
struct PassageFinderTests {
    /// One word only each chapter uses: "amber" in Chapter 1, "basalt" in Chapter 2, and so on.
    private static let secret = ["", "amber", "basalt", "cobalt", "dahlia", "ember"]

    /// A made-up book of 5 chapters. Every chapter talks about the same "stick",
    /// and has its own secret word. Later chapters mention the stick more often,
    /// so they would score best.
    private static let book: [ChapterText] = (1...5).map { chapter in
        let paragraphs = (1...6).map { paragraph in
            let sticks = Array(repeating: "The stick lay on the table.", count: chapter).joined(separator: " ")
            return "Paragraph \(paragraph) of chapter \(chapter). \(sticks) Only this chapter says \(secret[chapter]). "
                + String(repeating: "The room was quiet and the fire was low. ", count: 8)
        }
        return ChapterText(chapter: chapter, text: paragraphs.joined(separator: "\n\n"))
    }

    private static let finder = PassageFinder(chapters: book)

    private static let queries = [
        "Who left the stick?",
        "stick table amber basalt cobalt dahlia ember",
        "ember",
        "What happens at the end?",
        "room fire quiet",
    ]

    // MARK: The spoiler rule

    @Test(arguments: 1...5)
    func laterChaptersAreNeverReturned(reached: Int) {
        for query in Self.queries {
            let passages = Self.finder.best(for: query, reachedChapter: reached, limit: 10)
            for passage in passages {
                #expect(passage.chapter <= reached, "Chapter \(passage.chapter) came back for reached \(reached)")
                for later in (reached + 1)..<Self.secret.count {
                    #expect(!passage.text.contains(Self.secret[later]), "Text of Chapter \(later) came back for reached \(reached)")
                    #expect(!passage.text.contains("of chapter \(later)."))
                }
            }
        }
    }

    @Test func questionOnlyALaterChapterAnswersFindsNothing() {
        #expect(Self.finder.best(for: "dahlia", reachedChapter: 3).isEmpty)
    }

    @Test func laterChaptersDontChangeTheResult() {
        // Word rarity is counted over reached chapters only, so the book after them changes nothing.
        let firstTwo = PassageFinder(chapters: Array(Self.book.prefix(2)))
        for query in Self.queries {
            #expect(Self.finder.best(for: query, reachedChapter: 2) == firstTwo.best(for: query, reachedChapter: 2))
        }
    }

    @Test func reachedChapterZeroOrLessFindsNothing() {
        #expect(Self.finder.best(for: "stick", reachedChapter: 0).isEmpty)
    }

    /// A chapter, then a file that holds several, like those of Pride and Prejudice.
    private static let shared = PassageFinder(chapters: [
        ChapterText(chapter: 1, text: "The stick was made of amber."),
        ChapterText(chapter: 2, holdsSeveral: true, text: [
            "Then the stick turned to basalt.",
            "Then the stick turned to cobalt.",
            "Then the stick turned to dahlia.",
        ].joined(separator: "\n\n")),
    ])

    @Test(arguments: [
        (1, nil, 1),
        (2, nil, 1),
        (2, ["thenthestickturnedtobasalt"], 2),
        (2, ["thenthestickturnedtocobalt", "thenthestickturnedtobasalt"], 3),
        (2, ["thenthestickturnedtodahlia"], 4),
        // A printer's note isn't in the text, so the paragraph before it counts.
        (2, ["chiswickpress", "thenthestickturnedtobasalt"], 2),
        (2, ["nowhereinthebook"], 1),
        // Only the start of a paragraph counts, not the same words inside one.
        (2, ["stickturnedtodahlia"], 1),
    ] as [(Int, [String]?, Int)])
    func nothingPastTheReadersSpotIsReturned(reached: Int, spot: [String]?, allowed: Int) {
        let words = ["amber", "basalt", "cobalt", "dahlia"]
        let searched = Self.shared.best(for: "stick amber basalt cobalt dahlia", reachedChapter: reached, spot: spot)
        let spread = Self.shared.overview(reachedChapter: reached, spot: spot)

        for passages in [searched, spread] {
            let text = passages.map(\.text).joined(separator: " ")
            #expect(words.filter { text.contains($0) } == Array(words.prefix(allowed)))
        }
    }

    @Test func lettersAreCountedAsTheReadersPageCountsThem() {
        #expect(PassageFinder.letters("\u{201C}He\u{2019}s 21,\u{201D} CAFÉ said.") == "hes21cafésaid")
        // Hindi vowel signs are not letters.
        #expect(PassageFinder.letters("किताब है।") == "कतबह")
    }

    // MARK: Finding

    @Test func bestPassagesComeInBookOrder() {
        let passages = Self.finder.best(for: "stick", reachedChapter: 5)
        #expect(!passages.isEmpty)
        #expect(passages.map(\.chapter) == passages.map(\.chapter).sorted())
    }

    @Test func findsTheChapterThatHasTheWord() {
        let passages = Self.finder.best(for: "Where does basalt appear?", reachedChapter: 5)
        #expect(passages.map(\.chapter) == Array(repeating: 2, count: passages.count))
        #expect(passages.allSatisfy { $0.text.contains("basalt") })
    }

    @Test func emptyOrCommonQuestionFindsNothing() {
        #expect(Self.finder.best(for: "", reachedChapter: 5).isEmpty)
        #expect(Self.finder.best(for: "who what the of", reachedChapter: 5).isEmpty)
    }

    @Test func passagesStayInsideTheServerLimits() {
        // One giant paragraph with no blank lines, and many short ones.
        let giant = String(repeating: "The hound howled on the moor at night. ", count: 400)
        let short = (1...200).map { "Line \($0) about the moor." }.joined(separator: "\n\n")
        let finder = PassageFinder(chapters: [
            ChapterText(chapter: 1, text: giant),
            ChapterText(chapter: 2, text: short),
        ])

        let passages = finder.best(for: "moor hound night", reachedChapter: 2, limit: 10)
        #expect(!passages.isEmpty)
        #expect(passages.count <= 10)
        #expect(passages.allSatisfy { $0.text.utf16Length <= PassageFinder.maxLength })
    }

    /// The server counts UTF-16 code units. "क्षि" looks like one letter but is four of them.
    @Test func hindiPassagesStayInsideTheServerLimitToo() {
        let paragraph = String(repeating: "क्षि मोर ", count: 600) // 5,400 UTF-16 units, no sentence end
        let finder = PassageFinder(chapters: [ChapterText(chapter: 1, text: [paragraph, paragraph].joined(separator: "\n\n"))])

        let passages = finder.best(for: "मोर", reachedChapter: 1, limit: 10)
        #expect(!passages.isEmpty)
        #expect(passages.allSatisfy { $0.text.utf16Length <= ServerLimits.passage })
    }

    @Test func neverMoreThanTheServerTakes() {
        let book = (1...30).map { "Paragraph \($0) about the moor. " + String(repeating: "The fire was low. ", count: 50) }
        let finder = PassageFinder(chapters: [ChapterText(chapter: 1, text: book.joined(separator: "\n\n\n\n"))])
        #expect(finder.best(for: "moor", reachedChapter: 1, limit: 50).count <= ServerLimits.passages)
    }

    @Test func neighboursBecomeOnePassage() {
        let finder = PassageFinder(chapters: [ChapterText(chapter: 1, text: [
            String(repeating: "Holmes looked at the stick. ", count: 30),
            String(repeating: "Watson looked at the stick too. ", count: 30) + "Then it rained.",
            String(repeating: "Nothing else happened that day. ", count: 30),
        ].joined(separator: "\n\n"))])
        #expect(finder.count == 3)

        let passages = finder.best(for: "stick", reachedChapter: 1)
        #expect(passages.count == 1)
        #expect(passages.first?.text.contains("Holmes") == true)
        #expect(passages.first?.text.contains("Watson") == true)
    }

    // MARK: The story so far

    @Test(arguments: 1...5)
    func overviewSpreadsOverReachedChaptersOnly(reached: Int) {
        let passages = Self.finder.overview(reachedChapter: reached)
        #expect(!passages.isEmpty)
        #expect(passages.count <= PassageFinder.defaultLimit)
        #expect(passages.allSatisfy { $0.chapter <= reached })
        #expect(passages.map(\.chapter) == passages.map(\.chapter).sorted())
        // From the start of the book to the end of the reached chapter.
        #expect(passages.first?.chapter == 1)
        #expect(passages.last?.text.contains("Paragraph 6 of chapter \(reached).") == true)
        for later in (reached + 1)..<Self.secret.count {
            #expect(!passages.contains { $0.text.contains(Self.secret[later]) })
        }
    }

    @Test func overviewOfAShortBookIsTheWholeBook() {
        let finder = PassageFinder(chapters: [ChapterText(chapter: 1, text: "Mira lit the lantern.")])
        #expect(finder.overview(reachedChapter: 1) == [BookPassage(chapter: 1, text: "Mira lit the lantern.")])
        #expect(finder.overview(reachedChapter: 0).isEmpty)
    }

    // MARK: The selected line

    @Test func selectedLinesPassageIsAlwaysSent() {
        // Chapter 5 talks about the stick most, but the line is in Chapter 1.
        let line = BookPassage(chapter: 1, text: "Paragraph 3 of chapter 1.  The stick\nlay on the table.")
        let passages = Self.finder.best(for: "stick", reachedChapter: 5, keeping: line, limit: 2)
        #expect(passages.count == 2)
        #expect(passages.first?.text.contains("Paragraph 3 of chapter 1.") == true)
    }

    @Test func selectedLineFindsItsPassageEvenWithNoSearchWords() {
        let line = BookPassage(chapter: 2, text: "Paragraph 4 of chapter 2.")
        let passages = Self.finder.best(for: "Why?", reachedChapter: 2, keeping: line)
        #expect(passages.count == 1)
        #expect(passages.first?.text.contains("Paragraph 4 of chapter 2.") == true)
    }

    @Test func selectedLineFromALaterChapterIsNotKept() {
        let line = BookPassage(chapter: 4, text: "Paragraph 1 of chapter 4.")
        #expect(Self.finder.best(for: "Why?", reachedChapter: 3, keeping: line).isEmpty)
    }

    @Test func plainWordsMatchTheBooksForms() {
        #expect(PassageFinder.words(in: "Mortimer’s sticks") == PassageFinder.words(in: "mortimer stick"))
        #expect(PassageFinder.words(in: "Who is the Baskerville?") == ["baskerville"])
    }
}
