import Foundation
import Testing
@testable import KittyReads

// Ticket 3.7: the chapter list and the header show the chapters as the book counts them
// (`BookChapters.listed`), while the rest of the app keeps counting files (`chapters`).
// `ChapterPlanner` finds them from the contents, sure or not; a plan it is sure of, or
// the AI's, feeds `listed`. Layouts seen in real Gutenberg EPUBs, with shorter file names.

private let license = BookChapters.Entry(title: "THE FULL PROJECT GUTENBERG™ LICENSE", href: "license.xhtml#pg-footer-heading")

private func pick(_ href: String, _ name: String = "") -> ChapterPlan.Pick { .init(href: href, name: name) }

/// Pride and Prejudice (1342): Chapters I to III in the title page's file, IV and V in the next,
/// with picture captions glued in front of some titles.
private let packedContents: [BookChapters.Entry] = [
    .init(title: "PRIDE. and PREJUDICE", href: "h-0.xhtml#title"),
    .init(title: "Chapter I.", href: "h-0.xhtml#c1"),
    .init(title: "I hope Mr. Bingley will like it. CHAPTER II.", href: "h-0.xhtml#c2"),
    .init(title: "CHAPTER III.", href: "h-0.xhtml#c3"),
    .init(title: "Piling up the fire. CHAPTER IV.", href: "h-1.xhtml#c4"),
    .init(title: "Covering a screen. CHAPTERV.", href: "h-1.xhtml#c5"),
    license,
]
private let packedFiles = ["wrap.xhtml", "h-0.xhtml", "h-1.xhtml", "license.xhtml"]
private let packed = BookChapters(
    readingOrder: packedFiles,
    tableOfContents: packedContents,
    bookTitle: "Pride and Prejudice",
    plan: ChapterPlan(picks: ["h-0.xhtml#c1", "h-0.xhtml#c2", "h-0.xhtml#c3", "h-1.xhtml#c4", "h-1.xhtml#c5"].map { pick($0) },
                      source: .rules)
)

/// A page with a heading and some text per section: `(id, heading, words of text)`.
/// Each word is "word", 4 letters.
private func page(_ sections: [(String, String, Int)], links: Int = 0) -> String {
    let body = sections.map { id, heading, words in
        #"<h2 id="\#(id)">\#(heading)</h2><p>\#(String(repeating: "word ", count: words))</p>"#
    }.joined()
    let list = links > 0 ? "<ul>" + String(repeating: #"<li><a href="x.xhtml">Chapter linked</a></li>"#, count: links) + "</ul>" : ""
    return "<html><head><title>T</title></head><body>\(list)\(body)</body></html>"
}

/// Plans a book whose files are each one `page`.
private func plan(_ files: [(String, String)], _ contents: [BookChapters.Entry]) -> ChapterPlanner {
    ChapterPlanner(readingOrder: files.map(\.0), tableOfContents: contents,
                   pages: Dictionary(uniqueKeysWithValues: files.map { ($0.0, PageText(xhtml: $0.1)) }))
}

/// A title page, then Chapters I to V, one file each.
private func simpleBook(words: [Int] = [1500, 1400, 1600, 1500, 1300]) -> ([(String, String)], [BookChapters.Entry]) {
    let roman = ["I", "II", "III", "IV", "V", "VI"]
    var files = [("title.xhtml", page([("t", "A Book", 20)]))]
    var contents = [BookChapters.Entry(title: "A Book", href: "title.xhtml#t")]
    for (n, count) in words.enumerated() {
        files.append(("c\(n).xhtml", page([("c", "CHAPTER \(roman[n])", count)])))
        contents.append(.init(title: "CHAPTER \(roman[n]). Name \(n + 1)", href: "c\(n).xhtml#c"))
    }
    files.append(("license.xhtml", page([("pg-footer-heading", "License", 3000)])))
    contents.append(license)
    return (files, contents)
}

/// Ticket 3.7.1: the book's own heading, for a chapter with no name.
struct ChapterHeadingTests {
    @Test func aPictureCaptionInFrontIsLeftOut() {
        #expect(packed.listed.map(\.name) == ["", "", "", "", ""])
        #expect(packed.listed.map(\.heading) == ["Chapter I.", "CHAPTER II.", "CHAPTER III.", "CHAPTER IV.", "CHAPTERV."])
    }

    @Test func aGroupAtTheSamePlaceIsNotTheHeading() {
        let chapters = BookChapters(
            readingOrder: ["a.xhtml"],
            tableOfContents: [.init(title: "PART I", href: "a.xhtml#c",
                                    children: [.init(title: "CHAPTER I.", href: "a.xhtml#c")])],
            bookTitle: nil,
            plan: ChapterPlan(picks: [pick("a.xhtml#c")], source: .rules)
        )
        #expect(chapters.listed.map(\.heading) == ["CHAPTER I."])
    }

    @Test(arguments: ["STAVE ONE.", "II.", "THE SECOND BOOK", "Chapter 2. The Curse", ""])
    func otherTitlesStayAsWritten(title: String) {
        #expect(BookChapters.heading(fromTitle: title) == title)
    }
}

struct ChapterPlannerTests {
    @Test func aNumberedRunIsSure() {
        let (files, contents) = simpleBook()
        let planner = plan(files, contents)
        #expect(planner.sure, "\(planner.checks)")
        #expect(planner.plan.source == .rules)
        #expect(planner.plan.picks.map(\.href) == ["c0.xhtml#c", "c1.xhtml#c", "c2.xhtml#c", "c3.xhtml#c", "c4.xhtml#c"])
        #expect(planner.plan.picks.map(\.name) == ["Name 1", "Name 2", "Name 3", "Name 4", "Name 5"])
    }

    @Test func chaptersPackedInOneFileAreSure() {
        let files = [
            ("wrap.xhtml", page([("w", "Cover", 5)])),
            ("h-0.xhtml", page([("title", "PRIDE", 30), ("c1", "Chapter I.", 900), ("c2", "CHAPTER II.", 800), ("c3", "CHAPTER III.", 700)])),
            ("h-1.xhtml", page([("c4", "CHAPTER IV.", 900), ("c5", "CHAPTER V.", 1000)])),
            ("license.xhtml", page([("pg-footer-heading", "License", 3000)])),
        ]
        let planner = plan(files, packedContents)
        #expect(planner.sure, "\(planner.checks)")
        #expect(planner.plan.picks.map(\.href) == ["h-0.xhtml#c1", "h-0.xhtml#c2", "h-0.xhtml#c3", "h-1.xhtml#c4", "h-1.xhtml#c5"],
                "a caption glued before the number doesn't break the run")
        #expect(planner.plan.picks.allSatisfy { $0.name.isEmpty })
    }

    @Test func aRunThatDoesNotStartAtOneIsNotSure() {
        var (files, contents) = simpleBook()
        files.remove(at: 1)
        contents.remove(at: 1) // Chapter I is missing: Pride and Prejudice's contents start late.
        let planner = plan(files, contents)
        #expect(!planner.sure)
        #expect(planner.checks.first { $0.name == "gaps" }?.ok == false)
        #expect(planner.plan.source == .notSure)
        #expect(planner.plan.picks.isEmpty, "the list shows the files until the AI answers")
        #expect(planner.plan.lines == planner.lines)
        #expect(planner.plan.hrefs == planner.hrefs)
    }

    @Test func aLongEntryOutsideTheRunIsNotSure() {
        var (files, contents) = simpleBook()
        files.insert(("interlude.xhtml", page([("i", "An Interlude", 600)])), at: 3)
        contents.insert(.init(title: "An Interlude", href: "interlude.xhtml#i"), at: 3)
        let planner = plan(files, contents)
        #expect(planner.checks.first { $0.name == "left out" }?.ok == false)
        #expect(!planner.sure)
    }

    @Test func aTinyChapterIsNotSure() {
        let (files, contents) = simpleBook(words: [1500, 1400, 40, 1500, 1300])
        let planner = plan(files, contents)
        #expect(planner.checks.first { $0.name == "size" }?.ok == false)
        #expect(!planner.sure)
    }

    @Test func aContentsPageOfLinksBeforeTheRunIsFine() {
        var (files, contents) = simpleBook()
        files.insert(("toc.xhtml", page([("toc", "Contents", 0)], links: 200)), at: 1)
        contents.insert(.init(title: "Contents", href: "toc.xhtml#toc"), at: 1)
        #expect(plan(files, contents).sure)
    }

    @Test func aPrefaceBeforeTheRunIsNotSure() {
        var (files, contents) = simpleBook()
        files.insert(("preface.xhtml", page([("p", "Preface", 800)])), at: 1)
        contents.insert(.init(title: "Preface", href: "preface.xhtml#p"), at: 1)
        let planner = plan(files, contents)
        #expect(!planner.sure, "the AI decides whether the preface is a chapter")
        #expect(planner.lines.map(\.title).contains("Preface"))
    }

    @Test func aShortPrologueBeforeTheRunIsNotSure() {
        // Like Carmilla's prologue: about 1,000 letters, listed before Chapter I.
        var (files, contents) = simpleBook()
        files.insert(("prologue.xhtml", page([("p", "Prologue", 200)])), at: 1)
        contents.insert(.init(title: "Prologue", href: "prologue.xhtml#p"), at: 1)
        #expect(!plan(files, contents).sure)
    }

    @Test func numberedEntriesInAnotherFormatWithTextAreNotSure() {
        // Like the Divine Comedy: Inferno's cantos I-IV, then Purgatorio's cantos I-III.
        var files: [(String, String)] = []
        var contents: [BookChapters.Entry] = []
        for (part, count) in [("Inferno", 4), ("Purgatorio", 3)] {
            var under: [BookChapters.Entry] = []
            for (n, roman) in ["I", "II", "III", "IV"].prefix(count).enumerated() {
                let file = "\(part)-\(n).xhtml"
                files.append((file, page([("c", "\(part): Canto \(roman)", 1200)])))
                under.append(.init(title: "\(part): Canto \(roman)", href: "\(file)#c"))
            }
            contents.append(.init(title: part.uppercased(), href: under[0].href, children: under))
        }
        let planner = plan(files, contents)
        #expect(planner.run.count == 4)
        #expect(planner.checks.first { $0.name == "left out" }?.ok == false)
        #expect(!planner.sure)
    }

    @Test func chapterNumbersMayStartAgainInEachBook() {
        var files: [(String, String)] = []
        var contents: [BookChapters.Entry] = []
        for book in ["ONE", "TWO"] {
            var under: [BookChapters.Entry] = []
            for (n, roman) in ["I", "II", "III"].enumerated() {
                let file = "b\(book)-\(n).xhtml"
                files.append((file, page([("c", "CHAPTER \(roman)", 1200)])))
                under.append(.init(title: "CHAPTER \(roman)", href: "\(file)#c"))
            }
            contents.append(.init(title: "BOOK \(book)", href: under[0].href, children: under))
        }
        let planner = plan(files, contents)
        #expect(planner.sure, "\(planner.checks)")
        #expect(planner.plan.picks.count == 6)
    }

    @Test func theAIGetsTheContentsButNoText() {
        let (files, contents) = simpleBook()
        let lines = plan(files, contents).lines
        #expect(lines.map(\.id) == Array(0..<6), "the license and what follows are left out")
        #expect(lines[1] == ChapterPlanner.Line(id: 1, title: "CHAPTER I. Name 1", level: 0, file: 1, words: 1502,
                                                at: lines[1].at))
        #expect(lines.map(\.at) == lines.map(\.at).sorted())
    }

    @Test func numbersAtTheStartOfATitle() {
        func read(_ title: String) -> String? {
            ChapterPlanner.numbered(title).map { "\($0.prefix)|\($0.style)|\($0.value)|\($0.rest)" }
        }
        #expect(read("CHAPTER XI. The Name") == "chapter|roman|11|The Name")
        #expect(read("Letter 4") == "letter|arabic|4|")
        #expect(read("STAVE ONE.") == "stave|word|1|")
        #expect(read("Phase the First: The Maiden") == "phase the|ordinal|1|The Maiden")
        #expect(read("II. The Curse") == "|roman|2|The Curse")
        #expect(read("Chapter Twenty-One") == "chapter|word|21|")
        #expect(read("Chapter twenty one. Home") == "chapter|word|21|Home")
        #expect(read("I Remember") == nil, "a number alone needs a mark after it")
        #expect(read("1984") == nil)
        #expect(read("Preface") == nil)
        let inside = ChapterPlanner.numberedInside("Piling up the fire. CHAPTER IV.", prefix: "chapter", style: "roman")
        #expect(inside?.value == 4)
        #expect(ChapterPlanner.numberedInside("Covering a screen. CHAPTERV.", prefix: "chapter", style: "roman")?.value == 5)
        #expect(ChapterPlanner.numberedInside("The chapters of my life", prefix: "chapter", style: "roman") == nil)
    }
}

struct PageTextTests {
    @Test func countsTheTextOfTheBodyOnly() {
        let text = PageText(xhtml: """
            <html><head><title>Skip me</title><style>p { color: red }</style></head>
            <body><p id="a">Hello <a href="#x">world</a></p><!-- a note --><script>var x = 1</script>
            <p id="b" class='x'>caf&#233; &mdash; ok</p></body></html>
            """)
        #expect(text.total == PageText.Mark(letters: 16, links: 5, words: 4))
        #expect(text.mark(at: "p.xhtml#b") == PageText.Mark(letters: 10, links: 5, words: 2))
        #expect(text.mark(at: "p.xhtml#a") == PageText.Mark())
        #expect(text.mark(at: "p.xhtml") == PageText.Mark(), "no fragment: the top of the page")
        #expect(text.mark(at: "p.xhtml#missing") == PageText.Mark())
    }
}

struct PrintedContentsTests {
    @Test func readsTheContentsPageAsLines() {
        let page = """
            <body><h1>A CHRISTMAS CAROL</h1><p>Dedication text.</p>
            <h2 class="toc">Contents</h2>
            <table><tr><td><a href="#s1">STAVE ONE.</a></td><td>Marley&#8217;s Ghost</td></tr>
            <tr><td><a href="#s2">STAVE TWO.</a></td><td>The First of the Three Spirits &amp; more</td></tr></table>
            <p>THE   END<br/>of contents</p>
            <h3>Not a stop: a smaller heading</h3>
            <h2 id="s1">STAVE ONE.</h2><p>Marley was dead: to begin with.</p></body>
            """
        #expect(PrintedContents.text(in: page) == """
            STAVE ONE. Marley’s Ghost
            STAVE TWO. The First of the Three Spirits & more
            THE END
            of contents
            Not a stop: a smaller heading
            """)
    }

    @Test func noContentsHeadingGivesNothing() {
        #expect(PrintedContents.text(in: "<body><h2>Chapter I</h2><p>Text.</p></body>") == nil)
        #expect(PrintedContents.text(in: "<body><h2>Contents of the Drawer</h2><p>Text.</p></body>") == nil)
        #expect(PrintedContents.text(in: ["<body><p>Title</p></body>", "<body><h3>CONTENTS.</h3><p>I. One</p></body>"]) == "I. One")
    }

    @Test func aLongPageIsCutAtALine() {
        let rows = (1...2000).map { "<p>CHAPTER \($0). A title long enough</p>" }.joined()
        let text = PrintedContents.text(in: "<body><h2>Contents</h2>\(rows)</body>")
        #expect(text?.utf16.count ?? 0 <= ServerLimits.printedContents)
        #expect(text?.hasPrefix("CHAPTER 1. A title long enough\nCHAPTER 2.") == true)
        #expect(text?.hasSuffix("A title long enough") == true)
    }
}

struct ChapterPlanStoreTests {
    private let store = ChapterPlanStore(folder: URL.temporaryDirectory
        .appending(path: "ChapterPlanStoreTests-\(UUID().uuidString)", directoryHint: .isDirectory))
    private let contents = BookContents(readingOrder: packedFiles, tableOfContents: packedContents, title: "Pride and Prejudice")

    @Test func aSavedPlanComesBackForTheSameBook() throws {
        let plan = ChapterPlan(picks: [pick("h-0.xhtml#c1", "One")], source: .ai)
        #expect(store.plan(for: "gutenberg-1342", contents: contents) == nil)
        try store.save(plan, for: "gutenberg-1342", contents: contents)
        #expect(store.plan(for: "gutenberg-1342", contents: contents) == plan)
        #expect(store.saved("gutenberg-1342") != nil)
        let notSure = ChapterPlan(picks: [], source: .notSure)
        try store.save(notSure, for: "own-1", contents: contents)
        #expect(store.plan(for: "own-1", contents: contents) == notSure, "kept, so the rules don't run again")
    }

    @Test func aPlanForOtherContentsIsNotUsed() throws {
        try store.save(ChapterPlan(picks: [pick("h-0.xhtml#c1")], source: .rules), for: "gutenberg-1342", contents: contents)
        let other = BookContents(readingOrder: packedFiles, tableOfContents: Array(packedContents.dropFirst()), title: "Pride and Prejudice")
        #expect(other.key != contents.key)
        #expect(store.plan(for: "gutenberg-1342", contents: other) == nil)
    }
}

struct ChapterFinderTests {
    private let folder = URL.temporaryDirectory
        .appending(path: "ChapterFinderTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let lines = [
        ChapterPlanner.Line(id: 0, title: "Contents", level: 0, file: 0, words: 40, at: 0),
        ChapterPlanner.Line(id: 1, title: "STAVE ONE. MARLEY'S GHOST.", level: 0, file: 1, words: 6000, at: 10),
        ChapterPlanner.Line(id: 2, title: "STAVE TWO. THE FIRST OF THE THREE SPIRITS.", level: 0, file: 2, words: 6000, at: 300),
    ]
    private let hrefs = ["toc.xhtml", "s1.xhtml#a", "s2.xhtml#b"]

    private func found(_ chapters: [(Int, String)]) -> [ChapterReply.Chapter] {
        chapters.map { ChapterReply.Chapter(id: $0.0, name: $0.1) }
    }

    /// With an "AFTERWORD" after the staves.
    private var fourLines: [ChapterPlanner.Line] {
        lines + [ChapterPlanner.Line(id: 3, title: "AFTERWORD", level: 0, file: 3, words: 900, at: 950)]
    }
    private var fourHrefs: [String] { hrefs + ["s3.xhtml"] }

    /// The planner's own list: the two staves, with the Afterword open for the AI.
    private func draft(standsAlone: Bool = true) -> ChapterPlanner.Draft {
        ChapterPlanner.Draft(chapters: [1, 2, 3], open: [3], never: [0], nested: [],
                             names: ["", "MARLEY'S GHOST.", "THE FIRST OF THE THREE SPIRITS.", "AFTERWORD"],
                             standsAlone: standsAlone, same: [0, 1, 2, 3], own: [0, 30000, 30000, 4000])
    }

    @Test func anAnswerOnlySettlesTheOpenEntriesAndNamesComeFromTheBook() {
        let without = ChapterPlan(ai: found([(1, "Invented"), (2, "")]), lines: fourLines, hrefs: fourHrefs, draft: draft())
        #expect(without?.source == .ai)
        #expect(without?.picks == [pick("s1.xhtml#a", "MARLEY'S GHOST."), pick("s2.xhtml#b", "THE FIRST OF THE THREE SPIRITS.")],
                "the open Afterword is out when the answer leaves it out; the AI's names are not used")
        let with = ChapterPlan(ai: found([(0, ""), (1, ""), (2, ""), (3, "")]), lines: fourLines, hrefs: fourHrefs, draft: draft())
        #expect(with?.picks.map(\.href) == ["s1.xhtml#a", "s2.xhtml#b", "s3.xhtml"],
                "the open Afterword is in when listed; the contents page never is")
    }

    @Test func aBadAnswerIsNotUsed() {
        let d = draft()
        #expect(ChapterPlan(ai: found([(2, ""), (1, "")]), lines: fourLines, hrefs: fourHrefs, draft: d) == nil, "out of order")
        #expect(ChapterPlan(ai: found([(1, ""), (7, "")]), lines: fourLines, hrefs: fourHrefs, draft: d) == nil, "no such entry")
        #expect(ChapterPlan(ai: found([(0, ""), (3, "")]), lines: fourLines, hrefs: fourHrefs, draft: d) == nil,
                "about another book: fewer than half of the sure chapters")
        #expect(ChapterPlan(ai: [], lines: fourLines, hrefs: fourHrefs, draft: d) == nil)
    }

    /// PR #6 review: a draft that doesn't fit the lines gives no plan, and never crashes.
    @Test func aDraftThatDoesNotFitGivesNoPlan() {
        var far = draft()
        far.chapters = [1, 2, 9]
        #expect(ChapterPlan(ai: found([(1, ""), (2, "")]), lines: fourLines, hrefs: fourHrefs, draft: far) == nil)
        var short = draft()
        short.names = ["", "MARLEY'S GHOST."]
        #expect(ChapterPlan(ai: found([(1, ""), (2, "")]), lines: fourLines, hrefs: fourHrefs, draft: short) == nil)
        var bent = draft()
        bent.same = [0, 1, 12, 3]
        #expect(ChapterPlan(ai: found([(1, ""), (2, "")]), lines: fourLines, hrefs: fourHrefs, draft: bent) == nil)
    }

    @Test func withNoDraftTheAnswerIsTheListWithoutWhatIsNeverAChapter() {
        var none = draft()
        none.chapters = []
        let plan = ChapterPlan(ai: found([(0, ""), (1, ""), (2, "")]), lines: fourLines, hrefs: fourHrefs, draft: none)
        #expect(plan?.picks.map(\.href) == ["s1.xhtml#a", "s2.xhtml#b"])
    }

    @Test func aNotSureBookShowsTheDraftUntilTheAIsAnswerIsRefused() {
        var plan = ChapterPlan(picks: [], source: .notSure, lines: fourLines, hrefs: fourHrefs, draft: draft())
        #expect(plan.shown.source == .draft)
        #expect(plan.shown.picks.map(\.href) == ["s1.xhtml#a", "s2.xhtml#b", "s3.xhtml"])
        plan.aiFailed = true
        #expect(plan.shown.source == .draft, "a bad answer: still the draft")
        plan.aiRefused = true
        #expect(plan.shown == plan, "a refused answer: the files")
        let alone = ChapterPlan(picks: [], source: .notSure, lines: fourLines, hrefs: fourHrefs, draft: draft(standsAlone: false))
        #expect(alone.shown == alone, "a draft that can't stand alone: the files")
        let rules = ChapterPlan(picks: [pick("a.xhtml")], source: .rules)
        #expect(rules.shown == rules)
    }

    @Test func asksOnlyForABookTheRulesWereNotSureOf() async throws {
        let store = ChapterPlanStore(folder: folder)
        let server = FakeBackend()
        await server.setReply(for: "find-chapters",
                              data: Data(#"{"chapters":[{"id":1,"name":"MARLEY'S GHOST."},{"id":2,"name":""}]}"#.utf8))
        let finder = ChapterFinder(server: server, plans: store)
        try store.save(ChapterPlan(picks: [pick("a.xhtml")], source: .rules), for: "gutenberg-1", contentsKey: "k")
        #expect(await finder.find(for: "gutenberg-1") == nil)
        #expect(await finder.find(for: "gutenberg-2") == nil, "nothing saved yet")
        #expect(await server.calls.isEmpty)

        try store.save(ChapterPlan(picks: [], source: .notSure, lines: lines, hrefs: hrefs), for: "gutenberg-46", contentsKey: "k")
        let plan = await finder.find(for: "gutenberg-46")
        #expect(plan?.picks.map(\.href) == ["s1.xhtml#a", "s2.xhtml#b"])
        #expect(store.saved(for: "gutenberg-46")?.plan == plan)
        #expect(store.saved(for: "gutenberg-46")?.contentsKey == "k")
        let sent = try #require(await server.sentBodies.first?.body)
        let json = try #require(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
        #expect(json["book"] as? String == "gutenberg-46")
        #expect((json["entries"] as? [[String: Any]])?.count == 3)
        #expect(String(decoding: sent, as: UTF8.self).contains("s1.xhtml") == false, "only the contents go")
        #expect(await finder.find(for: "gutenberg-46") == nil, "asked once")
    }

    @Test func sendsThePrintedContentsPageWhenTheBookHasOne() async throws {
        let store = ChapterPlanStore(folder: folder)
        let server = FakeBackend()
        await server.setReply(for: "find-chapters", data: Data(#"{"chapters":[{"id":1,"name":""}]}"#.utf8))
        var plan = ChapterPlan(picks: [], source: .notSure, lines: lines, hrefs: hrefs)
        plan.printedContents = "STAVE ONE. Marley's Ghost\nSTAVE TWO. The First of the Three Spirits"
        try store.save(plan, for: "gutenberg-46", contentsKey: "k")
        try store.save(ChapterPlan(picks: [], source: .notSure, lines: lines, hrefs: hrefs), for: "gutenberg-47", contentsKey: "k")
        let finder = ChapterFinder(server: server, plans: store)
        _ = await finder.find(for: "gutenberg-46")
        _ = await finder.find(for: "gutenberg-47")
        let bodies = await server.sentBodies.map(\.body)
        try #require(bodies.count == 2)
        let with = try #require(try JSONSerialization.jsonObject(with: bodies[0]) as? [String: Any])
        #expect(with["printed"] as? String == plan.printedContents)
        let without = try #require(try JSONSerialization.jsonObject(with: bodies[1]) as? [String: Any])
        #expect(without["printed"] == nil)
    }

    @Test func anOwnBookIsNotKeptOnTheServer() async throws {
        let store = ChapterPlanStore(folder: folder)
        let server = FakeBackend()
        await server.setReply(for: "find-chapters", data: Data(#"{"chapters":[{"id":1,"name":""}]}"#.utf8))
        try store.save(ChapterPlan(picks: [], source: .notSure, lines: lines, hrefs: hrefs), for: "own-ab12", contentsKey: "k")
        _ = await ChapterFinder(server: server, plans: store).find(for: "own-ab12")
        let sent = try #require(await server.sentBodies.first?.body)
        let json = try #require(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
        #expect(json["book"] == nil)
    }

    @Test func aRefusedAnswerLeavesTheFilesForGood() async throws {
        let store = ChapterPlanStore(folder: folder)
        let server = FakeBackend()
        await server.setReply(for: "find-chapters", data: Data(#"{"chapters":[{"id":3,"name":""}]}"#.utf8))
        try store.save(ChapterPlan(picks: [], source: .notSure, lines: fourLines, hrefs: fourHrefs, draft: draft()),
                       for: "gutenberg-46", contentsKey: "k")
        let finder = ChapterFinder(server: server, plans: store)
        #expect(await finder.find(for: "gutenberg-46") == nil)
        #expect(store.saved(for: "gutenberg-46")?.plan.aiFailed == true)
        #expect(store.saved(for: "gutenberg-46")?.plan.aiRefused == true)
        #expect(await finder.find(for: "gutenberg-46") == nil)
        #expect(await server.calls.count == 1, "not asked again")
    }

    @Test func aBadAnswerTwiceKeepsTheDraftAndIsNotAskedAgain() async throws {
        let store = ChapterPlanStore(folder: folder)
        let server = FakeBackend()
        await server.setReplies(for: "find-chapters", [.failure(AppError.badReply)])
        try store.save(ChapterPlan(picks: [], source: .notSure, lines: fourLines, hrefs: fourHrefs, draft: draft()),
                       for: "gutenberg-46", contentsKey: "k")
        #expect(await ChapterFinder(server: server, plans: store).find(for: "gutenberg-46") == nil)
        let saved = try #require(store.saved(for: "gutenberg-46")?.plan)
        #expect(saved.aiFailed == true)
        #expect(saved.aiRefused == nil)
        #expect(saved.shown.source == .draft)
    }

    @Test func aPlanFromAnOlderPlannerIsNotSent() async throws {
        let folder = folder
        let store = ChapterPlanStore(folder: folder)
        let server = FakeBackend()
        try store.save(ChapterPlan(picks: [], source: .notSure, lines: lines, hrefs: hrefs), for: "gutenberg-46", contentsKey: "k")
        let file = folder.appending(path: "gutenberg-46.plan.json")
        let old = try String(contentsOf: file, encoding: .utf8)
            .replacingOccurrences(of: "\"planner\":\(ChapterPlanner.version)", with: "\"planner\":3")
        try old.write(to: file, atomically: true, encoding: .utf8)
        #expect(store.saved(for: "gutenberg-46")?.planner == 3)
        #expect(await ChapterFinder(server: server, plans: store).find(for: "gutenberg-46") == nil)
        #expect(await server.calls.isEmpty)
    }

    @Test func noAnswerNowIsAskedAgainLater() async throws {
        let store = ChapterPlanStore(folder: folder)
        let server = FakeBackend()
        await server.setReplies(for: "find-chapters", [.failure(AppError.server(status: 429))])
        try store.save(ChapterPlan(picks: [], source: .notSure, lines: lines, hrefs: hrefs), for: "gutenberg-46", contentsKey: "k")
        #expect(await ChapterFinder(server: server, plans: store).find(for: "gutenberg-46") == nil)
        #expect(store.saved(for: "gutenberg-46")?.plan.aiFailed == nil)
    }
}

struct ListedChaptersTests {
    @Test func aBookWithNoPlanListsItsFiles() {
        let chapters = FakeBookOpener.sampleChapters
        #expect(chapters.listed.map(\.name) == chapters.chapters.map(\.name))
        #expect(chapters.listed.map(\.startFile) == chapters.chapters.map(\.startFile))
        #expect(chapters.listed.map(\.href) == ["ch1.xhtml", "ch2.xhtml", "ch3.xhtml"], "each file's start, as before")
        let unsure = BookChapters(readingOrder: packedFiles, tableOfContents: packedContents, bookTitle: "Pride and Prejudice",
                                  plan: ChapterPlan(picks: [], source: .notSure))
        #expect(unsure.listed.count == unsure.count)
    }

    @Test func aPlanThatDoesNotFitTheBookIsNotUsed() {
        let chapters = BookChapters(readingOrder: packedFiles, tableOfContents: packedContents, bookTitle: "Pride and Prejudice",
                                    plan: ChapterPlan(picks: [pick("h-0.xhtml#c1"), pick("gone.xhtml#c2")], source: .ai))
        #expect(chapters.listed.count == chapters.count)
    }

    @Test func eachChapterInAPackedFileIsListed() {
        #expect(packed.listed.count == 5)
        #expect(packed.listed.allSatisfy { $0.name.isEmpty }, "numbers alone have no name")
        // The files are still counted as before.
        #expect(packed.count == 2)
        #expect(packed.chapter(ofListed: 3) == 1)
        #expect(packed.chapter(ofListed: 4) == 2)
        #expect(packed.lastListed(throughChapter: 1) == 3)
        #expect(packed.listedReached(byChapter: 2) == 4)
    }

    @Test func thePlaceInAPackedFilePicksTheChapter() {
        #expect(packed.listedStarts(in: "h-0.xhtml") == ["c1", "c2", "c3"])
        #expect(packed.listedChapter(at: "h-0.xhtml", passed: 0) == 1) // the title page counts as Chapter 1
        #expect(packed.listedChapter(at: "h-0.xhtml", passed: 2) == 2)
        #expect(packed.listedChapter(at: "h-1.xhtml", passed: 2) == 5)
        #expect(packed.listedChapter(at: "h-1.xhtml", passed: nil) == 4)
        #expect(packed.listedChapter(at: "license.xhtml", passed: nil) == 5)
    }

    @Test func progressSavedBeforeHasNoListedChapter() throws {
        let old = #"{"reached":3,"open":2,"finished":2}"#
        var progress = try JSONDecoder().decode(ChapterProgress.self, from: Data(old.utf8))
        #expect(progress.listedOpen == nil)
        #expect(progress.reached == 3)
        let raised = progress.show(listed: 7)
        let movedBack = progress.show(listed: 4)
        #expect(raised && movedBack)
        #expect(progress.listedOpen == 4)
        #expect(progress.listedReached == 7, "it only goes up")
        let again = try JSONDecoder().decode(ChapterProgress.self, from: JSONEncoder().encode(progress))
        #expect(again == progress)
    }
}

// MARK: - The reader

private func spot(_ file: String, _ progression: Double = 0.1) -> ReadingPlace {
    ReadingPlace(href: file, locator: #"{"href":"\#(file)","type":"application/xhtml+xml","locations":{"progression":\#(progression)}}"#)
}

@MainActor
struct ListedChaptersReaderTests {
    private let folder = URL.temporaryDirectory
        .appending(path: "ListedChaptersTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func model(_ chapters: BookChapters) -> ReaderModel {
        ReaderModel(
            book: FakeBookOpener.sampleBook,
            opener: FakeBookOpener(chapters: chapters),
            places: ReadingPlaceStore(folder: folder),
            chapterStore: ChapterProgressStore(folder: folder)
        )
    }

    /// Uday's case: three chapters in one file. Reading the third, the header says so.
    @Test func threeChaptersInOneFileShowInTheHeader() async {
        let chapters = BookChapters(
            readingOrder: ["h-0.xhtml", "h-1.xhtml", "license.xhtml"],
            tableOfContents: [
                .init(title: "Three Short Ones", href: "h-0.xhtml#a"),
                .init(title: "I", href: "h-1.xhtml#c1"),
                .init(title: "II", href: "h-1.xhtml#c2"),
                .init(title: "III", href: "h-1.xhtml#c3"),
                license,
            ],
            bookTitle: "Three Short Ones",
            plan: ChapterPlan(picks: [pick("h-1.xhtml#c1"), pick("h-1.xhtml#c2"), pick("h-1.xhtml#c3")], source: .rules)
        )
        let reader = model(chapters)
        await reader.open()
        reader.moved(to: spot("h-1.xhtml", 0.1))
        #expect(reader.chapterText == "Chapter 1 of 3")
        reader.passedListed(3, in: "h-1.xhtml")
        #expect(reader.chapterText == "Chapter 3 of 3")
        #expect(reader.currentChapter == 1, "the file is still one chapter underneath")
        reader.moved(to: spot("h-1.xhtml", 0.9))
        #expect(reader.chapterText == "Chapter 3 of 3", "it keeps what the page said for this file")
    }

    @Test func laterChaptersInTheFileKeepTheirNamesHidden() async {
        let chapters = BookChapters(
            readingOrder: ["h-0.xhtml", "h-1.xhtml", "license.xhtml"],
            tableOfContents: [
                .init(title: "Little Women", href: "h-0.xhtml#a"),
                .init(title: "Contents", href: "h-0.xhtml#b"),
                .init(title: "I. Playing Pilgrims.", href: "h-1.xhtml#c1"),
                .init(title: "II. A Merry Christmas.", href: "h-1.xhtml#c2"),
                .init(title: "III. The Laurence Boy.", href: "h-1.xhtml#c3"),
                license,
            ],
            bookTitle: "Little Women",
            plan: ChapterPlan(picks: [pick("h-1.xhtml#c1", "Playing Pilgrims."), pick("h-1.xhtml#c2", "A Merry Christmas."),
                                      pick("h-1.xhtml#c3", "The Laurence Boy.")], source: .ai)
        )
        let reader = model(chapters)
        await reader.open()
        reader.moved(to: spot("h-1.xhtml"))
        reader.passedListed(2, in: "h-1.xhtml")
        let rows = reader.chapterRows
        #expect(rows.map(\.state) == [.read, .current, .later])
        #expect(rows.map(\.name) == ["Playing Pilgrims.", "A Merry Christmas.", nil])

        // A later row asks first, and counts in the list's numbers.
        let offer = reader.skipOffer(for: 3)
        #expect(offer?.title == "Go to Chapter 3?")
        #expect(offer?.stayButton == "Stay on Chapter 2")
        #expect(reader.skipOffer(for: 1) == nil)

        reader.go(toListed: 3)
        #expect(reader.jump?.link == "h-1.xhtml#c3")
        #expect(reader.chapterText == "Chapter 3 of 3")
        #expect(reader.chapterRows.allSatisfy { $0.name != nil })
    }

    /// PR #6 review: ten chapters in one file, opened at 90% of it before the page has said
    /// where. A guess from how far in said Chapter 10, raised the furthest chapter for good,
    /// and every name showed, even after the page said Chapter 2.
    @Test func aGuessNeverShowsTheNamesOfLaterChapters() async {
        let ids = (1...10).map { "c\($0)" }
        let chapters = BookChapters(
            readingOrder: ["h-0.xhtml", "h-1.xhtml", "license.xhtml"],
            tableOfContents: [.init(title: "Ten Short Ones", href: "h-0.xhtml#a")]
                + ids.enumerated().map { .init(title: "Chapter \($0.offset + 1). Name \($0.offset + 1)", href: "h-1.xhtml#\($0.element)") }
                + [license],
            bookTitle: "Ten Short Ones",
            plan: ChapterPlan(picks: ids.enumerated().map { pick("h-1.xhtml#\($0.element)", "Name \($0.offset + 1)") },
                              source: .rules)
        )
        let reader = model(chapters)
        await reader.open()

        reader.moved(to: spot("h-1.xhtml", 0.9))
        #expect(reader.reachedListed == 1, "only the file's first chapter is reached by being in it")
        #expect(reader.chapterRows.filter { $0.name != nil }.count == 1)

        reader.passedListed(2, in: "h-1.xhtml")
        #expect(reader.currentListed == 2)
        #expect(reader.reachedListed == 2)
        #expect(reader.chapterRows.map(\.name) == ["Name 1", "Name 2"] + Array(repeating: nil, count: 8))

        // Moving on in the same file keeps what the page said; it never raises the furthest chapter.
        reader.moved(to: spot("h-1.xhtml", 0.95))
        #expect(reader.reachedListed == 2)
        await reader.saved()
        let saved = try? await ChapterProgressStore(folder: folder).progress(for: FakeBookOpener.sampleBook.id)
        #expect(saved?.listedReached == 2)
    }

    @Test func aGuessMovesTheOpenChapterOnly() {
        var progress = ChapterProgress(listedOpen: 3, listedReached: 4)
        let changed = progress.guess(listed: 9, floor: 2)
        #expect(changed)
        #expect(progress.listedOpen == 4, "never past the furthest chapter")
        #expect(progress.listedReached == 4)
        progress.guess(listed: 1, floor: 2)
        #expect(progress.listedOpen == 1)
        #expect(progress.listedReached == 4)
        var fresh = ChapterProgress()
        fresh.guess(listed: 7, floor: 3)
        #expect(fresh.listedOpen == 3, "the floor is reached anyway")
    }

    @Test func theListedChapterIsSavedForHome() async {
        let reader = model(packed)
        await reader.open()
        reader.moved(to: spot("h-1.xhtml"))
        reader.passedListed(2, in: "h-1.xhtml")
        await reader.saved()
        let saved = try? await ChapterProgressStore(folder: folder).progress(for: FakeBookOpener.sampleBook.id)
        #expect(saved?.listedOpen == 5)
        #expect(saved?.open == 2)
    }
}

// MARK: - The reader's files are Readium's

/// For finding the test files.
private final class ListedTestFiles {}

/// PR #6 review: the app's file indexes must be Readium's reading order, also when the plan keeps
/// the "Contents" file because a listed chapter starts in it (The Age of Innocence's shape).
/// They drifted by one: the chapter in "Contents" never showed, and jumps landed one file late.
@MainActor
struct ReaderFilesTests {
    private let store = ChapterPlanStore(folder: URL.temporaryDirectory
        .appending(path: "ReaderFilesTests-\(UUID().uuidString)", directoryHint: .isDirectory))

    /// mystery-book.epub: title page, "Contents", two chapters.
    private func open() async throws -> (OpenedBook, [String]) {
        let file = try #require(Bundle(for: ListedTestFiles.self).url(forResource: "mystery-book", withExtension: "epub"))
        let opened = try await ReadiumBookOpener(plans: store).open(file)
        let publication = try #require(opened.publication)
        return (opened, publication.readingOrder.map { ReadiumBookOpener.href($0.url()) })
    }

    @Test func theAppCountsReadiumsPagesWithAndWithoutTheContentsFile() async throws {
        let (plain, plainPages) = try await open()
        #expect(plainPages == plain.chapters.readerFiles)
        #expect(plainPages.allSatisfy { !$0.hasSuffix("contents.xhtml") }, "no chapter in it: it stays hidden")
        let chapter1 = try #require(plainPages.first { $0.hasSuffix("chapter1.xhtml") })
        let base = String(chapter1.dropLast("chapter1.xhtml".count))
        let saved = try #require(store.saved(for: "mystery-book"))
        func plan(_ first: String) throws {
            try store.save(ChapterPlan(picks: [pick(base + first, "Before"), pick(base + "chapter1.xhtml#ch1", "The Dog"),
                                               pick(base + "chapter2.xhtml#ch2", "The Answer")], source: .ai),
                           for: "mystery-book", contentsKey: saved.contentsKey)
        }

        // A plan with the "Contents" page itself as a chapter: it stays hidden, and is no chapter.
        try plan("contents.xhtml")
        let (shut, shutPages) = try await open()
        #expect(shutPages == shut.chapters.readerFiles)
        #expect(shutPages.count == 3)
        #expect(shut.chapters.listed.map(\.name) == ["The Dog", "The Answer"])

        // A plan with a chapter after the printed contents, in its file: it stays in the reader.
        try plan("contents.xhtml#after")
        let (opened, pages) = try await open()
        #expect(pages.count == 4)
        #expect(pages == opened.chapters.readerFiles)
        #expect(opened.chapters.hiddenFiles.isEmpty)
        // Every listed chapter opens in its own file, the one in "Contents" too.
        #expect(opened.chapters.listed.map { pages[$0.startFile] }
            == opened.chapters.listed.map { String(($0.href ?? "").prefix { $0 != "#" }) })
        #expect(pages[try #require(opened.chapters.listed.first).startFile].hasSuffix("contents.xhtml"))
        // A jump by chapter, like the club's or "Next chapter", lands on that chapter's page.
        #expect(pages[try #require(opened.chapters.chapters.first).startFile].hasSuffix("chapter1.xhtml"))
        #expect(pages[try #require(opened.chapters.chapters.last).startFile].hasSuffix("chapter2.xhtml"))
    }
}

/// PR #6 review: the "Contents" file stays in the reader only for a chapter after the printed
/// contents. A title page in the same file is no chapter, and the page with every name stays hidden.
struct ContentsFileTests {
    private let files = ["cover.xhtml", "h-0.xhtml", "h-1.xhtml", "h-2.xhtml", "license.xhtml"]

    /// The Age of Innocence: Book I's chapters under CONTENTS, Chapter I in its file.
    @Test func aChapterAfterThePrintedContentsKeepsItsFile() {
        let chapters = BookChapters(
            readingOrder: files,
            tableOfContents: [
                .init(title: "The Age of Innocence", href: "h-0.xhtml#title"),
                .init(title: "CONTENTS", href: "h-0.xhtml#contents", children: [
                    .init(title: "I.", href: "h-0.xhtml#c1"),
                    .init(title: "II.", href: "h-1.xhtml#c2"),
                ]),
                .init(title: "III.", href: "h-2.xhtml#c3"),
                license,
            ],
            bookTitle: "The Age of Innocence",
            plan: ChapterPlan(picks: [pick("h-0.xhtml#c1"), pick("h-1.xhtml#c2"), pick("h-2.xhtml#c3")], source: .ai)
        )
        #expect(chapters.hiddenFiles.isEmpty)
        #expect(chapters.listed.map { chapters.readerFiles[$0.startFile] } == ["h-0.xhtml", "h-1.xhtml", "h-2.xhtml"])
    }

    /// The Scarlet Letter (33): the plan's Chapter 1 is the title page, above the printed contents.
    @Test func aTitlePageInTheContentsFileIsNoChapter() {
        let chapters = BookChapters(
            readingOrder: files,
            tableOfContents: [
                .init(title: "The Scarlet Letter", href: "h-0.xhtml#title"),
                .init(title: "Contents", href: "h-0.xhtml#contents"),
                .init(title: "THE CUSTOM-HOUSE", href: "h-1.xhtml#a"),
                .init(title: "I. THE PRISON DOOR", href: "h-2.xhtml#b"),
                license,
            ],
            bookTitle: "The Scarlet Letter",
            plan: ChapterPlan(picks: [pick("h-0.xhtml#title", "The Scarlet Letter"), pick("h-1.xhtml#a", "THE CUSTOM-HOUSE"),
                                      pick("h-2.xhtml#b", "I. THE PRISON DOOR")], source: .ai)
        )
        #expect(chapters.hiddenFiles == ["h-0.xhtml"])
        #expect(chapters.listed.map(\.name) == ["THE CUSTOM-HOUSE", "I. THE PRISON DOOR"])
        #expect(chapters.listed.map(\.number) == [1, 2])
        #expect(chapters.listed.map { chapters.readerFiles[$0.startFile] } == ["h-1.xhtml", "h-2.xhtml"])
    }
}
