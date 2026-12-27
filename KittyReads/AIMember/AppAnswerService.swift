import SwiftUI

extension EnvironmentValues {
    /// Answers the AI member chat. The app sets the live one at its root;
    /// previews set `FakeAnswerService`.
    @Entry var answerService: any AnswerService = MissingAnswerService()
    /// Hears spoken questions and reads answers aloud. The app sets the live one at its root.
    @Entry var voiceService: any VoiceService = MissingVoiceService()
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

/// Where the reader's AI member chats are saved.
enum AppChatStore {
    /// With `-chatDemo`, every question gets the same fake answer. Those chats go to a
    /// throwaway folder, never into the book's real chat, where the fake answer would show
    /// under a real question on the next normal launch (ticket 4.12, B8).
    static func make(demo: Bool = isDemo) -> ChatStore {
        demo ? ChatStore(folder: demoFolder) : ChatStore()
    }

    static let demoFolder = URL.temporaryDirectory.appending(path: "chat-demo", directoryHint: .isDirectory)

    private static var isDemo: Bool {
        #if DEBUG
        ChatDemo.service != nil
        #else
        false
        #endif
    }
}

/// The voice service and microphone the app uses.
enum AppVoice {
    /// Asks our server with the app's one connection, like the answers.
    static func makeService() -> any VoiceService {
        #if DEBUG
        if let demo = ChatDemo.voiceService { return demo }
        #endif
        return ServerVoiceService(server: SupabaseBackend.app)
    }

    /// The iPhone's microphone. Nil means the chat makes the live one.
    static func makeRecorder() -> (any VoiceRecorder)? {
        #if DEBUG
        return ChatDemo.recorder
        #else
        return nil
        #endif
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
///   -voiceDemo hear | silent | error | limit      talking and Listen use a fake (Listen plays a tone)
///   -micDemo loud | quiet | denied                a fake microphone, for when the simulator has none
///   -chatScreen demo                              opens the chat at once with a sample book, no login and no server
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

    static var opensChatScreen: Bool { UserDefaults.standard.string(forKey: "chatScreen") == "demo" }

    static var voiceService: (any VoiceService)? {
        let tone = FakeVoiceService.tone(seconds: 4)
        let delay = Duration.seconds(1.5)
        return switch UserDefaults.standard.string(forKey: "voiceDemo") {
        case "hear": FakeVoiceService(spoken: .success(tone), delay: delay)
        case "silent": FakeVoiceService(heard: .success(HeardQuestion(text: "", language: nil)), spoken: .success(tone), delay: delay)
        case "error": FakeVoiceService(heard: .failure(.server(status: 500)), spoken: .failure(.server(status: 500)), delay: delay)
        case "limit": FakeVoiceService(heard: .failure(.server(status: 429)), spoken: .failure(.server(status: 429)), delay: delay)
        default: nil
        }
    }

    @MainActor static var recorder: (any VoiceRecorder)? {
        switch UserDefaults.standard.string(forKey: "micDemo") {
        case "loud": FakeVoiceRecorder()
        case "quiet": FakeVoiceRecorder(recording: FakeVoiceRecorder.quiet)
        case "denied": FakeVoiceRecorder(permission: .denied, allows: false)
        default: nil
        }
    }

    static let spoilerSample = MemberAnswer(
        kind: .spoiler,
        text: "Uff, jaanna toh mujhe bhi hai! Par yeh baad ke chapters mein hai. Saath mein hi pata chalega.",
        voiceText: "उफ़, जानना तो मुझे भी है! पर यह बाद के चैप्टर्स में है। साथ में ही पता चलेगा।",
        language: .hindi,
        quote: nil,
        suggestions: ["Ab tak kya hua hai?", "Holmes ne kya socha?"]
    )
}

/// The chat on its own, with fakes, for checking its screens in the simulator.
/// Nothing reaches our server or Sarvam. The microphone and speaker are the real ones,
/// unless `-micDemo` is set.
struct ChatScreenDemo: View {
    @State private var model = ChatModel(
        book: FakeBookOpener.sampleBook,
        members: AIMember.members(count: AIMember.defaultCount),
        reachedChapter: 2,
        chapterCount: 15,
        answers: ChatDemo.service ?? FakeAnswerService(delay: .seconds(2)),
        loadIndex: { _ in FakeAnswerService.sampleBook },
        store: ChatStore(folder: .temporaryDirectory.appending(path: "chat-screen-demo")),
        voice: ChatDemo.voiceService ?? FakeVoiceService(delay: .seconds(1.5)),
        recorder: ChatDemo.recorder
    )

    var body: some View {
        NavigationStack {
            ChatView(model: model)
        }
    }
}
#endif
