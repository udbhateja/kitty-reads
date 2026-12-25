import Foundation
import Observation

/// "Translate" on a picked line: the line in the reader's language (ticket 4.8).
/// It lives while the translation is on screen.
@MainActor
@Observable
final class LineTranslation {
    enum State: Equatable {
        case loading
        case translated(String)
        /// Longer than the server takes. Nothing is sent.
        case tooLong
        /// The day's translations are used up.
        case limit
        case offline
        case failed
    }

    let line: BookPassage
    private(set) var language: AILanguage
    private(set) var state: State = .loading

    private let reachedChapter: Int
    private let translator: any LineTranslator
    private let languages: LineLanguage
    /// So going back to a language doesn't count, or cost, a second time.
    private var done: [AILanguage: String] = [:]

    init(line: BookPassage, reachedChapter: Int, translator: any LineTranslator, languages: LineLanguage = LineLanguage()) {
        self.line = line
        self.reachedChapter = reachedChapter
        self.translator = translator
        self.languages = languages
        language = languages.language
    }

    /// From the language menu. The choice is kept for the next line.
    func pick(_ language: AILanguage) {
        guard language != self.language else { return }
        self.language = language
        state = .loading
        languages.remember(language)
    }

    /// Translates into `language`. The view calls it when it shows, when the language
    /// changes, and from "Try again".
    func load() async {
        guard line.text.utf16Length <= ServerLimits.translateLine else {
            state = .tooLong
            return
        }
        let language = language
        if let translation = done[language] {
            state = .translated(translation)
            return
        }
        state = .loading
        do {
            let translation = try await translator.translate(line, reachedChapter: reachedChapter, into: language)
            done[language] = translation
            // Another language may have been picked while this one was on its way.
            if language == self.language { state = .translated(translation) }
        } catch {
            guard !Task.isCancelled, language == self.language else { return }
            state = switch AppError.from(error) {
            case .noInternet: .offline
            case .server(status: 429): .limit
            default: .failed
            }
        }
    }
}

/// The language picked for translating a line, kept on the phone. Until one is picked:
/// the language of the last AI chat, or Hindi when that is English, because books here
/// are mostly English.
nonisolated struct LineLanguage: Sendable {
    /// nil for the app's own settings. Tests use their own.
    private let suiteName: String?

    static let key = "lineLanguage"

    init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    var language: AILanguage {
        if let picked = defaults.string(forKey: Self.key).flatMap(AILanguage.init(rawValue:)) { return picked }
        let chat = LastChatLanguage(suiteName: suiteName).language
        return chat == .english ? .hindi : chat
    }

    func remember(_ language: AILanguage) {
        defaults.set(language.rawValue, forKey: Self.key)
    }

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }
}
