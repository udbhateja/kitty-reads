import Foundation
import Observation
import OSLog

/// The note strip after talking (DESIGN.md, AI chat).
nonisolated enum TalkNote: Equatable, Sendable {
    /// "I didn't hear anything. Please try again."
    case heardNothing
    /// "That didn't work. Please try again." The recording didn't start, or hear-question failed.
    case didntWork
}

/// The talk bar: tap or hold to talk (ticket 5.1).
///
/// - Hold, then let go: sends. A press shorter than `holdTime` is a tap.
/// - Tap: listens until the next tap, which sends. The X throws it away.
/// - Recording stops by itself at 30 seconds and is sent.
/// - A recording that is too short or too quiet is never sent: "I didn't hear anything."
/// - The microphone is asked for only on the first tap.
@MainActor
@Observable
final class TalkModel {
    enum Phase: Equatable {
        case ready
        /// The finger is down. Letting go sends.
        case holding
        /// Left on by a tap. The next tap sends.
        case tapped
        /// hear-question is turning the recording into text, and the question goes on.
        case sending
    }

    private(set) var phase: Phase = .ready
    private(set) var permission: MicPermission
    private(set) var note: TalkNote?

    /// The heard question goes to the chat. The talk bar says "Sending…" until this returns.
    var onHeard: (@MainActor (HeardQuestion) async -> Void)?
    /// hear-question said the day's limit is reached (429).
    var onDailyLimit: (@MainActor () -> Void)?

    var isRecording: Bool { phase == .holding || phase == .tapped }

    private let recorder: any VoiceRecorder
    private let voice: any VoiceService
    private let now: () -> Date
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private var pressedAt: Date?
    private var limitTimer: Task<Void, Never>?
    private var sending: Task<Void, Never>?
    /// The microphone is starting. It starts away from the main thread (ticket 5.5).
    private var starting: Task<Void, Never>?
    /// Counts each start, so an older start that ends late never clears a newer one.
    private var startCount = 0

    /// Shorter than this is a tap, as in the design.
    static let holdTime: TimeInterval = 0.35
    /// Shorter than this is not a question.
    static let shortest: TimeInterval = 0.5
    /// Quieter than this (decibels below full scale) is a quiet room, not a voice.
    /// Talking near the phone is about -25 to -5.
    static let quietest: Float = -45

    private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Voice")

    init(
        recorder: any VoiceRecorder,
        voice: any VoiceService,
        now: @escaping () -> Date = Date.init,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.recorder = recorder
        self.voice = voice
        self.now = now
        self.sleep = sleep
        permission = recorder.permission
    }

    /// Reads the permission again, for example after the reader comes back from Settings.
    func refreshPermission() {
        permission = recorder.permission
    }

    // MARK: The talk bar

    /// The finger touches the talk bar.
    func press() {
        switch phase {
        case .tapped:
            send()
        case .ready:
            pressedAt = nil
            guard startRecording() else { return }
            phase = .holding
            pressedAt = now()
        case .holding, .sending:
            break
        }
    }

    /// The finger lifts. `inside` is false when it slid off the bar first: then nothing is sent.
    func release(inside: Bool = true) {
        guard phase == .holding else { return }
        guard inside else { return cancel() }
        if let pressedAt, now().timeIntervalSince(pressedAt) >= Self.holdTime {
            send()
        } else {
            phase = .tapped
        }
    }

    /// One tap, as VoiceOver does it: the first starts, the second sends.
    func tap() {
        switch phase {
        case .ready:
            guard startRecording() else { return }
            phase = .tapped
        case .tapped, .holding:
            send()
        case .sending:
            break
        }
    }

    /// The X, leaving the chat, or the app going to the background: throws the recording away.
    func cancel() {
        guard isRecording else { return }
        starting?.cancel()
        recorder.cancel()
        stopTimer()
        phase = .ready
    }

    /// Waits for a question on its way. For tests.
    func settled() async {
        await sending?.value
    }

    /// Waits for the microphone to start. For tests.
    func started() async {
        await starting?.value
    }

    // MARK: Recording

    /// Starts recording, or asks for the microphone first. False when it didn't start.
    /// The talk bar changes at once; the microphone is on a moment later.
    private func startRecording() -> Bool {
        refreshPermission()
        switch permission {
        case .notAsked:
            // Only the first tap asks. The reader taps again to talk.
            Task {
                _ = await recorder.askPermission()
                refreshPermission()
            }
            return false
        case .denied:
            return false
        case .allowed:
            break
        }
        note = nil
        startCount += 1
        let number = startCount
        starting = Task {
            defer { if startCount == number { starting = nil } }
            do {
                try await recorder.start()
            } catch {
                // Thrown away or sent while it started: that is already handled.
                guard !Task.isCancelled else { return }
                Self.log.error("Recording didn't start: \(error)")
                stopTimer()
                note = .didntWork
                phase = .ready
                return
            }
            // Thrown away or sent just as it started.
            if Task.isCancelled { recorder.cancel() }
        }
        limitTimer = Task { [sleep] in
            do {
                try await sleep(ServerLimits.voiceSeconds)
            } catch {
                return
            }
            // 30 seconds: the recording stops by itself and is sent.
            send()
        }
        return true
    }

    private func stopTimer() {
        limitTimer?.cancel()
        limitTimer = nil
    }

    private func send() {
        guard isRecording else { return }
        stopTimer()
        if let starting {
            // So short that the microphone hadn't started yet.
            starting.cancel()
            recorder.cancel()
            note = .heardNothing
            phase = .ready
            return
        }
        let recording: VoiceRecording
        do {
            recording = try recorder.stop()
        } catch {
            Self.log.error("Recording didn't stop: \(error)")
            note = .didntWork
            phase = .ready
            return
        }
        // Too short or too quiet: nothing is sent, so no credits are used.
        guard recording.duration >= Self.shortest, recording.loudest >= Self.quietest else {
            note = .heardNothing
            phase = .ready
            return
        }
        phase = .sending
        sending = Task {
            await hear(recording)
            phase = .ready
        }
    }

    private func hear(_ recording: VoiceRecording) async {
        do {
            let heard = try await voice.hear(recording.audio)
            guard !heard.text.isBlank else {
                note = .heardNothing
                return
            }
            await onHeard?(heard)
        } catch {
            let error = AppError.from(error)
            Self.log.error("Spoken question not heard: \(error)")
            if error == .server(status: 429) {
                onDailyLimit?()
            } else {
                note = .didntWork
            }
        }
    }
}
