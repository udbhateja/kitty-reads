import Foundation
import NaturalLanguage

/// A short piece of the book with its chapter number.
/// Encodes as `{ chapter, text }`, the shape the `ask` Edge Function takes.
nonisolated struct BookPassage: Codable, Equatable, Sendable {
    let chapter: Int
    let text: String
}

/// Splits a book into short passages and finds the best ones for a question.
///
/// The spoiler rule lives here (SPEC.md, "How the AI member works"):
/// a passage from a chapter after `reachedChapter` never comes out,
/// even when it matches best. Later chapters are dropped before scoring.
///
/// Build it once per book, off the main actor: splitting a whole book takes a moment.
nonisolated struct PassageFinder: Sendable {
    // Lengths here are counted like the server counts them: UTF-16 code units (see `ServerLimits`).

    /// Passages grow paragraph by paragraph until they are at least this long.
    static let targetLength = 700
    /// The longest passage the server takes.
    static let maxLength = ServerLimits.passage
    /// The server takes up to `ServerLimits.passages`. Fewer keeps the request small.
    static let defaultLimit = 6

    private struct Piece: Sendable {
        let chapter: Int
        /// The last sentence of the passage before it, for context. Empty at a chapter start.
        let lead: String
        let body: String
        let wordCounts: [String: Int]
        let length: Int

        var text: String { lead.isEmpty ? body : lead + " " + body }
    }

    private let pieces: [Piece]
    /// The text of each chapter whose file holds several, to cut where the reader is.
    private let shared: [Int: String]

    /// - Parameter chapters: chapter numbers (1, 2, 3...) and their plain text, in book order.
    init(chapters: [ChapterText]) {
        pieces = chapters.flatMap { Self.pieces(of: $0.text, chapter: $0.chapter) }
        shared = Dictionary(
            chapters.filter(\.holdsSeveral).map { ($0.chapter, $0.text) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private static func pieces(of text: String, chapter: Int) -> [Piece] {
        var lastSentence = ""
        return passages(in: text).map { body in
            // Keep every passage under the server's limit, lead included.
            let lead = lastSentence.utf16Length + 1 + body.utf16Length <= maxLength ? lastSentence : ""
            let words = words(in: lead.isEmpty ? body : lead + " " + body)
            lastSentence = sentences(in: body).last ?? ""
            return Piece(
                chapter: chapter,
                lead: lead,
                body: body,
                wordCounts: words.reduce(into: [:]) { $0[$1, default: 0] += 1 },
                length: words.count
            )
        }
    }

    /// How many passages the book has. For tests and logs.
    var count: Int { pieces.count }

    /// Every passage of the book, in book order, with its chapter.
    /// The quiz picks its own from the finished chapters, and reads the later ones only
    /// to check its questions on the phone. Never send a passage after the reader's chapter.
    var all: [BookPassage] { pieces.map { BookPassage(chapter: $0.chapter, text: $0.text) } }

    /// The best passages for a question, in book order, only from chapters 1...`reachedChapter`.
    ///
    /// - Parameters:
    ///   - query: the `searchText` from translate-question, plus the reader's own question.
    ///   - reachedChapter: the highest chapter the reader has opened. Skipping ahead
    ///     unlocks every chapter before it (SPEC.md, Decisions).
    ///   - spot: how far the reader is in `reachedChapter`, when its file holds several
    ///     chapters (`ChapterProgress.spot`). Without it, only that chapter's opening comes out.
    ///   - line: the line the reader selected. The passage it comes from is always one of them,
    ///     so the AI member sees the line in its place. Left out if it is after `reachedChapter`.
    /// - Returns: up to `limit` passages, and never more than the server takes.
    ///   Passages next to each other are joined into one.
    ///   Empty when nothing matches; the server then says the book doesn't tell.
    func best(
        for query: String,
        reachedChapter: Int,
        spot: [String]? = nil,
        keeping line: BookPassage? = nil,
        limit: Int = defaultLimit
    ) -> [BookPassage] {
        // The spoiler rule: drop what comes later first, so it can't even be scored.
        let allowed = reached(reachedChapter, spot: spot)
        let queryWords = Set(Self.words(in: query))
        let limit = min(limit, ServerLimits.passages)
        guard !allowed.isEmpty, limit > 0 else { return [] }

        let lineIndex = line.flatMap { index(of: $0, in: allowed) }
        var chosen = lineIndex.map { [$0] } ?? []
        if !queryWords.isEmpty {
            let ranked = Self.bm25(queryWords, over: allowed)
            chosen += zip(allowed.indices, ranked)
                .filter { $0.1 > 0 && $0.0 != lineIndex }
                .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
                .prefix(limit - chosen.count)
                .map(\.0)
        }

        return joinNeighbours(chosen.sorted(), of: allowed)
    }

    /// Passages spread evenly over chapters 1...`reachedChapter`, in book order,
    /// for questions about the whole story so far, like "What has happened so far?".
    /// A word search finds little for those. The last passage of `reachedChapter` is always one of them.
    func overview(reachedChapter: Int, spot: [String]? = nil, limit: Int = defaultLimit) -> [BookPassage] {
        // The spoiler rule: only what the reader has reached.
        let allowed = reached(reachedChapter, spot: spot)
        let count = min(limit, ServerLimits.passages, allowed.count)
        guard count > 0 else { return [] }

        // Counted back from the last allowed passage, so it is always in.
        let step = count > 1 ? Double(allowed.count - 1) / Double(count - 1) : 0
        let chosen = Set((0..<count).map { allowed.count - 1 - Int((Double($0) * step).rounded()) })
        return joinNeighbours(chosen.sorted(), of: allowed)
    }

    // MARK: - The reader's place

    /// Every chapter before the reached one, and that one. Where its file holds several
    /// chapters, only as far as the paragraph `spot` is in, or its opening when `spot` finds nothing.
    private func reached(_ chapter: Int, spot: [String]?) -> [Piece] {
        guard let text = shared[chapter] else { return pieces.filter { $0.chapter <= chapter } }
        let read = Self.read(text, to: spot)
        let known = read.isEmpty ? Self.opening(of: text) : read
        return pieces.filter { $0.chapter < chapter } + Self.pieces(of: known, chapter: chapter)
    }

    /// How much of a chapter's first paragraph counts as read when the page can't tell more:
    /// about what the first screen of a small iPhone shows under the chapter's header.
    /// Whichever is reached first. Lower these to send less.
    static let openingLength = 500
    static let openingSentences = 3

    /// False when not one passage is open to the AI member at `reachedChapter` and `spot`.
    /// Then asking can only get "the book doesn't tell", so the app doesn't ask.
    func knowsSomething(reachedChapter: Int, spot: [String]? = nil) -> Bool {
        reachedChapter >= 1 && !reached(reachedChapter, spot: spot).isEmpty
    }

    /// The first sentences of the chapter's first paragraph, up to `openingSentences`
    /// and `openingLength`, cut at a sentence end, and always the first one. Right after a jump, one long paragraph can fill the screen, so no
    /// paragraph is finished and the page gives no spot. The reader is looking at the
    /// chapter's start, so its first lines can't spoil anything. The rest of that paragraph
    /// is not counted: the reader may not have read it yet (ticket 4.11).
    ///
    /// Short lines before it, like a picture's caption or "[Copyright 1894 by George Allen.]",
    /// are passed over, as the page passes them over too (`EPUBReader.readingScript`).
    private static func opening(of text: String) -> String {
        let all = paragraphs(in: text)
        guard let first = all.first(where: { letters($0).count >= 40 }) ?? all.first else { return "" }
        var opening = ""
        for sentence in sentences(in: first).prefix(openingSentences) {
            let longer = opening.isEmpty ? sentence : opening + " " + sentence
            if !opening.isEmpty, longer.utf16Length > openingLength { break }
            opening = longer
        }
        return opening.prefix(utf16: maxLength)
    }

    /// The paragraphs up to the last one that begins as one in `spot` does. Nothing when none does.
    private static func read(_ text: String, to spot: [String]?) -> String {
        guard let spot, !spot.isEmpty else { return "" }
        let paragraphs = text.components(separatedBy: "\n\n")
        let starts = paragraphs.map(letters)
        let found = spot.filter { !$0.isEmpty }.compactMap { read in starts.firstIndex { $0.hasPrefix(read) } }
        guard let last = found.max() else { return "" }
        return paragraphs[...last].joined(separator: "\n\n")
    }

    /// Lowercase letters and digits only, as the reader's page counts them (`EPUBReader`).
    /// Vowel signs, like those of Hindi, are not letters there either.
    static func letters(_ text: String) -> String {
        let kept = text.lowercased().unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .decimalNumber, .letterNumber, .otherNumber: true
            default: false
            }
        }
        return String(String.UnicodeScalarView(kept))
    }

    /// The allowed passage the selected line comes from, found by its start.
    /// Spaces are matched loosely, because passages join a book's wrapped lines.
    private func index(of line: BookPassage, in allowed: [Piece]) -> Int? {
        let start = String(line.text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80))
        guard !start.isEmpty else { return nil }
        return allowed.firstIndex { $0.chapter == line.chapter && $0.body.contains(start) }
    }

    // MARK: - Scoring

    /// Okapi BM25. Word rarity is counted only over the allowed passages,
    /// so later chapters don't change the result at all.
    private static func bm25(_ query: Set<String>, over pieces: [Piece]) -> [Double] {
        let k1 = 1.2
        let b = 0.75
        let total = Double(pieces.count)
        let averageLength = max(1, Double(pieces.reduce(0) { $0 + $1.length }) / total)

        var rarity: [String: Double] = [:]
        for word in query {
            let found = Double(pieces.count(where: { $0.wordCounts[word] != nil }))
            rarity[word] = log(1 + (total - found + 0.5) / (found + 0.5))
        }

        return pieces.map { piece in
            let lengthFactor = k1 * (1 - b + b * Double(piece.length) / averageLength)
            return query.reduce(0.0) { score, word in
                guard let count = piece.wordCounts[word], let weight = rarity[word] else { return score }
                let tf = Double(count)
                return score + weight * tf * (k1 + 1) / (tf + lengthFactor)
            }
        }
    }

    // MARK: - Joining

    /// Neighbours from the same chapter become one passage, without the repeated sentence,
    /// as long as the result stays under the server's limit.
    private func joinNeighbours(_ indices: [Int], of allowed: [Piece]) -> [BookPassage] {
        var result: [BookPassage] = []
        var previous: Int?
        for index in indices {
            let piece = allowed[index]
            if let previous, previous == index - 1, let last = result.last,
               last.chapter == piece.chapter,
               last.text.utf16Length + 1 + piece.body.utf16Length <= Self.maxLength {
                result[result.count - 1] = BookPassage(chapter: piece.chapter, text: last.text + " " + piece.body)
            } else {
                result.append(BookPassage(chapter: piece.chapter, text: piece.text))
            }
            previous = index
        }
        return result
    }

    // MARK: - Splitting

    /// Paragraphs, joined until each passage reaches `targetLength`.
    /// A paragraph longer than `maxLength` is cut at sentence ends.
    private static func passages(in chapter: String) -> [String] {
        var result: [String] = []
        var open = ""

        func add(_ part: String) {
            if !open.isEmpty, open.utf16Length + 1 + part.utf16Length > maxLength {
                result.append(open)
                open = ""
            }
            open = open.isEmpty ? part : open + " " + part
            if open.utf16Length >= targetLength {
                result.append(open)
                open = ""
            }
        }

        for paragraph in paragraphs(in: chapter) {
            if paragraph.utf16Length <= maxLength {
                add(paragraph)
            } else {
                for sentence in sentences(in: paragraph) {
                    add(sentence.prefix(utf16: maxLength))
                }
            }
        }
        if !open.isEmpty { result.append(open) }
        return result
    }

    /// Blank lines split paragraphs. Line breaks inside one become spaces,
    /// because plain-text books wrap lines at about 70 characters.
    private static func paragraphs(in text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
    }

    private static func sentences(in text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex)
            .map { text[$0].trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    // MARK: - Words

    /// Lowercase word stems, without common words.
    /// "Mortimer’s sticks" and "mortimer stick" give the same words.
    static func words(in text: String) -> [String] {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = folded
        return tokenizer.tokens(for: folded.startIndex..<folded.endIndex).compactMap { range in
            let word = stem(String(folded[range]))
            return word.count < 2 || stopWords.contains(word) ? nil : word
        }
    }

    /// A light English stem: enough to match plurals and "’s".
    private static func stem(_ word: String) -> String {
        var word = word
        for ending in ["’s", "'s", "’", "'"] where word.hasSuffix(ending) {
            word.removeLast(ending.count)
        }
        guard word.count > 4 else { return word }
        if word.hasSuffix("ies") { return String(word.dropLast(3)) + "y" }
        if word.hasSuffix("sses") { return String(word.dropLast(2)) }
        if word.hasSuffix("s"), !word.hasSuffix("ss"), !word.hasSuffix("us"), !word.hasSuffix("is") {
            return String(word.dropLast())
        }
        return word
    }

    private static let stopWords: Set<String> = [
        "a", "an", "and", "are", "as", "at", "be", "been", "but", "by", "can", "could", "did", "do",
        "does", "for", "from", "had", "has", "have", "he", "her", "him", "his", "how", "i", "if", "in",
        "into", "is", "it", "its", "me", "my", "no", "not", "of", "on", "or", "our", "she", "so",
        "that", "the", "their", "them", "then", "there", "they", "this", "to", "upon", "us", "was",
        "we", "were", "what", "when", "where", "which", "who", "whom", "whose", "why", "will", "with",
        "would", "you", "your",
    ]
}
