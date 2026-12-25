import Foundation
import Observation
import OSLog

/// The Listen button of one answer.
nonisolated enum ListenState: Equatable, Sendable {
    /// `play.fill` and "Listen".
    case ready
    /// "Loading…": the voice is on its way. Can't be tapped.
    case loading
    /// `stop.fill` and "Stop".
    case playing
}

/// Why an answer's voice didn't play. The note strip under it says so.
nonisolated enum VoiceProblem: Equatable, Sendable {
    /// "The voice isn't working. You can still read the answer."
    case notWorking
    /// The server's spoken replies for the day are used up (429).
    /// "Spoken replies are used up for today. You can still read the answer."
    case usedUp
}

/// Reads answers aloud with the member's voice (ticket 5.2).
///
/// - Only one answer plays at a time. Listen on another one stops the first.
/// - The voice reads `voiceText`, the copy in the language's own letters, which the reader never sees.
/// - Each voice is fetched once and kept on the phone, because every fetch costs money.
@MainActor
@Observable
final class ListenModel {
    /// The answer whose voice is loading or playing.
    private(set) var current: UUID?
    private(set) var isPlaying = false
    /// Answers whose voice didn't play, and why.
    private(set) var problems: [UUID: VoiceProblem] = [:]

    private let voice: any VoiceService
    private let player: any VoicePlayer
    private let cache: VoiceCache
    private var task: Task<Void, Never>?

    private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Voice")

    init(voice: any VoiceService, player: any VoicePlayer, cache: VoiceCache = VoiceCache()) {
        self.voice = voice
        self.player = player
        self.cache = cache
    }

    func state(of id: UUID) -> ListenState {
        guard current == id else { return .ready }
        return isPlaying ? .playing : .loading
    }

    /// Listen or Stop. While loading, a tap does nothing.
    func tap(_ id: UUID, text: String, language: AILanguage, voice member: AIVoice) {
        switch state(of: id) {
        case .playing:
            stop()
        case .loading:
            break
        case .ready:
            play(id, text: text, language: language, voice: member)
        }
    }

    /// Stops what is playing or loading: when the mic starts, the tab changes or the chat closes.
    func stop() {
        task?.cancel()
        task = nil
        current = nil
        isPlaying = false
    }

    /// Waits for the voice to load and play. For tests.
    func settled() async {
        await task?.value
    }

    private func play(_ id: UUID, text: String, language: AILanguage, voice member: AIVoice) {
        stop()
        problems[id] = nil
        current = id
        let key = VoiceCache.key(text: text, language: language, voice: member)
        task = Task {
            do {
                let audio = try await audio(for: key, text: text, language: language, voice: member)
                try Task.checkCancellation()
                isPlaying = true
                try await player.play(audio)
            } catch {
                // Stopped by the reader: not a problem.
                if !Task.isCancelled {
                    Self.log.error("Voice didn't play: \(error)")
                    // The day's limit is not a broken voice, so it gets its own words.
                    problems[id] = AppError.from(error) == .server(status: 429) ? .usedUp : .notWorking
                }
            }
            // A newer Listen may have started meanwhile. Leave it alone.
            guard !Task.isCancelled, current == id else { return }
            current = nil
            isPlaying = false
        }
    }

    private func audio(for key: String, text: String, language: AILanguage, voice member: AIVoice) async throws -> Data {
        if let saved = cache.audio(for: key) { return saved }
        let audio = try await voice.speak(text, language: language, voice: member)
        // Kept even if the reader pressed Stop meanwhile: it is paid for.
        do {
            try cache.save(audio, for: key)
        } catch {
            Self.log.error("Voice not kept: \(error)")
        }
        return audio
    }
}
