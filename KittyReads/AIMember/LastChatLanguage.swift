import Foundation

/// The language of the reader's last AI chat, kept on the phone.
/// The quiz asks its questions in it (SPEC.md, Quiz). English before the first chat.
nonisolated struct LastChatLanguage: Sendable {
    /// nil for the app's own settings. Tests use their own.
    private let suiteName: String?

    static let key = "lastChatLanguage"

    init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    /// English until the first answer comes.
    var language: AILanguage {
        defaults.string(forKey: Self.key).flatMap(AILanguage.init(rawValue:)) ?? .english
    }

    func remember(_ language: AILanguage) {
        defaults.set(language.rawValue, forKey: Self.key)
    }

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }
}

/// Wraps the app's answer service and remembers the language of each answer,
/// which is the language the reader asked in.
nonisolated struct LanguageNotingAnswerService: AnswerService {
    let base: any AnswerService
    var languages = LastChatLanguage()

    func answer(_ question: ReaderQuestion, in book: BookIndex) async throws -> MemberAnswer {
        let answer = try await base.answer(question, in: book)
        languages.remember(answer.language)
        return answer
    }
}
