import Foundation
import Testing
@testable import KittyReads

private let line = BookPassage(chapter: 2, text: "Mr. Sherlock Holmes sat down.")

/// Its own settings, empty at the start.
private func emptySettings() -> String {
    "LineTranslationTests-\(UUID().uuidString)"
}

struct ServerLineTranslatorTests {
    @Test func sendsTheLineAndGivesTheTranslation() async throws {
        let server = FakeBackend()
        await server.setReply(for: "translate-line", data: Data(#"{"translation":"Holmes baith gaye."}"#.utf8))

        let translation = try await ServerLineTranslator(server: server).translate(line, reachedChapter: 3, into: .hindi)

        #expect(translation == "Holmes baith gaye.")
        let body = try #require(await server.sentBodies.first)
        #expect(body.function == "translate-line")
        let sent = try #require(try JSONSerialization.jsonObject(with: body.body) as? [String: Any])
        #expect(sent["line"] as? String == line.text)
        #expect(sent["chapter"] as? Int == 2)
        #expect(sent["reachedChapter"] as? Int == 3)
        #expect(sent["language"] as? String == "hi-IN")
    }

    @Test(arguments: [
        // A chapter the reader has not reached.
        (BookPassage(chapter: 3, text: "Later."), 2),
        // Longer than the server takes.
        (BookPassage(chapter: 1, text: String(repeating: "a", count: ServerLimits.translateLine + 1)), 2),
        (BookPassage(chapter: 1, text: "  "), 2),
    ])
    func sendsNothing(line: BookPassage, reached: Int) async {
        let server = FakeBackend()
        await #expect(throws: AppError.self) {
            try await ServerLineTranslator(server: server).translate(line, reachedChapter: reached, into: .hindi)
        }
        #expect(await server.calls.isEmpty)
    }

    @Test func otherLettersAreABadReply() async {
        let server = FakeBackend()
        await server.setReply(for: "translate-line", data: Data(#"{"translation":"बैठ गए।"}"#.utf8))
        await #expect(throws: AppError.badReply) {
            try await ServerLineTranslator(server: server).translate(line, reachedChapter: 2, into: .hindi)
        }
    }
}

/// Counts the calls and answers with the language's name, or fails.
private actor CountingTranslator: LineTranslator {
    private(set) var asked: [AILanguage] = []
    var error: AppError?

    func fail(with error: AppError?) {
        self.error = error
    }

    func translate(_ line: BookPassage, reachedChapter: Int, into language: AILanguage) async throws -> String {
        asked.append(language)
        if let error { throw error }
        return "In \(language.rawValue)"
    }
}

@MainActor
struct LineTranslationModelTests {
    private let translator = CountingTranslator()
    private let languages = LineLanguage(suiteName: emptySettings())

    private func model(_ line: BookPassage = line) -> LineTranslation {
        LineTranslation(line: line, reachedChapter: 2, translator: translator, languages: languages)
    }

    @Test func translatesAndRemembersThePickedLanguage() async {
        let translation = model()
        #expect(translation.language == .hindi)
        await translation.load()
        #expect(translation.state == .translated("In hi-IN"))

        translation.pick(.tamil)
        #expect(translation.state == .loading)
        await translation.load()
        #expect(translation.state == .translated("In ta-IN"))
        #expect(model().language == .tamil)
    }

    @Test func goingBackToALanguageAsksNothing() async {
        let translation = model()
        await translation.load()
        translation.pick(.tamil)
        await translation.load()
        translation.pick(.hindi)
        await translation.load()

        #expect(translation.state == .translated("In hi-IN"))
        #expect(await translator.asked == [.hindi, .tamil])
    }

    @Test func aLongLineIsNotSent() async {
        let long = BookPassage(chapter: 1, text: String(repeating: "a", count: ServerLimits.translateLine + 1))
        let translation = model(long)
        await translation.load()
        #expect(translation.state == .tooLong)
        #expect(await translator.asked.isEmpty)
    }

    @Test(arguments: [
        (AppError.noInternet, LineTranslation.State.offline),
        (AppError.server(status: 429), .limit),
        (AppError.badReply, .failed),
    ])
    func saysWhatWentWrong(error: AppError, state: LineTranslation.State) async {
        await translator.fail(with: error)
        let translation = model()
        await translation.load()
        #expect(translation.state == state)

        // "Try again" works.
        await translator.fail(with: nil)
        await translation.load()
        #expect(translation.state == .translated("In hi-IN"))
    }
}

struct LineLanguageTests {
    @Test func startsAtTheLastChatsLanguageButNotEnglish() {
        let suite = emptySettings()
        let languages = LineLanguage(suiteName: suite)
        #expect(languages.language == .hindi)

        LastChatLanguage(suiteName: suite).remember(.kannada)
        #expect(languages.language == .kannada)

        // A pick wins over the chat, English too.
        languages.remember(.english)
        #expect(languages.language == .english)
    }
}
