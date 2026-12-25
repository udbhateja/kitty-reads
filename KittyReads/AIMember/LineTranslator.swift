import SwiftUI

/// Puts a line the reader picked in the book into their language (ticket 4.8).
/// The live one asks our server, which asks Sarvam Translate; a fake in tests and previews.
nonisolated protocol LineTranslator: Sendable {
    /// The line in `language`, in English letters. Throws `AppError`:
    /// `.server(status: 429)` when the day's translations are used up.
    func translate(_ line: BookPassage, reachedChapter: Int, into language: AILanguage) async throws -> String
}

/// Asks our server. No retry here: the server already tries a bad reply twice.
nonisolated struct ServerLineTranslator: LineTranslator {
    let server: any EdgeFunctionService

    func translate(_ line: BookPassage, reachedChapter: Int, into language: AILanguage) async throws -> String {
        // The no-spoiler rule, in code, before the request. The server checks it again,
        // and the length, so nothing it would turn away is sent.
        guard line.chapter >= 1, line.chapter <= reachedChapter,
              !line.text.isBlank, line.text.utf16Length <= ServerLimits.translateLine
        else { throw AppError.server(status: nil) }
        return try await server.call(
            "translate-line",
            body: TranslateLineRequest(
                line: line.text,
                chapter: line.chapter,
                reachedChapter: reachedChapter,
                language: language
            ),
            as: TranslatedLine.self
        ).translation
    }
}

// Field names match `supabase/functions/translate-line/index.ts`. Don't change one side without the other.

private nonisolated struct TranslateLineRequest: Encodable, Sendable {
    let line: String
    let chapter: Int
    let reachedChapter: Int
    let language: AILanguage
}

/// What translate-line returns: `{ "translation": "..." }`.
nonisolated struct TranslatedLine: CheckedReply {
    let translation: String

    func check() throws {
        if translation.isBlank || !translation.isEnglishLetters {
            throw ReplyCheckError(reason: "translation is not in English letters")
        }
    }
}

extension EnvironmentValues {
    /// Translates a picked line. The app sets the live one at its root.
    @Entry var lineTranslator: any LineTranslator = MissingLineTranslator()
}

/// Used when no view above sets a translator. Every line says "That didn't work."
nonisolated struct MissingLineTranslator: LineTranslator {
    func translate(_ line: BookPassage, reachedChapter: Int, into language: AILanguage) async throws -> String {
        throw AppError.server(status: nil)
    }
}

/// For previews and simulator checks: no server and no Sarvam credits.
nonisolated struct FakeLineTranslator: LineTranslator {
    var result: Result<String, AppError> = .success("Holmes apni kursi par baith gaye aur der tak sochte rahe.")
    var delay: Duration = .zero

    func translate(_ line: BookPassage, reachedChapter: Int, into language: AILanguage) async throws -> String {
        try await Task.sleep(for: delay)
        return try result.get()
    }
}

/// The translator the app uses.
///
/// In a debug build, `-lineDemo answer | offline | error | limit` uses a fake instead.
enum AppLineTranslator {
    static func make() -> any LineTranslator {
        #if DEBUG
        let delay = Duration.seconds(1.5)
        switch UserDefaults.standard.string(forKey: "lineDemo") {
        case "answer": return FakeLineTranslator(delay: delay)
        case "offline": return FakeLineTranslator(result: .failure(.noInternet), delay: delay)
        case "error": return FakeLineTranslator(result: .failure(.badReply), delay: delay)
        case "limit": return FakeLineTranslator(result: .failure(.server(status: 429)), delay: delay)
        default: break
        }
        #endif
        return ServerLineTranslator(server: SupabaseBackend.app)
    }
}
