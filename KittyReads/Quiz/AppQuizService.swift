import SwiftUI

extension EnvironmentValues {
    /// Makes quizzes. The app sets the live one at its root; previews set `FakeQuizService`.
    @Entry var quizService: any QuizService = MissingQuizService()
}

/// The quiz service the app uses.
enum AppQuizService {
    /// Asks our server with the app's one connection, so the quiz uses the login's session.
    static func make() -> any QuizService {
        #if DEBUG
        if let demo = QuizDemo.service { return demo }
        #endif
        return ServerQuizService(server: SupabaseBackend.app)
    }
}

/// Used when no view above sets a quiz service. Every quiz says "That didn't work."
nonisolated struct MissingQuizService: QuizService {
    func makeQuiz(language: AILanguage, from book: QuizBook) async throws -> [QuizQuestion] {
        throw AppError.server(status: nil)
    }
}

#if DEBUG
/// For checking the quiz in the simulator with no server calls and no Sarvam credits.
///
///   -quizDemo ok | error | limit | offline   answers with a fake after 2 seconds
enum QuizDemo {
    static var service: (any QuizService)? {
        let delay = Duration.seconds(2)
        return switch UserDefaults.standard.string(forKey: "quizDemo") {
        case "ok": FakeQuizService(delay: delay)
        case "error": FakeQuizService(result: .failure(.badReply), delay: delay)
        case "limit": FakeQuizService(result: .failure(.server(status: 429)), delay: delay)
        case "offline": FakeQuizService(result: .failure(.noInternet), delay: delay)
        default: nil
        }
    }
}
#endif
