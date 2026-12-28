import Foundation

/// The input limits of our Edge Functions, in one place.
/// Numbers match `supabase/functions/translate-question/index.ts`, `ask/index.ts`,
/// `_shared/server.ts`, `_shared/voice.ts`, `hear-question/index.ts` and `read-page/index.ts`. Don’t change one side without the other.
///
/// The server counts with JavaScript's `.length`, which is UTF-16 code units, not letters.
/// One Devanagari letter can be 2 to 4 of them. Use `utf16Length` and `prefix(utf16:)`.
nonisolated enum ServerLimits {
    /// `question`, in translate-question and ask.
    static let question = 1000
    static let bookTitle = 300
    static let author = 200
    /// Earlier chat messages: how many, and how long each one.
    static let historyTurns = 6
    static let historyText = 2000
    /// One passage, and the selected line.
    static let passage = 2500
    /// The longest line translate-line takes: `LIMITS.translate_line.characters` in
    /// `_shared/server.ts`. Sarvam charges by the character.
    static let translateLine = 300
    /// `MAX_IMAGE_BYTES` in read-page: the biggest picture of a PDF page it takes.
    static let pageImage = 1_500_000
    /// How many contents entries find-chapters takes: `LIMITS.find_chapters.entries`.
    static let chapterEntries = 600
    /// The longest printed "Contents" page find-chapters takes: `LIMITS.find_chapters.printed`.
    static let printedContents = 10_000
    /// How many passages ask takes.
    static let passages = 10
    /// `MAX_VOICE_TEXT`: the longest reply the voice reads (SPEC.md: spoken replies up to 1,000 characters).
    static let voiceText = 1000
    /// `MAX_AUDIO_BYTES` in hear-question: the biggest recording it takes.
    static let audioBytes = 1_000_000
    /// The longest spoken question, in seconds (SPEC.md: voice questions up to 30 seconds).
    static let voiceSeconds: TimeInterval = 30
    /// Questions a reader can ask in one day: `LIMITS.translate.user` and `LIMITS.ask.user`
    /// in `supabase/functions/_shared/server.ts`. Each question uses one of each.
    static let dailyQuestions = 50
}

nonisolated extension String {
    /// Empty or only spaces. The server turns away blank text.
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The length the server sees.
    var utf16Length: Int { utf16.count }

    /// The longest start of the text that fits in `limit` UTF-16 code units.
    /// Never cuts a letter in half.
    func prefix(utf16 limit: Int) -> String {
        guard utf16.count > limit else { return self }
        var result = ""
        var length = 0
        for character in self {
            length += character.utf16.count
            if length > limit { break }
            result.append(character)
        }
        return result
    }
}
