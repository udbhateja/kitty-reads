import Foundation
import Testing
@testable import KittyReads

/// Tickets 4.3 and 4.4: what the app sends to translate-question and ask, and what it does with the reply.
/// Everything runs against `FakeBackend`: no Sarvam calls.
struct AnswerServiceTests {
    // MARK: Ticket 4.3, "Done when": text from later chapters is never sent

    @Test(arguments: [1, 2])
    func laterChaptersAreNeverSent(reached: Int) async throws {
        let book = try await BookIndex.load(ThreeChapterBook.file)
        let fake = try await backend(searchText: "What was in the violin case? violin case letters velvet tea")

        // Chapter 3 answers this best, and the reader hasn't reached it.
        _ = try await ServerAnswerService(server: fake)
            .answer(ReaderQuestion(text: "What was in the violin case?", reachedChapter: reached), in: book)

        // Nothing sent to the server, in any call, has words that only Chapter 3 uses.
        let sent = await fake.sentBodies
        #expect(sent.map(\.function) == ["translate-question", "ask"])
        for (function, body) in sent {
            let text = String(decoding: body, as: UTF8.self).lowercased()
            for word in ThreeChapterBook.chapter3Words {
                #expect(!text.contains(word), "\(function) sent “\(word)” from Chapter 3 to a reader on Chapter \(reached)")
            }
        }

        let ask = try sentAsk(sent)
        #expect(ask.chapter == reached)
        #expect(ask.passages.allSatisfy { $0.chapter <= reached })
        if reached == 2 {
            #expect(ask.passages.contains { $0.chapter == 2 && $0.text.contains("violin case") })
        }
    }

    /// "What has happened so far?" shares no rare word with the book, so a search finds nothing.
    @Test func storySoFarSendsPassagesFromEveryReachedChapter() async throws {
        let book = try await BookIndex.load(ThreeChapterBook.file)
        let fake = try await backend(searchText: "What has happened so far?")

        _ = try await ServerAnswerService(server: fake).answer(
            ReaderQuestion(text: "What has happened so far?", reachedChapter: 2, wantsOverview: true),
            in: book
        )

        let ask = try sentAsk(await fake.sentBodies)
        #expect(Set(ask.passages.map(\.chapter)) == [1, 2])
        let text = ask.passages.map(\.text).joined().lowercased()
        for word in ThreeChapterBook.chapter3Words {
            #expect(!text.contains(word))
        }
    }

    /// Ticket 4.11: right after a jump into a file of several chapters, the page finds no spot.
    /// The chapter's opening is sent with the chapters before it, never the rest of the file,
    /// and never the end of the long paragraph the reader is still reading.
    @Test func askRightAfterAJumpSendsOnlyTheChaptersOpening() async throws {
        let opening = "Mira opened the door of the hall. The lantern was still warm. "
            + String(repeating: "The rain went on against the high windows of the hall. ", count: 12)
            + "At last the gardener Kesh was unmasked as the poisoner."
        let book = BookIndex(BookText(
            title: "A Book", author: nil, language: "English",
            chapters: [
                ChapterText(chapter: 1, text: "Mira carried a brass lantern into the first room."),
                ChapterText(chapter: 2, holdsSeveral: true, text: [
                    opening,
                    "Later the violin was found broken under the poisoner's bed.",
                ].joined(separator: "\n\n")),
            ]
        ))
        let fake = try await backend(searchText: "hall lantern gardener Kesh poisoner violin")

        for wantsOverview in [false, true] {
            _ = try await ServerAnswerService(server: fake).answer(
                ReaderQuestion(text: "What is in the hall?", reachedChapter: 2, wantsOverview: wantsOverview),
                in: book
            )
        }

        let asks = await fake.sentBodies.filter { $0.function == "ask" }
        #expect(asks.count == 2)
        for (_, body) in asks {
            let ask = try JSONDecoder().decode(SentAsk.self, from: body)
            let text = ask.passages.map(\.text).joined(separator: " ").lowercased()
            #expect(text.contains("mira opened the door of the hall"))
            for word in ["gardener", "kesh", "unmasked", "poisoner", "violin"] {
                #expect(!text.contains(word), "ask sent “\(word)” from past the first screen")
            }
        }
    }

    /// Ticket 4.11: with no text at all from where the reader is, the app says why and asks nothing,
    /// so none of the day's AI questions is used.
    @Test func nothingToGoOnAsksNothing() async throws {
        let book = BookIndex(BookText(
            title: "A Book", author: nil, language: "English",
            chapters: [ChapterText(chapter: 1, holdsSeveral: true, text: "")]
        ))
        let fake = try await backend(searchText: "hall")

        await #expect(throws: AppError.nothingReadYet) {
            try await ServerAnswerService(server: fake).answer(ReaderQuestion(text: "What is in the hall?", reachedChapter: 1), in: book)
        }
        #expect(await fake.sentBodies.isEmpty)
        #expect(ChatFailure(.nothingReadYet) == .nothingReadYet)
        #expect(AppError.nothingReadYet.errorDescription == "Scroll down a little so I know where you are.")

        // A selected line is something to go on.
        _ = try await ServerAnswerService(server: fake).answer(
            ReaderQuestion(text: "What does this mean?", reachedChapter: 1,
                           selectedLine: BookPassage(chapter: 1, text: "The hall was dark.")),
            in: book
        )
        #expect(await fake.sentBodies.count == 2)
    }

    /// Ticket 4.10: a preface in its own file between "Contents" and Chapter 1 often tells the
    /// ending. A reader on Chapter 1 asks about the story so far: none of it is sent.
    @Test func prefaceBeforeChapter1IsNeverSent() async throws {
        let readingOrder = ["cover.xhtml", "title.xhtml", "contents.xhtml", "preface.xhtml", "ch1.xhtml", "ch2.xhtml"]
        let chapters = BookChapters(
            readingOrder: readingOrder,
            tableOfContents: [
                .init(title: "A Book", href: "title.xhtml"),
                .init(title: "Contents", href: "contents.xhtml"),
                .init(title: "Chapter I.", href: "ch1.xhtml"),
                .init(title: "Chapter II.", href: "ch2.xhtml"),
            ],
            bookTitle: "A Book"
        )
        let paragraphs = [
            ("title.xhtml", "A Book"),
            ("contents.xhtml", "Chapter I."),
            ("preface.xhtml", "In the end the gardener Kesh is unmasked as the poisoner."),
            ("ch1.xhtml", "Mira carried a brass lantern into the first room."),
            ("ch2.xhtml", "In the second room Arun was playing the violin."),
        ].map { BookText.Paragraph(file: $0.0, text: $0.1) }
        let book = BookIndex(BookText(
            title: "A Book", author: nil, language: "English",
            chapters: BookText.chapters(from: paragraphs, chapters: chapters)
        ))
        // The search would pick the preface first, if it could.
        let fake = try await backend(searchText: "Who did it? gardener Kesh unmasked lantern")

        for wantsOverview in [false, true] {
            _ = try await ServerAnswerService(server: fake).answer(
                ReaderQuestion(text: "Who did it?", reachedChapter: 1, wantsOverview: wantsOverview),
                in: book
            )
        }

        let sent = await fake.sentBodies
        #expect(sent.count == 4)
        for (function, body) in sent {
            let text = String(decoding: body, as: UTF8.self).lowercased()
            for word in ["gardener", "kesh", "unmasked", "poisoner"] {
                #expect(!text.contains(word), "\(function) sent “\(word)” from the preface")
            }
        }
        for (_, body) in sent.filter({ $0.function == "ask" }) {
            let ask = try JSONDecoder().decode(SentAsk.self, from: body)
            #expect(ask.passages == [SentPassage(chapter: 1, text: "Mira carried a brass lantern into the first room.")])
        }
    }

    /// Ticket 10.5 (and 4.10): the Hound's real layout. The cover, the title page, a front file
    /// with no contents entry, and "Contents" all show as "Chapter 1" in the reader's header,
    /// but none of them is a Chapter 1 passage for `ask`.
    @Test func frontMatterLabelledChapter1IsNeverSent() async throws {
        let readingOrder = ["wrap.xhtml", "h-0.xhtml", "h-1.xhtml", "h-2.xhtml", "h-3.xhtml", "h-4.xhtml", "h-18.xhtml"]
        let chapters = BookChapters(
            readingOrder: readingOrder,
            tableOfContents: [
                .init(title: "THE HOUND OF THE BASKERVILLES", href: "h-0.xhtml#pgepubid00000"),
                .init(title: "Another Adventure of Sherlock Holmes", href: "h-0.xhtml#pgepubid00001"),
                .init(title: "Contents", href: "h-2.xhtml#pgepubid00002"),
                .init(title: "Chapter 1. Mr. Sherlock Holmes", href: "h-3.xhtml#pgepubid00003"),
                .init(title: "Chapter 2. The Curse of the Baskervilles", href: "h-4.xhtml#pgepubid00004"),
                .init(title: "THE FULL PROJECT GUTENBERG™ LICENSE", href: "h-18.xhtml#pg-footer-heading"),
            ],
            bookTitle: "The Hound of the Baskervilles"
        )
        // The reader labels every front file "Chapter 1".
        for front in ["wrap.xhtml", "h-0.xhtml", "h-1.xhtml"] {
            #expect(chapters.chapter(at: front) == 1)
            #expect(chapters.storyChapter(at: front) == nil)
        }
        let paragraphs = [
            ("wrap.xhtml", "Cover"),
            ("h-0.xhtml", "Another Adventure of Sherlock Holmes"),
            ("h-1.xhtml", "Spoiler note: Stapleton owns the phosphorus hound."),
            ("h-2.xhtml", "Chapter 1. Mr. Sherlock Holmes Chapter 14. The Hound of the Baskervilles"),
            ("h-3.xhtml", "Chapter 1. Mr. Sherlock Holmes"),
            ("h-3.xhtml", "Mr. Sherlock Holmes was seated at the breakfast table."),
            ("h-4.xhtml", "Dr. Mortimer drew a manuscript from his pocket."),
            ("h-18.xhtml", "THE FULL PROJECT GUTENBERG LICENSE"),
        ].map { BookText.Paragraph(file: $0.0, text: $0.1) }
        let book = BookIndex(BookText(
            title: "The Hound of the Baskervilles", author: nil, language: "English",
            chapters: BookText.chapters(from: paragraphs, chapters: chapters)
        ))
        let fake = try await backend(searchText: "Who owns the hound? Stapleton phosphorus adventure breakfast")

        for wantsOverview in [false, true] {
            _ = try await ServerAnswerService(server: fake).answer(
                ReaderQuestion(text: "Who owns the hound?", reachedChapter: 1, wantsOverview: wantsOverview),
                in: book
            )
        }

        let sent = await fake.sentBodies
        for (function, body) in sent {
            let text = String(decoding: body, as: UTF8.self).lowercased()
            for word in ["stapleton", "phosphorus", "another adventure", "chapter 14"] {
                #expect(!text.contains(word), "\(function) sent “\(word)” from the front matter")
            }
        }
        let asks = sent.filter { $0.function == "ask" }
        #expect(asks.count == 2)
        for (_, body) in asks {
            let ask = try JSONDecoder().decode(SentAsk.self, from: body)
            #expect(ask.passages.allSatisfy { $0.chapter == 1 && $0.text.contains("breakfast table") })
            #expect(!ask.passages.isEmpty)
        }
    }

    @Test func selectedLinesPassageIsSent() async throws {
        let fake = try await backend(searchText: "Why does this matter?")
        let line = BookPassage(chapter: 1, text: "Mira carried a brass lantern")

        _ = try await ServerAnswerService(server: fake).answer(
            ReaderQuestion(text: "Why does this matter?", reachedChapter: 2, selectedLine: line),
            in: Self.book
        )

        let ask = try sentAsk(await fake.sentBodies)
        #expect(ask.passages.contains { $0.chapter == 1 && $0.text.contains("brass lantern into the first room") })
    }

    /// The check above can see Chapter 3's words: once the reader reaches Chapter 3, they are sent.
    @Test func chapter3IsSentOnceReached() async throws {
        let book = try await BookIndex.load(ThreeChapterBook.file)
        let fake = try await backend(searchText: "What was in the violin case? violin case letters velvet tea")

        _ = try await ServerAnswerService(server: fake)
            .answer(ReaderQuestion(text: "What was in the violin case?", reachedChapter: 3), in: book)

        let ask = try sentAsk(await fake.sentBodies)
        #expect(ask.passages.contains { $0.chapter == 3 && $0.text.contains("Kesh") })
    }

    @Test func selectedLineFromALaterChapterIsNotSent() async throws {
        let fake = try await backend()
        let question = ReaderQuestion(
            text: "What does this mean?",
            reachedChapter: 2,
            selectedLine: BookPassage(chapter: 3, text: "The poisoner was the gardener, Kesh.")
        )
        _ = try await ServerAnswerService(server: fake).answer(question, in: Self.book)

        let sent = await fake.sentBodies
        #expect(try sentAsk(sent).selectedLine == nil)
        #expect(!sent.contains { String(decoding: $0.body, as: UTF8.self).contains("Kesh") })
    }

    @Test(arguments: [false, true])
    func textPastTheReadersSpotIsNotSent(readOn: Bool) async throws {
        let book = BookIndex(BookText(title: "A Book", author: nil, language: "English", chapters: [
            ChapterText(chapter: 1, holdsSeveral: true, text: "The stick lay on the table.\n\nKesh took the stick."),
        ]))
        let fake = try await backend(searchText: "Who took the stick?")
        let question = ReaderQuestion(
            text: "Who took the stick?",
            reachedChapter: 1,
            reachedSpot: [readOn ? "keshtookthestick" : "thesticklayonthetable"]
        )

        _ = try await ServerAnswerService(server: fake).answer(question, in: book)

        let sent = await fake.sentBodies
        #expect(sent.contains { String(decoding: $0.body, as: UTF8.self).contains("Kesh") } == readOn)
    }

    // MARK: Ticket 4.4: the answer

    @Test func answerComesInTheLanguageAskedWithChapterAndQuote() async throws {
        let fake = FakeBackend()
        await fake.setReply(for: "translate-question", data: Data(#"{"language":"hi-IN","searchText":"What did Arun keep in the violin case?"}"#.utf8))
        await fake.setReply(for: "ask", data: Data(Self.hindiAnswer.utf8))

        let answer = try await ServerAnswerService(server: fake)
            .answer(ReaderQuestion(text: "Arun ne violin case mein kya rakha tha?", reachedChapter: 2), in: Self.book)

        #expect(answer.kind == .answer)
        #expect(answer.language == .hindi)
        #expect(answer.text == "Arun ke dada violin case mein chitthiyan rakhte the.")
        #expect(answer.voiceText == "अरुण के दादा वायलिन केस में चिट्ठियाँ रखते थे।")
        #expect(answer.quote == AskReply.Quote(chapter: 2, text: "He kept letters in the violin case, under the velvet."))
        #expect(answer.suggestions == ["Arun kaun hai?", "Mira ne chai ke baare mein kya suna?"])

        // ask gets the reader's own words and the language translate-question found.
        let ask = try sentAsk(await fake.sentBodies)
        #expect(ask.question == "Arun ne violin case mein kya rakha tha?")
        #expect(ask.language == "hi-IN")
        #expect(ask.bookTitle == "The Three Rooms")
        #expect(ask.author == "Test Author")
        #expect(ask.passages.contains { $0.text.contains("He kept letters in the") })
    }

    @Test func notFoundIsPassedOnWithoutGuessing() async throws {
        let fake = try await backend()
        let answer = try await ServerAnswerService(server: fake)
            .answer(ReaderQuestion(text: "What is Mira's last name?", reachedChapter: 2), in: Self.book)

        #expect(answer.kind == .notFound)
        #expect(answer.quote == nil)
        #expect(answer.suggestions.isEmpty)
    }

    @Test func translateQuestionGetsTheBookAndTheChat() async throws {
        let fake = try await backend()
        let history = (1...8).map { ChatTurn(from: $0.isMultiple(of: 2) ? .member : .reader, text: "Message \($0).") }
        let question = ReaderQuestion(text: "Aur phir?", reachedChapter: 1, history: history, spokenLanguage: .hindi)
        _ = try await ServerAnswerService(server: fake).answer(question, in: Self.book)

        let sent = await fake.sentBodies
        let translate = try JSONDecoder().decode(SentTranslate.self, from: try #require(sent.first).body)
        #expect(translate.bookTitle == "The Three Rooms")
        #expect(translate.bookLanguage == "English")
        #expect(translate.question == "Aur phir?")
        #expect(translate.spokenLanguage == "hi-IN")
        // The server takes the last 6 messages.
        #expect(translate.history.map(\.text) == (3...8).map { "Message \($0)." })
        #expect(try sentAsk(sent).history.map(\.text) == (3...8).map { "Message \($0)." })
    }

    /// The server counts UTF-16 code units, like JavaScript. "क्षि" looks like one letter but is four of them.
    @Test func everythingSentFitsTheServersLimits() async throws {
        let fake = try await backend()
        let long = String(repeating: "क्षि ", count: 800) // 4,000 UTF-16 units
        let book = BookIndex(BookText(
            title: String(repeating: "A very long title ", count: 30),
            author: String(repeating: "Author ", count: 40),
            language: "English",
            chapters: [ChapterText(chapter: 1, text: "Mira carried a brass lantern.")]
        ))
        let question = ReaderQuestion(
            text: long,
            reachedChapter: 1,
            selectedLine: BookPassage(chapter: 1, text: long + long),
            history: [ChatTurn(from: .reader, text: long), ChatTurn(from: .member, text: "   ")]
        )
        _ = try await ServerAnswerService(server: fake).answer(question, in: book)

        let sent = await fake.sentBodies
        let translate = try JSONDecoder().decode(SentTranslate.self, from: try #require(sent.first).body)
        let ask = try sentAsk(sent)
        for question in [translate.question, ask.question] {
            #expect(question.utf16Length <= ServerLimits.question)
            #expect(long.hasPrefix(question)) // Cut between letters, never inside one.
        }
        #expect(translate.bookTitle.utf16Length <= ServerLimits.bookTitle)
        #expect(ask.bookTitle.utf16Length <= ServerLimits.bookTitle)
        #expect((ask.author?.utf16Length ?? 0) <= ServerLimits.author)
        #expect(try #require(ask.selectedLine).text.utf16Length <= ServerLimits.passage)
        // The blank message is left out; the long one is cut.
        #expect(ask.history.count == 1)
        #expect(ask.history.allSatisfy { $0.text.utf16Length <= ServerLimits.historyText })
        #expect(translate.history.count == 1)
    }

    @Test func cuttingNeverSplitsALetter() {
        #expect("क्षि".utf16Length == 4)
        #expect("मोमो".prefix(utf16: 3) == "मो") // म and its vowel sign ो stay together
        #expect("abc".prefix(utf16: 10) == "abc")
        #expect("ab👍🏽".prefix(utf16: 5) == "ab")
    }

    // MARK: Bad replies

    @Test func badJSONAfterTheServersRetryIsAClearError() async throws {
        let fake = try await backend()
        await fake.setReply(for: "ask", data: Data(#"{"kind":"answer","answer":"Cut off"#.utf8))

        await #expect(throws: AppError.badReply) {
            try await ServerAnswerService(server: fake).answer(ReaderQuestion(text: "Who?", reachedChapter: 2), in: Self.book)
        }
    }

    @Test func quoteFromALaterChapterIsRejected() async throws {
        let fake = try await backend(language: "hi-IN")
        await fake.setReply(for: "ask", data: Data(Self.hindiAnswer.replacingOccurrences(of: #""chapter":2"#, with: #""chapter":3"#).utf8))

        await #expect(throws: AppError.badReply) {
            try await ServerAnswerService(server: fake).answer(ReaderQuestion(text: "Kya?", reachedChapter: 2), in: Self.book)
        }
    }

    @Test func voiceTextInTheWrongLettersIsRejected() async throws {
        // translate-question found Tamil, but the voice copy is in Hindi letters.
        let fake = try await backend(language: "ta-IN")
        await fake.setReply(for: "ask", data: Data(Self.hindiAnswer.utf8))

        await #expect(throws: AppError.badReply) {
            try await ServerAnswerService(server: fake).answer(ReaderQuestion(text: "Enna?", reachedChapter: 2), in: Self.book)
        }
    }

    @Test func unknownLanguageIsABadReply() async throws {
        let fake = try await backend(language: "fr-FR")
        await #expect(throws: AppError.badReply) {
            try await ServerAnswerService(server: fake).answer(ReaderQuestion(text: "Qui?", reachedChapter: 2), in: Self.book)
        }
        #expect(await fake.calls == ["translate-question"])
    }

    @Test func noAskWhenTranslateFails() async throws {
        let fake = FakeBackend()
        // The day's AI questions are used up.
        await fake.setReplies(for: "translate-question", [.failure(AppError.server(status: 429))])

        await #expect(throws: AppError.server(status: 429)) {
            try await ServerAnswerService(server: fake).answer(ReaderQuestion(text: "Who?", reachedChapter: 1), in: Self.book)
        }
        #expect(await fake.calls == ["translate-question"])
    }

    @Test func noInternetIsSaid() async throws {
        let fake = FakeBackend()
        await fake.setReplies(for: "translate-question", [.failure(URLError(.notConnectedToInternet))])

        await #expect(throws: AppError.noInternet) {
            try await ServerAnswerService(server: fake).answer(ReaderQuestion(text: "Who?", reachedChapter: 1), in: Self.book)
        }
    }

    @MainActor
    @Test func serverErrorsBecomeAppErrors() {
        func body(_ code: String) -> Data { Data(#"{"error":"\#(code)"}"#.utf8) }
        #expect(SupabaseBackend.error(status: 502, body: body("bad_reply")) == .badReply)
        #expect(SupabaseBackend.error(status: 429, body: body("user_limit")) == .server(status: 429))
        #expect(SupabaseBackend.error(status: 401, body: body("not_signed_in")) == .notSignedIn)
        #expect(SupabaseBackend.error(status: 502, body: Data("Bad gateway".utf8)) == .server(status: 502))
    }

    @Test func fakeServiceGivesItsAnswer() async throws {
        let answer = try await FakeAnswerService()
            .answer(ReaderQuestion(text: "Whose stick?", reachedChapter: 1), in: FakeAnswerService.sampleBook)
        #expect(answer == FakeAnswerService.sampleAnswer)
        #expect(throws: Never.self) {
            try AskReply(
                kind: answer.kind, answer: answer.text, voiceText: answer.voiceText,
                quote: answer.quote, suggestions: answer.suggestions
            ).check(readerChapter: 1, language: answer.language)
        }
    }

    // MARK: Helpers

    /// The three-chapter test book, without Readium.
    private static let book = BookIndex(BookText(
        title: "The Three Rooms",
        author: "Test Author",
        language: "English",
        chapters: [
            ChapterText(chapter: 1, text: "Mira carried a brass lantern into the first room."),
            ChapterText(chapter: 2, text: "In the second room Arun was playing the violin.\n\n“The violin belonged to my grandfather. He kept letters in the violin case, under the velvet.”"),
            ChapterText(chapter: 3, text: "The poisoner was the gardener, Kesh. Kesh had hidden the poison in the violin case."),
        ]
    ))

    private static let hindiAnswer = #"""
    {"kind":"answer","answer":"Arun ke dada violin case mein chitthiyan rakhte the.",
     "voiceText":"अरुण के दादा वायलिन केस में चिट्ठियाँ रखते थे।",
     "quote":{"chapter":2,"text":"He kept letters in the violin case, under the velvet."},
     "suggestions":["Arun kaun hai?","Mira ne chai ke baare mein kya suna?"]}
    """#

    private static let notFound = #"""
    {"kind":"not_found","answer":"I couldn't find that in the chapters so far.",
     "voiceText":"I couldn't find that in the chapters so far.","quote":null,"suggestions":[]}
    """#

    /// A fake server: translate-question finds `language`, and ask says "not found".
    private func backend(language: String = "en-IN", searchText: String = "Who is it?") async throws -> FakeBackend {
        let fake = FakeBackend()
        let translate = try JSONSerialization.data(withJSONObject: ["language": language, "searchText": searchText])
        await fake.setReply(for: "translate-question", data: translate)
        await fake.setReply(for: "ask", data: Data(Self.notFound.utf8))
        return fake
    }

    private func sentAsk(_ sent: [(function: String, body: Data)]) throws -> SentAsk {
        let body = try #require(sent.first { $0.function == "ask" }).body
        return try JSONDecoder().decode(SentAsk.self, from: body)
    }
}

/// What the app sent, read back.
private nonisolated struct SentPassage: Decodable, Equatable {
    let chapter: Int
    let text: String
}

private nonisolated struct SentTurn: Decodable {
    let from: String
    let text: String
}

private nonisolated struct SentAsk: Decodable {
    let bookTitle: String
    let author: String?
    let chapter: Int
    let language: String
    let question: String
    let selectedLine: SentPassage?
    let passages: [SentPassage]
    let history: [SentTurn]
}

private nonisolated struct SentTranslate: Decodable {
    let bookTitle: String
    let bookLanguage: String
    let question: String
    let spokenLanguage: String?
    let history: [SentTurn]
}
