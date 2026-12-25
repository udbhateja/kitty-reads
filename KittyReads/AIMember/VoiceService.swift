import CryptoKit
import Foundation

/// The voice each AI member speaks with (SPEC.md, "Members"). Bulbul v3 speaker names.
/// Matches `VOICES` in `supabase/functions/speak-answer/index.ts`.
nonisolated enum AIVoice: String, Encodable, Sendable {
    case ishita
    case shubh
    case priya
}

nonisolated extension AIMember {
    /// Margo `ishita`, Quill `shubh`, Paige `priya`. A new name (ticket 4.7) keeps the voice.
    var voice: AIVoice {
        switch self {
        case .margo: .ishita
        case .quill: .shubh
        case .paige: .priya
        }
    }
}

/// What hear-question heard: `{ "text": "...", "language": "hi-IN" }`.
nonisolated struct HeardQuestion: CheckedReply, Equatable {
    /// In English letters, for the chat. Empty when nothing was heard.
    let text: String
    /// Nil when it isn't one of the languages the AI member speaks.
    let language: AILanguage?

    init(text: String, language: AILanguage?) {
        self.text = text
        self.language = language
    }

    private enum CodingKeys: String, CodingKey { case text, language }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try container.decode(String.self, forKey: .text)
        // A language we don't know is not an error: the question still works, in English.
        language = try container.decodeIfPresent(String.self, forKey: .language).flatMap(AILanguage.init(rawValue:))
    }

    func check() throws {
        // The chat shows English letters only.
        if !text.isEnglishLetters {
            throw ReplyCheckError(reason: "text is not in English letters")
        }
    }
}

/// Turns a spoken question into text, and reads answers aloud.
/// The live one asks our server, which asks Sarvam (Saaras and Bulbul). A fake in tests and previews.
protocol VoiceService: Sendable {
    /// hear-question: an M4A recording of up to 30 seconds. Throws `AppError`.
    func hear(_ audio: Data) async throws -> HeardQuestion
    /// speak-answer: reads `text` (the answer's `voiceText`, in the language's own letters) aloud.
    /// Returns an MP3 file. Throws `AppError`.
    func speak(_ text: String, language: AILanguage, voice: AIVoice) async throws -> Data
}

/// Asks our server. Each call uses one of the day's voice uses there, so nothing here retries.
nonisolated struct ServerVoiceService: VoiceService {
    let server: any EdgeFunctionService

    func hear(_ audio: Data) async throws -> HeardQuestion {
        // The server turns a bigger file away with a 413, so don't send it.
        guard !audio.isEmpty, audio.count <= ServerLimits.audioBytes else { throw AppError.server(status: 413) }
        return try await server.call(
            "hear-question",
            body: HearRequest(audio: audio.base64EncodedString()),
            as: HeardQuestion.self
        )
    }

    func speak(_ text: String, language: AILanguage, voice: AIVoice) async throws -> Data {
        let words = Self.spokenText(text)
        guard !words.isBlank else { throw AppError.badReply }
        let reply = try await server.call(
            "speak-answer",
            body: SpeakRequest(text: words, language: language, voice: voice),
            as: SpokenAnswer.self
        )
        guard let audio = Data(base64Encoded: reply.audio) else { throw AppError.badReply }
        return audio
    }

    /// The text cut to what the server reads (1,000 UTF-16 units). Answers are much shorter,
    /// but if one isn't, it stops at the end of a sentence, not in the middle of a word.
    static func spokenText(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf16Length > ServerLimits.voiceText else { return trimmed }
        let cut = trimmed.prefix(utf16: ServerLimits.voiceText)
        guard let end = cut.lastIndex(where: { ".!?।॥".contains($0) }) else { return cut }
        return String(cut[...end])
    }
}

/// Keeps each answer's voice on the phone, so Listen costs only once.
/// Files go in Caches, which the iPhone may clear when it needs room. Then Listen asks again.
nonisolated struct VoiceCache: Sendable {
    let folder: URL

    init(folder: URL = .cachesDirectory.appending(path: "Voices", directoryHint: .isDirectory)) {
        self.folder = folder
    }

    /// The same words in the same voice give the same key.
    static func key(text: String, language: AILanguage, voice: AIVoice) -> String {
        let digest = SHA256.hash(data: Data("\(voice.rawValue)|\(language.rawValue)|\(text)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func audio(for key: String) -> Data? {
        try? Data(contentsOf: file(for: key))
    }

    func save(_ audio: Data, for key: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try audio.write(to: file(for: key), options: .atomic)
    }

    private func file(for key: String) -> URL {
        folder.appending(path: "\(key).mp3")
    }
}

/// Used when no view above sets a voice service. Talking and Listen don't work.
nonisolated struct MissingVoiceService: VoiceService {
    func hear(_ audio: Data) async throws -> HeardQuestion { throw AppError.server(status: nil) }
    func speak(_ text: String, language: AILanguage, voice: AIVoice) async throws -> Data { throw AppError.server(status: nil) }
}

// MARK: - Server shapes

// Field names match `supabase/functions/hear-question/index.ts`
// and `supabase/functions/speak-answer/index.ts`. Don't change one side without the other.

private nonisolated struct HearRequest: Encodable, Sendable {
    /// M4A, in base64.
    let audio: String
}

private nonisolated struct SpeakRequest: Encodable, Sendable {
    let text: String
    let language: AILanguage
    let voice: AIVoice
}

/// What speak-answer returns: `{ "audio": "<MP3 in base64>" }`.
nonisolated struct SpokenAnswer: CheckedReply {
    let audio: String

    func check() throws {
        if audio.isEmpty || Data(base64Encoded: audio) == nil {
            throw ReplyCheckError(reason: "audio is not base64")
        }
    }
}
