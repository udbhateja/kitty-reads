import AVFoundation
import OSLog

/// Plays an answer's voice. The live one uses the iPhone's speaker; a fake in tests.
@MainActor
protocol VoicePlayer: AnyObject {
    /// Plays the audio to its end. Cancelling the task stops it at once.
    /// Throws when the audio can't play.
    func play(_ audio: Data) async throws
}

/// Plays with `AVAudioPlayer`. It plays even when the iPhone's silent switch is on,
/// because the reader tapped Listen.
@MainActor
final class PhoneVoicePlayer: NSObject, VoicePlayer, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private var ended: CheckedContinuation<Void, Error>?
    /// Counts each play, so a late stop for an older one never stops a newer one.
    private var playCount = 0

    private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Voice")

    func play(_ audio: Data) async throws {
        stopNow()
        try Task.checkCancellation()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio)
        try session.setActive(true)
        defer { endSession() }

        let player = try AVAudioPlayer(data: audio)
        player.delegate = self
        self.player = player
        playCount += 1
        let number = playCount
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                ended = continuation
                if !player.play() {
                    end(throwing: AppError.other("The voice didn't play."))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, playCount == number else { return }
                stopNow()
            }
        }
    }

    /// Stops what is playing. The `play` call waiting for it returns.
    private func stopNow() {
        player?.stop()
        end(throwing: nil)
    }

    private func end(throwing error: Error?) {
        player?.delegate = nil
        player = nil
        guard let ended else { return }
        self.ended = nil
        if let error {
            ended.resume(throwing: error)
        } else {
            ended.resume()
        }
    }

    private func endSession() {
        guard player == nil else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            Self.log.error("Audio session didn't end: \(error)")
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finished = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            self?.end(finished, throwing: flag ? nil : AppError.other("The voice stopped."))
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        let failed = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            self?.end(failed, throwing: AppError.other("The voice didn't play."))
        }
    }

    /// Ends the play only if `which` is still the one playing.
    private func end(_ which: ObjectIdentifier, throwing error: Error?) {
        guard let player, ObjectIdentifier(player) == which else { return }
        end(throwing: error)
    }
}

/// For tests. Plays until `finish()` is called or the task is cancelled.
@MainActor
final class FakeVoicePlayer: VoicePlayer {
    /// Makes `play` fail, like audio that doesn't decode.
    var playError: AppError?
    private(set) var played: [Data] = []
    private var waiting: [Int: CheckedContinuation<Void, Never>] = [:]

    var isPlaying: Bool { !waiting.isEmpty }

    func play(_ audio: Data) async throws {
        if let playError { throw playError }
        played.append(audio)
        let number = played.count
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume()
                } else {
                    waiting[number] = continuation
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.end(number) }
        }
    }

    /// The audio reaches its end.
    func finish() {
        for number in waiting.keys { end(number) }
    }

    private func end(_ number: Int) {
        waiting.removeValue(forKey: number)?.resume()
    }
}
