import Foundation

/// The chapters a book's list and header show, and who chose them (ticket 3.7, round 5: Fable's two witnesses).
/// Saved on the phone, so each book is planned once.
nonisolated struct ChapterPlan: Codable, Sendable, Equatable {
    nonisolated struct Pick: Codable, Sendable, Equatable {
        /// Where the chapter starts: file#fragment.
        let href: String
        /// Its name without the number, or "" when it has only a number.
        let name: String
    }

    enum Source: String, Codable, Sendable {
        /// `ChapterPlanner` wasn't sure, and the AI hasn't answered: no picks, so the list
        /// shows the book's files, as before.
        case notSure
        /// `ChapterPlanner` was sure.
        case rules
        /// The book's contents went to the AI (`find-chapters`), and its answer was read
        /// against the planner's own draft.
        case ai
        /// `ChapterPlanner` wasn't sure and the AI couldn't answer, but its own list can stand.
        case draft
    }

    let picks: [Pick]
    let source: Source
    /// Only when not sure: the contents entries the AI chooses from, where each one starts,
    /// the book's title, and its printed "Contents" page as text, if it has one.
    var lines: [ChapterPlanner.Line]? = nil
    var hrefs: [String]? = nil
    var bookTitle: String? = nil
    var printedContents: String? = nil
    /// The AI couldn't give a usable answer: it isn't asked again.
    var aiFailed: Bool? = nil
    /// Its answer disagreed with most of the planner's own list: the files stay, the one view
    /// that is never worse than before.
    var aiRefused: Bool? = nil
    /// Only when not sure: what the planner worked out by itself, to read the AI's answer with.
    var draft: ChapterPlanner.Draft? = nil

    init(picks: [Pick], source: Source, lines: [ChapterPlanner.Line]? = nil, hrefs: [String]? = nil,
         draft: ChapterPlanner.Draft? = nil) {
        self.picks = picks
        self.source = source
        self.lines = lines
        self.hrefs = hrefs
        self.draft = draft
    }

    /// The plan after the AI's answer, or nil when the answer can't be used.
    ///
    /// The AI never names a chapter and never chooses among the entries the planner is sure of:
    /// - With a draft, the list is the draft's. The AI only settles the draft's open entries
    ///   (in when its answer lists them, out when it doesn't).
    /// - With no draft, the list is the AI's, without the entries that are never chapters.
    init?(ai chapters: [ChapterReply.Chapter], lines: [ChapterPlanner.Line], hrefs: [String],
          draft: ChapterPlanner.Draft?) {
        var last = -1
        var ids: [Int] = []
        for chapter in chapters {
            guard chapter.id > last, chapter.id < min(lines.count, hrefs.count) else { return nil }
            last = chapter.id
            // A name's line means its number's line.
            let id = draft.flatMap { $0.same.indices.contains(chapter.id) ? $0.same[chapter.id] : nil } ?? chapter.id
            if ids.last != id { ids.append(id) }
        }
        // A bad id, from the answer or a draft that doesn't fit, must never crash the app (PR #6 review).
        let fits = { (id: Int) in
            id >= 0 && id < lines.count && id < hrefs.count && (draft.map { id < $0.names.count } ?? true)
        }
        guard !ids.isEmpty, ids.allSatisfy(fits) else { return nil }
        let said = Set(ids)
        var final: [Int]
        if let draft, !draft.chapters.isEmpty {
            let open = Set(draft.open)
            let core = draft.chapters.filter { !open.contains($0) }
            // The AI must be talking about the same book: half of the sure chapters.
            guard core.filter(said.contains).count * 2 >= core.count else { return nil }
            final = Set(core).union(open.intersection(said)).sorted()
        } else {
            // The AI's list alone, without what is never a chapter, and without headings that
            // hold nothing before the AI's next chapter (a title, PART ONE over Chapter 1).
            let never = Set(draft?.never ?? [])
            let own = draft?.own ?? []
            let kept = ids.filter { !never.contains($0) }
            final = []
            for (k, id) in kept.enumerated() {
                if k + 1 < kept.count, own.count == lines.count {
                    let title = lines[id].title.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count
                    let text = (id..<kept[k + 1]).reduce(0) { $0 + own[$1] } - title
                    if text < ChapterPlanner.ownText { continue }
                }
                final.append(id)
            }
        }
        guard !final.isEmpty, final.allSatisfy(fits) else { return nil }
        let names = draft?.names
        self.init(picks: final.map { id in
            ChapterPlan.Pick(href: hrefs[id], name: names.map { $0[id] } ?? lines[id].title)
        }, source: .ai)
    }

    /// What the list shows now. A not-sure book shows the planner's own list while the AI hasn't
    /// answered, or can't (no internet, the day's limit, too many entries, a bad answer), when that
    /// list can stand alone; else the files. Once the AI's answer is refused, the files.
    var shown: ChapterPlan {
        guard source == .notSure, aiRefused != true else { return self }
        return standIn ?? self
    }

    /// The planner's own list, when it can be shown without the AI's answer.
    var standIn: ChapterPlan? {
        guard source == .notSure, let draft, draft.standsAlone, !draft.chapters.isEmpty, let hrefs,
              draft.chapters.allSatisfy({ $0 < hrefs.count && $0 < draft.names.count }) else { return nil }
        return ChapterPlan(picks: draft.chapters.map { Pick(href: hrefs[$0], name: draft.names[$0]) }, source: .draft)
    }
}

/// Finds a book's chapters on the phone from two witnesses, with no word lists (ticket 3.7, round 5):
///
/// 1. The numbered run, as before: contents entries that count up in one numbering style
///    (I, II, III or 1, 2, 3 or One, Two or First, Second), at one level, with the same words
///    before the number.
/// 2. The book's own printed "Contents" page: a run of links, each to the start of a chapter.
///    It is found by its shape (links that point forward to contents entries, in book order),
///    not by its heading, so it works in any language.
///
/// The printed page says what the book itself counts: a Preface it lists is a chapter, one it
/// leaves out is not. The numbered run says which listed lines are only group headings (PART,
/// BOOK), and fills in the chapters when the printed page only lists the groups.
///
/// It is sure only when the two agree and nothing with real text is left unexplained. Else it
/// keeps its own list as a draft, marks what is open, and the AI settles only that.
nonisolated struct ChapterPlanner {
    /// Goes up when the rules or what a plan keeps change, so saved plans that aren't the AI's
    /// are made again. 4: the printed "Contents" links, and the draft.
    static let version = 4

    /// One contents entry, as the AI sees it. Never any of the book's text.
    nonisolated struct Line: Codable, Sendable, Equatable {
        /// Its place in the contents, from 0.
        let id: Int
        let title: String
        /// 0 for a top-level entry, 1 under it, and so on.
        let level: Int
        /// Its file's place in the reading order, from 0.
        let file: Int
        /// Words from it to the next entry.
        let words: Int
        /// How far into the book it starts, from 0 to 1000.
        let at: Int
    }

    nonisolated struct Check: Sendable, Equatable {
        let name: String
        let ok: Bool
        let why: String
    }

    /// What the planner worked out by itself, kept with a not-sure plan to read the AI's answer with.
    nonisolated struct Draft: Codable, Sendable, Equatable {
        /// Its own chapters, by `Line.id`, with the open ones at their default. Empty when it has none.
        var chapters: [Int]
        /// Entries the AI's answer decides: a chapter when it lists them, not one when it doesn't.
        var open: [Int]
        /// Entries that are never chapters, whatever the AI says: title pages, group headings,
        /// contents and picture lists, notes that link back into the text.
        var never: [Int]
        /// Chapters with numbered parts under them, each followed by its parts.
        var nested: [[Int]]
        /// Each entry's own name, without its number. Names never come from the AI.
        var names: [String]
        /// The list can be shown as it is when the AI can't answer.
        var standsAlone: Bool
        /// For each line, the line it stands for: a name on its own line under a number stands
        /// for the number's line. Else itself.
        var same: [Int]
        /// Each line's own text, in letters outside links, up to the next line.
        var own: [Int]
    }

    /// The contents, flat, up to Gutenberg's license.
    let lines: [Line]
    /// Where each line starts: file#fragment.
    let hrefs: [String]
    /// The chapters, by `Line.id`: the answer when sure, else the draft (empty when there is none).
    let run: [Int]
    /// Each chapter's name, without the number.
    let names: [String]
    let checks: [Check]
    let draft: Draft
    /// Which way the list was made, for the logs: "contents+run", "contents", "run" or "none".
    let route: String
    /// The printed contents' lines, by `Line.id` (for the logs).
    let listed: [Int]
    /// For the logs.
    let notes: [String]

    var sure: Bool { !checks.isEmpty && checks.allSatisfy(\.ok) }

    /// The list when the planner is sure. Else no picks, with the contents and the draft for the AI.
    var plan: ChapterPlan {
        guard sure else { return ChapterPlan(picks: [], source: .notSure, lines: lines, hrefs: hrefs, draft: draft) }
        return ChapterPlan(picks: zip(run, names).map { ChapterPlan.Pick(href: hrefs[$0], name: $1) }, source: .rules)
    }

    // The lines the measures use.
    /// A line with less text than this before the next one holds nothing of its own: a title
    /// page, a group heading, a name under a number.
    static let ownText = 300
    /// An entry the printed contents leave out, before the first chapter, is open from this much text.
    static let bigFront = 2000
    /// A printed-contents link points at the entry that starts within this many letters of it.
    static let near = 40

    /// - Parameters:
    ///   - readingOrder: the book's files, in reading order.
    ///   - tableOfContents: the top-level entries, with the entries under them.
    ///   - pages: each file's text counts and links, by file (no "#fragment").
    ///   - bookTitle: to tell a title page from a chapter.
    init(readingOrder: [String], tableOfContents: [BookChapters.Entry], pages: [String: PageText], bookTitle: String? = nil) {
        let files = readingOrder.map(Self.file)
        // Where each file starts, in letters, links and words of the whole book.
        var starts: [String: PageText.Mark] = [:]
        var order: [String] = []
        var total = PageText.Mark()
        for f in files where starts[f] == nil {
            starts[f] = total
            order.append(f)
            let t = pages[f]?.total ?? PageText.Mark()
            total.letters += t.letters; total.links += t.links; total.words += t.words
        }
        func place(_ href: String) -> PageText.Mark? {
            let f = Self.file(href)
            guard let s = starts[f] else { return nil }
            let m = pages[f]?.mark(at: href) ?? PageText.Mark()
            return PageText.Mark(letters: s.letters + m.letters, links: s.links + m.links, words: s.words + m.words)
        }

        // The contents, flat, to Gutenberg's license.
        var flat: [(title: String, href: String, depth: Int, at: PageText.Mark?)] = []
        var stop = false
        func walk(_ entries: [BookChapters.Entry], _ depth: Int) {
            for e in entries where !stop {
                if Self.isLicense(e.title, e.href) { stop = true; return }
                flat.append((e.title, e.href, depth, place(e.href)))
                walk(e.children ?? [], depth + 1)
            }
        }
        walk(tableOfContents, 0)
        let n = flat.count
        // An entry with no place of its own starts where the next one does.
        var next = total
        var at: [PageText.Mark] = Array(repeating: total, count: n)
        for i in flat.indices.reversed() {
            if let a = flat[i].at { next = a }
            at[i] = next
        }
        let bookEnd: Int = Self.licenseStart(tableOfContents, place) ?? total.letters

        func sectionEnd(after i: Int) -> PageText.Mark {
            flat.indices.dropFirst(i + 1).first { at[$0].letters >= at[i].letters }.map { at[$0] } ?? total
        }
        self.lines = flat.indices.map { i in
            let end = sectionEnd(after: i)
            return Line(id: i, title: flat[i].title, level: flat[i].depth,
                        file: files.firstIndex(of: Self.file(flat[i].href)) ?? -1,
                        words: max(0, end.words - at[i].words),
                        at: total.letters > 0 ? at[i].letters * 1000 / total.letters : 0)
        }
        self.hrefs = flat.map(\.href)

        // Each line's own text, to the next line: letters outside links, and all its letters.
        var ownLetters = [Int](repeating: 0, count: n)
        var ownText = [Int](repeating: 0, count: n)
        for i in 0..<n {
            let end = sectionEnd(after: i)
            let letters = max(0, min(end.letters, bookEnd) - at[i].letters)
            let links = max(0, end.links - at[i].links)
            ownLetters[i] = letters
            ownText[i] = at[i].letters < bookEnd ? max(0, letters - links) : 0
        }
        let titleLetters = flat.map { $0.title.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count }

        // MARK: Witness 1: the numbered run

        var parsed = flat.map { Self.numbered($0.title) }
        struct Format: Hashable { let depth: Int; let prefix: String; let style: String }
        func format(_ i: Int) -> Format? { parsed[i].map { Format(depth: flat[i].depth, prefix: $0.prefix, style: $0.style) } }
        func chains(_ f: Format) -> [[Int]] {
            var out: [[Int]] = []
            for m in flat.indices where format(m) == f {
                if let last = out.last, let prev = last.last {
                    let v = parsed[m]!.value, pv = parsed[prev]!.value
                    let restart = v == 1 && ((prev + 1)..<m).contains { k in
                        guard let p = parsed[k], format(k) != f, flat[k].depth <= f.depth else { return false }
                        return !p.prefix.isEmpty && p.prefix != f.prefix
                    }
                    if v == pv + 1 || restart { out[out.count - 1].append(m); continue }
                }
                out.append([m])
            }
            return out
        }
        func best() -> (Format, [Int])? {
            var top: (Format, [Int])?
            for f in Set(flat.indices.compactMap(format)) {
                for c in chains(f) {
                    guard let t = top else { top = (f, c); continue }
                    if c.count > t.1.count || (c.count == t.1.count && (f.depth, c[0]) < (t.0.depth, t.1[0])) { top = (f, c) }
                }
            }
            return top
        }
        var chain: [Int] = []
        var chainFormat: Format?
        if var (fmt, found) = best() {
            // Entries at the run's level with a caption before the number join it:
            // "He rode a black horse. CHAPTER III."
            var rescued = false
            for i in flat.indices where flat[i].depth == fmt.depth && format(i) != fmt {
                if let numbered = Self.numberedInside(flat[i].title, prefix: fmt.prefix, style: fmt.style) { parsed[i] = numbered; rescued = true }
            }
            if rescued, let again = best() { (fmt, found) = again }
            chain = found
            chainFormat = fmt
        }
        // Lines that really are numbered: three or more that count up, or two with nothing but
        // the number ("I", "II"). "THE THREE LANGUAGES" then "THE FOUR CLEVER BROTHERS" are not.
        var counts = Set<Int>()
        for f in Set(flat.indices.compactMap(format)) {
            for c in chains(f) where c.count >= 3 || (c.count == 2 && c.allSatisfy { parsed[$0]!.rest.isEmpty }) {
                counts.formUnion(c)
            }
        }
        func runEnd(_ i: Int) -> Int {
            flat.indices.dropFirst(i + 1).first { flat[$0].depth <= flat[i].depth && at[$0].letters >= at[i].letters }
                .map { at[$0].letters } ?? bookEnd
        }

        // The run's own four checks, as before.
        var runChecks: [Check] = []
        var chainCover = 0
        if let fmt = chainFormat {
            runChecks.append(Check(name: "run", ok: chain.count >= 3,
                                   why: "\(chain.count) entries, \(fmt.prefix.isEmpty ? "-" : fmt.prefix) \(fmt.style) at level \(fmt.depth)"))
            let others = flat.indices.filter { format($0) == fmt && !chain.contains($0) }
            let first = parsed[chain[0]]!.value
            runChecks.append(Check(name: "gaps", ok: first == 1 && others.isEmpty,
                                   why: first != 1 ? "starts at \(first)"
                                       : others.first.map { "\(others.count) more like \"\(flat[$0].title.prefix(40))\"" } ?? ""))
            let runWord = fmt.prefix.split(separator: " ").first.map(String.init)
            let breakers = (chain.first!...chain.last!).filter { i in
                guard flat[i].depth == fmt.depth, !chain.contains(i) else { return false }
                if let runWord {
                    return flat[i].title.lowercased().firstMatch(of: #/\p{L}+/#).map { String($0.output) } == runWord
                }
                return parsed[i]?.prefix.isEmpty == true
            }
            runChecks.append(Check(name: "shape", ok: breakers.isEmpty, why: breakers.first.map { "\"\(flat[$0].title.prefix(40))\"" } ?? ""))
            let sizes = chain.map { max(0, min(runEnd($0), bookEnd) - at[$0].letters) }
            let median = sizes.sorted()[sizes.count / 2]
            let small = chain.indices.filter { sizes[$0] < 1000 || sizes[$0] * 10 < median }
            runChecks.append(Check(name: "size", ok: small.isEmpty,
                                   why: small.first.map { "\"\(flat[chain[$0]].title.prefix(30))\" has \(sizes[$0]) letters, median \(median)" } ?? ""))
            chainCover = sizes.reduce(0, +)
        } else {
            runChecks.append(Check(name: "run", ok: false, why: "no numbered entries"))
        }
        let chainOK = runChecks.allSatisfy(\.ok)
        let chainSet = Set(chain)
        let chainWord = chainFormat?.prefix.split(separator: " ").first.map(String.init)

        // MARK: Witness 2: the printed contents

        // A list of links: a run of links that point forward, each further on than the last,
        // from its first link at a line to its last. `links` counts every link in between.
        struct Block { var lines: [Int] = []; var links = 0; var hits = 0; var from = 0; var to = 0; var misses = 0 }
        // A name on its own line right under a number ("STAVE ONE." then "MARLEY'S GHOST.") is the
        // same chapter: a link to the name means the number's line.
        func numberLine(over i: Int) -> Int? {
            guard i > 0, !counts.contains(i), let above = parsed[i - 1], above.rest.isEmpty,
                  flat[i - 1].at != nil,
                  at[i].letters - at[i - 1].letters <= titleLetters[i - 1] + 8 else { return nil }
            return i - 1
        }
        func line(at q: Int, saying text: String) -> Int? {
            var near: [Int] = []
            for i in 0..<n where flat[i].at != nil && abs(at[i].letters - q) <= Self.near { near.append(i) }
            guard let first = near.first else { return nil }
            if near.count == 1 { return numberLine(over: first) ?? first }
            func distance(_ i: Int) -> Int { abs(at[i].letters - q) }
            // The line that reads most like the link, then a line of the run, then the nearest.
            let said = Set(Self.words(text))
            func likeness(_ i: Int) -> Double {
                let title = Set(Self.words(flat[i].title))
                guard !title.isEmpty, !said.isEmpty else { return 0 }
                return Double(title.intersection(said).count) / Double(title.union(said).count)
            }
            let found = near.max { a, b in
                let (la, lb) = (likeness(a), likeness(b))
                if la != lb { return la < lb }
                let (ra, rb) = (chainSet.contains(a), chainSet.contains(b))
                if ra != rb { return rb }
                if distance(a) != distance(b) { return distance(a) > distance(b) }
                return a > b
            }!
            return numberLine(over: found) ?? found
        }
        var blocks: [Block] = []
        // Links that point back, by where they sit and where they point: notes and indexes are made of these.
        var backLinks: [(at: Int, to: Int)] = []
        for f in order {
            guard let page = pages[f], let start = starts[f] else { continue }
            var block = Block()
            var lastLine = -1
            var lastAt = 0
            func close() {
                if block.lines.count >= 3 { blocks.append(block) }
                block = Block(); lastLine = -1
            }
            for link in page.links {
                guard let target = Self.resolve(link.href, from: f) else { continue }
                let targetFile = Self.file(target)
                guard let targetStart = starts[targetFile], let targetPage = pages[targetFile] else { continue }
                var q = targetStart.letters
                if let hash = target.firstIndex(of: "#") {
                    guard let mark = targetPage.ids[String(target[target.index(after: hash)...])] else { continue }
                    q += mark.letters
                }
                let here = start.letters + link.at
                if q <= here {
                    backLinks.append((here, q))
                    close()
                    continue
                }
                // A long stretch of text between two links ends a list.
                if block.hits > 0, link.at - lastAt > 2000 { close() }
                lastAt = link.at + link.letters
                guard let found = line(at: q, saying: link.text) else {
                    if block.hits > 0 { block.misses += 1 }
                    continue
                }
                if found < lastLine { close() }
                if block.hits == 0 { block.from = here }
                block.links += block.misses + 1
                block.misses = 0
                block.hits += 1
                block.to = here + link.letters
                if block.lines.last != found { block.lines.append(found) }
                lastLine = found
            }
            close()
        }
        // The contents page: the block that lists the most lines, with most of its links at a
        // line. Blocks that carry on before or after it (a second volume's contents) join it.
        let lists = blocks.filter { $0.hits * 2 >= $0.links }
        var listed: [Int] = []
        var listPlaces: [Int] = lists.map(\.from) // where each list of links starts: its page is never a chapter
        if let main = lists.indices.max(by: { a, b in
            let (ra, rb) = (lists[a].lines.filter(chainSet.contains).count, lists[b].lines.filter(chainSet.contains).count)
            if lists[a].lines.count != lists[b].lines.count { return lists[a].lines.count < lists[b].lines.count }
            if ra != rb { return ra < rb }
            return a > b
        }) {
            listed = lists[main].lines
            for (k, other) in lists.enumerated() where k != main {
                if other.lines.first! > listed.last! { listed += other.lines }
                else if other.lines.last! < listed.first! { listed = other.lines + listed }
            }
        }
        listPlaces.sort()
        self.listed = listed
        let listedSet = Set(listed)

        // MARK: The list

        func isBookTitle(_ i: Int) -> Bool {
            guard let bookTitle else { return false }
            let book = Self.words(bookTitle), title = Self.words(flat[i].title)
            return !book.isEmpty && (title == book || (title.count >= 2 && book.starts(with: title)))
        }
        // A page of links (the contents, a list of pictures), or notes that link back into the text.
        func isListPage(_ i: Int) -> Bool {
            let from = at[i].letters, to = from + ownLetters[i]
            if listPlaces.contains(where: { $0 >= from && $0 < to }) { return true }
            if ownLetters[i] > 0, (sectionEnd(after: i).links - at[i].links) * 2 >= ownLetters[i] { return true }
            return backLinks.count { $0.at >= from && $0.at < to && $0.to < from } >= 2
        }

        let story = max(1, bookEnd - (listed.first.map { at[$0].letters } ?? chain.first.map { at[$0].letters } ?? 0))
        let chainListed = chain.filter(listedSet.contains).count
        var useRun = false
        var clash = ""
        if chain.count >= 3 {
            // A run that holds less than half the story is one story's parts, or one part's
            // chapters: then the printed contents stand alone.
            let big = chainCover * 2 >= story
            if listed.isEmpty { useRun = chainOK }
            // The printed contents list the run: they back it, so its sizes and gaps don't matter.
            else if big, chainListed * 5 >= chain.count * 4 { useRun = true }
            // They list none of it (only the parts, or what comes before), or only some of it (a
            // list of pictures that sit at chapter heads): the run must hold by itself.
            else if big, chainOK, chain.count >= listed.count { useRun = true }
            else if big, chainListed > 0 { clash = "the printed contents list \(chainListed) of the run's \(chain.count)" }
        }
        var candidates = listedSet
        if useRun { candidates.formUnion(chain) }
        var notes: [String] = []
        // Bare numbers (I, II, III) listed under a named line are that story's parts, not chapters.
        // Under a numbered heading (PART ONE, BOOK I) they are its chapters, and so is the run.
        // So is any other line listed under a chapter of the run, between its first and last.
        var holders: [Int] = [] // the listed lines above the current one, by depth
        var partOf: [Int: Int] = [:]
        for c in candidates.sorted() {
            if useRun, let depth = chainFormat?.depth, !chainSet.contains(c), flat[c].depth > depth,
               c > chain.first!, c < chain.last!, let h = chain.last(where: { $0 < c }) {
                partOf[c] = h
                continue
            }
            while let h = holders.last, flat[h].depth >= flat[c].depth { holders.removeLast() }
            if let h = holders.last, counts.contains(c), parsed[c]!.prefix.isEmpty, parsed[c]!.rest.isEmpty, !counts.contains(h),
               !(useRun && chainSet.contains(c)) {
                partOf[c] = h
                continue
            }
            holders.append(c)
        }
        candidates.subtract(partOf.keys)
        if !partOf.isEmpty { notes.append("listed parts: \(partOf.count)") }
        let ordered = candidates.sorted()
        var chapters: [Int] = []
        var groups = Set<Int>()
        var short: [Int] = []
        for (k, c) in ordered.enumerated() {
            // A title page the contents link to.
            if isBookTitle(c), ownText[c] < Self.bigFront, !chainSet.contains(c) { groups.insert(c); continue }
            // A listed line with nothing of its own before the next one is a group's heading or a
            // title, unless the next one carries on its count: a very short chapter.
            if k + 1 < ordered.count {
                let d = ordered[k + 1]
                let extra = (at[d].letters - at[d].links) - (at[c].letters - at[c].links) - titleLetters[c]
                if extra < Self.ownText {
                    let countsOn = format(c) != nil && format(c) == format(d) && parsed[d]!.value == parsed[c]!.value + 1
                    if !countsOn {
                        // A few lines of its own, no number, and the next line no Chapter 1 under
                        // it: it may be a very short poem. Kept, and open.
                        let startsCount = counts.contains(d) && parsed[d]!.value == 1
                        if extra >= 40, parsed[c] == nil, !startsCount, flat[d].depth <= flat[c].depth {
                            short.append(c)
                        } else {
                            groups.insert(c)
                            continue
                        }
                    }
                }
            }
            chapters.append(c)
        }
        // A run of group headings (PART ONE … PART SIX over unnumbered chapters) is no run of chapters.
        if useRun, chain.filter(Set(chapters).contains).count * 5 < chain.count * 4 { useRun = false }
        let route = listed.isEmpty ? (useRun ? "run" : "none") : (useRun ? "contents+run" : "contents")

        // MARK: What is open

        var open: [Int] = short
        var never = groups
        var why: [String] = []
        func note(_ kind: String, _ i: Int) { why.append("\(kind): \"\(flat[i].title.prefix(30))\" \(ownText[i])") }
        for c in short { note("short", c) }

        // Listed chapters outside the run.
        if useRun, !listed.isEmpty, let first = chain.first, let last = chain.last {
            // Before Chapter 1, one or two are the book's own (a Preface, a Prologue), and so are
            // numbered ones (Letter 1 to 4). A whole shelf of others is an editor's.
            let front = chapters.filter { $0 < first && !chainSet.contains($0) && !counts.contains($0) }
            for c in chapters where !chainSet.contains(c) {
                if isListPage(c) { never.insert(c); continue }
                if c < first {
                    if front.count >= 3, front.contains(c) { open.append(c); note("many before", c) }
                } else if c > last {
                    // Listed after the last chapter: an Epilogue is a chapter, Notes are not.
                    let word = flat[c].title.lowercased().firstMatch(of: #/\p{L}+/#).map { String($0.output) }
                    if let chainWord, word == chainWord { continue }
                    if format(c) == chainFormat { continue } // the count starts again
                    open.append(c); note("listed after", c)
                } else if counts.contains(c) {
                    // A numbered heading of another kind with text of its own, between chapters.
                    open.append(c); note("other numbering", c)
                }
            }
            chapters.removeAll(where: never.contains)
        } else if !useRun, !listed.isEmpty, let last = chapters.last, chapters.count >= 3 {
            // With no run, the last listed line is open when it is the odd one out: it holds only
            // entries of its own (Notes to each story) where the others hold text.
            func holder(_ c: Int) -> Bool {
                ownText[c] < Self.ownText && c + 1 < n && flat[c + 1].depth > flat[c].depth && !counts.contains(c + 1)
            }
            let holders = chapters.dropLast().filter(holder).count
            if holder(last), holders * 5 < chapters.count - 1 { open.append(last); note("odd last", last) }
            // Nearly all the listed chapters are numbered (three runs of cantos): what is listed
            // after the last numbered one is open, as it is after a run's last chapter.
            let numberedOnes = chapters.filter(counts.contains)
            if numberedOnes.count * 5 >= chapters.count * 4, let lastNumbered = numberedOnes.last {
                for c in chapters where c > lastNumbered && !open.contains(c) { open.append(c); note("listed after", c) }
            }
            if isListPage(last) { never.insert(last); chapters.removeLast(); open.removeAll { $0 == last } }
        }
        let chapterSet = Set(chapters)

        // Lines the list leaves out.
        var maybe: [Int] = [] // the AI may add these, but they don't make the planner unsure
        for e in 0..<n where !chapterSet.contains(e) && !never.contains(e) {
            guard flat[e].at != nil, at[e].letters < bookEnd else { never.insert(e); continue }
            var text = ownText[e]
            // A number over its name's line has the name's text; a very short chapter that the
            // next one counts on from is still a chapter. (Only matters when the AI lists alone.)
            if e + 1 < n, numberLine(over: e + 1) == e { text += ownText[e + 1] }
            if counts.contains(e), e + 1 < n, format(e + 1) == format(e), parsed[e + 1]!.value == parsed[e]!.value + 1 {
                text = max(text, Self.ownText)
            }
            if isListPage(e) || (isBookTitle(e) && (text < Self.bigFront || !listed.isEmpty)) {
                never.insert(e)
                continue
            }
            // Nothing of its own: a heading over other lines. Not a chapter here; when the AI
            // lists alone, `ChapterPlan` looks at what follows it in the AI's list.
            if text < Self.ownText { continue }
            guard let holder = chapters.last(where: { $0 < e }) else {
                // Before the first chapter.
                if chapters.isEmpty { continue }
                if listed.isEmpty {
                    // No printed contents to say: as before, 500 letters make it open.
                    if text >= 500 { open.append(e); note("before", e) } else { maybe.append(e) }
                } else if text >= Self.bigFront {
                    // The printed contents leave it out. A short one is not a chapter (a Preface
                    // the book doesn't list); a long one is open.
                    open.append(e); note("unlisted before", e)
                } else {
                    never.insert(e)
                }
                continue
            }
            // Under a chapter, a level down: part of it.
            if flat[e].depth > flat[holder].depth { continue }
            open.append(e); note("after", e)
        }

        // Chapters with two or more headings under them that hold text: numbered parts (I, II, III
        // of a story) or named ones. When many chapters have them, the list may be only the groups.
        var nested: [[Int]] = []
        for (k, c) in chapters.enumerated() {
            let stopAt = k + 1 < chapters.count ? chapters[k + 1] : n
            let parts = ((c + 1)..<max(c + 1, stopAt)).filter {
                flat[$0].depth > flat[c].depth && ownText[$0] >= Self.ownText && !never.contains($0) && !open.contains($0)
                    && numberLine(over: $0) != c // its own name's line is no part
            }
            if parts.count >= 2 { nested.append([c] + parts) }
        }
        let manyNested = nested.count >= 2 && nested.count * 3 >= chapters.count

        // MARK: Names

        // Only the run's lines lose their number: "THE THREE LANGUAGES" is a story's whole name.
        let inFormat = flat.indices.filter { chainFormat != nil && format($0) == chainFormat }
        let stripFormat = chain.count >= 3 && parsed[chain[0]]!.value == 1
            && inFormat.filter(chapterSet.contains).count * 3 >= chapters.count
        let strip = Set(stripFormat ? inFormat : [])
        var lineNames: [String] = flat.indices.map { i in
            if strip.contains(i), let p = parsed[i] { return p.rest }
            return flat[i].title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        // The same words left on most of the run's lines are the book's word for a chapter
        // ("THE SECOND BOOK" leaves "BOOK"), not a name: those lines have no name.
        if stripFormat {
            let left = chain.map { lineNames[$0].lowercased() }.filter { !$0.isEmpty }
            let tally = Dictionary(grouping: left, by: { $0 }).mapValues(\.count)
            if let (word, times) = tally.max(by: { $0.value < $1.value }), times >= 3, times * 2 >= chain.count {
                for i in strip where lineNames[i].lowercased() == word { lineNames[i] = "" }
            }
        }
        // A name on its own line under a number: "STAVE ONE." then "MARLEY'S GHOST.".
        // Only when most numbered chapters with no name have one.
        func nameLine(_ c: Int) -> Int? {
            guard c + 1 < n, !counts.contains(c + 1),
                  at[c + 1].letters - at[c].letters <= titleLetters[c] + 8, !chapterSet.contains(c + 1) else { return nil }
            return c + 1
        }
        let bare = chapters.filter { strip.contains($0) && parsed[$0]?.rest.isEmpty == true }
        let withNameLine = bare.filter { nameLine($0) != nil }
        if bare.count >= 3, withNameLine.count * 5 >= bare.count * 4 {
            for c in withNameLine { lineNames[c] = lineNames[nameLine(c)!] }
        }

        // MARK: Sure?

        var checks: [Check] = []
        checks.append(Check(name: "list", ok: !chapters.isEmpty && clash.isEmpty,
                            why: !clash.isEmpty ? clash
                                : chapters.isEmpty ? (runChecks.first { !$0.ok }.map { "\($0.name): \($0.why)" } ?? "no chapters")
                                : "\(chapters.count) chapters by \(route)"))
        if listed.isEmpty {
            // No printed contents: the run alone, with its own checks.
            for c in runChecks where c.name != "run" || !c.ok { checks.append(c) }
        } else if !useRun, chapters.count < 2 {
            checks.append(Check(name: "few", ok: false, why: "\(chapters.count) listed"))
        }
        checks.append(Check(name: "left out", ok: open.isEmpty, why: why.prefix(2).joined(separator: "; ")))
        checks.append(Check(name: "parts", ok: !manyNested,
                            why: manyNested ? "\(nested.count) of \(chapters.count) chapters have parts of their own" : ""))

        let hasList = !chapters.isEmpty && clash.isEmpty && (!listed.isEmpty || chainOK)
        self.run = hasList ? chapters : []
        self.names = hasList ? chapters.map { lineNames[$0] } : []
        self.checks = checks
        self.route = route
        self.notes = notes
        self.draft = Draft(chapters: hasList ? chapters : [], open: (open + maybe).sorted(), never: never.sorted(),
                           nested: nested, names: lineNames,
                           // With no printed contents, what is left out could be the book's own
                           // Preface: the files stay until the AI says.
                           standsAlone: hasList && !listed.isEmpty,
                           same: (0..<n).map { numberLine(over: $0) ?? $0 }, own: ownText)
    }

    // MARK: Numbers

    /// A number at the start of a title, with the words before it.
    nonisolated struct Numbered: Equatable {
        /// Lowercase words before the number, like "chapter" or "phase the", or "".
        let prefix: String
        /// arabic, roman, word or ordinal.
        let style: String
        let value: Int
        /// The title after the number, without the mark after it.
        let rest: String
    }

    private static let cardinals: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40,
        "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]
    private static let ordinals: [String: Int] = [
        "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8,
        "ninth": 9, "tenth": 10, "eleventh": 11, "twelfth": 12, "thirteenth": 13, "fourteenth": 14,
        "fifteenth": 15, "sixteenth": 16, "seventeenth": 17, "eighteenth": 18, "nineteenth": 19,
        "twentieth": 20, "thirtieth": 30, "fortieth": 40, "fiftieth": 50, "sixtieth": 60,
        "seventieth": 70, "eightieth": 80, "ninetieth": 90,
    ]

    /// I to CCCXCIX, written the strict way.
    static func romanValue(_ s: String) -> Int? {
        let t = s.lowercased()
        guard !t.isEmpty, t.wholeMatch(of: #/(cd|d?c{0,3})(xc|xl|l?x{0,3})(ix|iv|v?i{0,3})/#) != nil else { return nil }
        let v: [Character: Int] = ["i": 1, "v": 5, "x": 10, "l": 50, "c": 100, "d": 500]
        let chars = Array(t)
        var total = 0
        for (i, c) in chars.enumerated() {
            let n = v[c]!
            if i + 1 < chars.count, v[chars[i + 1]]! > n { total -= n } else { total += n }
        }
        return total < 400 ? total : nil
    }

    /// A number word at the start of `words`: "twenty-one", "twenty one", "first", "thirty-second".
    /// Gives the value, the style and how many words it used.
    private static func wordNumber(_ words: [String]) -> (Int, String, Int)? {
        guard let first = words.first else { return nil }
        let parts = first.split(separator: "-").map(String.init)
        func read(_ ps: [String]) -> (Int, String)? {
            if ps.count == 1 {
                if let c = cardinals[ps[0]] { return (c, "word") }
                if let o = ordinals[ps[0]] { return (o, "ordinal") }
            } else if ps.count == 2, let tens = cardinals[ps[0]], tens >= 20, tens % 10 == 0 {
                if let c = cardinals[ps[1]], c < 10 { return (tens + c, "word") }
                if let o = ordinals[ps[1]], o < 10 { return (tens + o, "ordinal") }
            }
            return nil
        }
        if parts.count == 1, words.count >= 2, let tens = cardinals[first], tens >= 20, tens % 10 == 0,
           let (v, style) = read([first, words[1]]) {
            return (v, style, 2)
        }
        return read(parts).map { ($0.0, $0.1, 1) }
    }

    /// "CHAPTER XI. The Name", "Letter 4", "STAVE ONE", "Phase the First: The Maiden", "II. The Name".
    /// With no words before the number, a mark must follow it, so "I Remember" isn't numbered.
    static func numbered(_ rawTitle: String) -> Numbered? {
        let title = rawTitle.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let tokens = title.matches(of: #/[\p{L}\p{N}][\p{L}\p{N}'’-]*/#).map { (String($0.output).lowercased(), $0.range) }
        for prefixCount in 0...2 where tokens.count > prefixCount {
            let prefixWords = tokens.prefix(prefixCount).map(\.0)
            // Words before the number are letters only, and none is a number itself.
            if prefixWords.contains(where: { w in w.contains { !$0.isLetter && $0 != "'" && $0 != "’" } }) { break }
            if prefixWords.contains(where: { cardinals[$0] != nil || ordinals[$0] != nil }) { break }
            // They must be the very start of the title.
            if prefixCount > 0, title[..<tokens[0].1.lowerBound].contains(where: { $0.isLetter || $0.isNumber }) { break }
            let rest = tokens.dropFirst(prefixCount).map(\.0)
            var value: Int?, style = "", used = 1
            if let n = Int(rest[0]), rest[0].count <= 3 { value = n; style = "arabic" }
            else if let r = romanValue(rest[0]) { value = r; style = "roman" }
            else if let (v, s, u) = wordNumber(rest) { value = v; style = s; used = u }
            guard let value, value > 0 else { continue }
            let after = title[tokens[prefixCount + used - 1].1.upperBound...]
            // After the number: the end, or a mark, or (with words before it) a space.
            if let next = after.first {
                if next.isLetter || next.isNumber { continue }
                if prefixCount == 0 && next == " " { continue }
            }
            let name = after.drop { " .:;,—–-)(".contains($0) }.trimmingCharacters(in: .whitespaces)
            return Numbered(prefix: prefixWords.joined(separator: " "), style: style, value: value, rest: name)
        }
        return nil
    }

    /// The same format somewhere inside a title, after a caption: "He rode a black horse. CHAPTER III.",
    /// or with the number glued to the run's word: "CHAPTERV.".
    static func numberedInside(_ title: String, prefix: String, style: String) -> Numbered? {
        guard !prefix.isEmpty else { return nil }
        let lower = title.lowercased()
        var search = lower.startIndex
        while let r = lower.range(of: prefix, range: search..<lower.endIndex) {
            if r.lowerBound == lower.startIndex || !lower[lower.index(before: r.lowerBound)].isLetter {
                let after = title.dropFirst(lower.distance(from: lower.startIndex, to: r.upperBound))
                let tail = prefix + " " + after.drop { $0 == " " }
                if let n = numbered(tail), n.prefix == prefix, n.style == style { return n }
            }
            search = r.upperBound
        }
        return nil
    }

    // MARK: Helpers

    static func file(_ href: String) -> String { String(href.prefix { $0 != "#" }) }

    /// Letters and digits, in lower case: "MARLEY'S GHOST." gives "marley", "s", "ghost".
    static func words(_ text: String) -> [String] {
        text.lowercased().matches(of: #/[\p{L}\p{N}]+/#).map { String($0.output) }
    }

    /// Where a link in `base` points: "ch2.xhtml#a" from "OEBPS/ch1.xhtml" gives "OEBPS/ch2.xhtml#a".
    /// nil for a link out of the book.
    static func resolve(_ href: String, from base: String) -> String? {
        if href.contains("://") || href.hasPrefix("mailto:") || href.hasPrefix("data:") { return nil }
        let parts = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        var file = base
        if !parts[0].isEmpty {
            var path = base.split(separator: "/").map(String.init)
            if !path.isEmpty { path.removeLast() }
            for piece in parts[0].split(separator: "/") {
                if piece == ".." { if !path.isEmpty { path.removeLast() } } else if piece != "." { path.append(String(piece)) }
            }
            let joined = path.joined(separator: "/")
            file = joined.removingPercentEncoding ?? joined
        }
        return parts.count == 2 ? file + "#" + (parts[1].removingPercentEncoding ?? parts[1]) : file
    }

    /// Gutenberg's own license at the end of every book.
    private static func isLicense(_ title: String, _ href: String) -> Bool {
        if href.hasSuffix("#pg-footer-heading") { return true }
        let t = title.uppercased()
        return t.contains("GUTENBERG") && t.contains("LICENSE")
    }

    private static func licenseStart(_ entries: [BookChapters.Entry], _ place: (String) -> PageText.Mark?) -> Int? {
        for e in entries {
            if isLicense(e.title, e.href) { return place(e.href)?.letters }
            if let inner = licenseStart(e.children ?? [], place) { return inner }
        }
        return nil
    }
}
