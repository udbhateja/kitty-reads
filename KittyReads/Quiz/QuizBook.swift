import Foundation

/// What the quiz needs from a book, split by the finished chapters.
///
/// The spoiler rule lives here: `passages` come only from chapters 1...`finishedChapter`.
/// Later chapters stay on the phone. They are read only to make `laterNames`,
/// which checks the questions after they come back.
nonisolated struct QuizBook: Sendable {
    let title: String
    let author: String?
    let finishedChapter: Int
    /// Every passage of the finished chapters, in book order.
    let passages: [BookPassage]
    let laterNames: LaterNames

    init(_ book: BookIndex, finishedChapter: Int) {
        title = book.title
        author = book.author
        self.finishedChapter = finishedChapter
        let all = book.passages.all
        passages = all.filter { $0.chapter <= finishedChapter }
        laterNames = LaterNames(
            read: passages.map(\.text) + [book.title, book.author ?? ""],
            later: all.filter { $0.chapter > finishedChapter }.map(\.text)
        )
    }

    /// Reading the whole book for names takes a moment, so it runs off the main actor.
    @concurrent
    static func make(_ book: BookIndex, finishedChapter: Int) async -> QuizBook {
        QuizBook(book, finishedChapter: finishedChapter)
    }

    /// Up to `count` passages spread over the finished chapters, in book order: the passages
    /// are cut into `count` equal runs, and one is picked at random from each.
    /// So "New questions" gets other passages, and so other questions.
    /// - Parameter pick: picks a number in the range. Tests pass their own.
    func pickPassages(
        count: Int = QuizRules.passages,
        pick: (Range<Int>) -> Int = { Int.random(in: $0) }
    ) -> [BookPassage] {
        let count = min(count, ServerLimits.passages, passages.count)
        guard count > 0 else { return [] }
        return (0..<count).map { run in
            let start = run * passages.count / count
            let end = (run + 1) * passages.count / count
            return passages[pick(start..<end)]
        }
    }
}

/// Names that only later chapters use, like a character the reader hasn't met yet.
/// A question or choice with one of them would give a later chapter away, so it is dropped.
///
/// A name here is a word with a capital letter in the middle of a sentence in a later chapter
/// ("…said Stapleton"), which the finished chapters, the title and the author never use
/// (in any case). Words at the start of a sentence are left out, so "However" isn't a name.
///
/// Everyday words are left out too, so a wrong choice like "In the morning" doesn't drop a question:
/// - a word the book also writes in small letters ("Baskerville Hall", but "the hall"),
/// - another form of a word already read ("Baskerville" when the title says "Baskervilles"),
/// - titles, days and months ("Sir", "Friday", "October").
nonisolated struct LaterNames: Sendable {
    private let names: Set<String>

    init(read: [String], later: [String]) {
        let readWords = read.map(Self.words(in:))
        let laterWords = later.map(Self.words(in:))
        let known = Set(readWords.joined().map { $0.word.lowercased() })
        let inSmallLetters = Set((readWords + laterWords).joined().map(\.word).filter { $0.first?.isLowercase == true })
        var names: Set<String> = []
        for found in laterWords.joined() where !found.startsSentence && found.word.first?.isUppercase == true {
            let word = found.word.lowercased()
            guard word.count >= 3, !known.contains(word), !inSmallLetters.contains(word),
                  !Self.everyday.contains(word), Self.forms(of: word).isDisjoint(with: known) else { continue }
            names.insert(word)
        }
        self.names = names
    }

    /// "baskerville" and "baskervilles", "holmes" and "holme".
    private static func forms(of word: String) -> Set<String> {
        var forms: Set<String> = [word + "s", word + "es"]
        if word.hasSuffix("es") { forms.insert(String(word.dropLast(2))) }
        if word.hasSuffix("s") { forms.insert(String(word.dropLast())) }
        return forms
    }

    /// Capitalised words that are never a later chapter's secret.
    private static let everyday: Set<String> = Set(titles.map { $0.lowercased() }).union([
        "sir", "lady", "lord", "miss", "madam", "god",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "january", "february", "march", "april", "may", "june", "july", "august",
        "september", "october", "november", "december",
    ])

    /// The first later name in the question or its choices, or nil.
    func found(in question: QuizQuestion) -> String? {
        for text in [question.question] + question.choices {
            for found in Self.words(in: text) where names.contains(found.word.lowercased()) {
                return found.word
            }
        }
        return nil
    }

    /// The words of a text, and whether each one starts a sentence or a quote.
    private static func words(in text: String) -> [(word: String, startsSentence: Bool)] {
        var result: [(String, Bool)] = []
        var word = ""
        var startsSentence = true
        var gapEndsSentence = true
        for character in text {
            if character.isLetter {
                if word.isEmpty { startsSentence = gapEndsSentence }
                word.append(character)
                continue
            }
            let previous = word.isEmpty ? nil : word
            if let previous {
                result.append((previous, startsSentence))
                word = ""
                gapEndsSentence = false
            }
            // An apostrophe inside a word ("Holmes's") keeps the sentence going, and so does "Mr.".
            if character == ".", let previous, titles.contains(previous) { continue }
            if ".!?:;\"“”‘—()[]".contains(character) { gapEndsSentence = true }
        }
        if !word.isEmpty { result.append((word, startsSentence)) }
        return result
    }

    /// "Mr. Holmes" is not the end of a sentence.
    private static let titles: Set<String> = ["Mr", "Mrs", "Ms", "Dr", "St", "Prof", "Capt", "Col", "Rev", "Messrs"]
}
