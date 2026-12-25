import SwiftUI

extension EnvironmentValues {
    /// Answers the AI member chat. The app sets the live one at its root;
    /// previews set `FakeAnswerService`.
    @Entry var answerService: any AnswerService = MissingAnswerService()
}

/// The answer service the app uses.
enum AppAnswerService {
    /// Asks our server with the app's one connection, so the chat uses the login's session.
    static func make() -> any AnswerService {
        #if DEBUG
        if let demo = ChatDemo.service { return demo }
        #endif
        return ServerAnswerService(server: SupabaseBackend.app)
    }
}

/// Used when no view above sets an answer service. Every question says "That didn't work."
nonisolated struct MissingAnswerService: AnswerService {
    func answer(_ question: ReaderQuestion, in book: BookIndex) async throws -> MemberAnswer {
        throw AppError.server(status: nil)
    }
}

#if DEBUG
/// For checking the chat in the simulator with no server calls and no Sarvam credits.
///
///   -chatDemo answer | spoiler | error | limit   answers with a fake after 2 seconds
///   -chatOffline YES                              the chat acts as if there is no internet
///   -aiMembers 1                                  one, two or three AI members
enum ChatDemo {
    static var service: (any AnswerService)? {
        let delay = Duration.seconds(2)
        return switch UserDefaults.standard.string(forKey: "chatDemo") {
        case "answer": FakeAnswerService(delay: delay)
        case "spoiler": FakeAnswerService(result: .success(spoilerSample), delay: delay)
        case "error": FakeAnswerService(result: .failure(.badReply), delay: delay)
        case "limit": FakeAnswerService(result: .failure(.server(status: 429)), delay: delay)
        default: nil
        }
    }

    static var isOffline: Bool { UserDefaults.standard.bool(forKey: "chatOffline") }

    static let spoilerSample = MemberAnswer(
        kind: .spoiler,
        text: "Uff, jaanna toh mujhe bhi hai! Par yeh baad ke chapters mein hai. Saath mein hi pata chalega.",
        voiceText: "उफ़, जानना तो मुझे भी है! पर यह बाद के चैप्टर्स में है। साथ में ही पता चलेगा।",
        language: .hindi,
        quote: nil,
        suggestions: ["Ab tak kya hua hai?", "Holmes ne kya socha?"]
    )
}
#endif
