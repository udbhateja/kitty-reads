import AVFoundation
import OSLog
import UIKit

/// A meeting's recording, once stopped.
nonisolated struct MeetingAudio: Sendable, Equatable {
    /// In seconds.
    let seconds: TimeInterval
    /// The loudest moment, in decibels below full scale: -160 is silence.
    let loudest: Float
}

/// Records a club meeting into a file. The live one uses the iPhone's microphone; a fake in tests.
@MainActor
protocol MeetingRecorder: AnyObject {
    var permission: MicPermission { get }
    /// Shows the iPhone's question about the microphone. True when the reader allows it.
    func askPermission() async -> Bool
    /// Starts recording into `file`. Throws `CancellationError` when the task is cancelled before it starts.
    func start(to file: URL) async throws
    /// How long it has recorded so far.
    var elapsed: TimeInterval { get }
    /// Stops, and keeps the file.
    func stop() -> MeetingAudio
    /// Stops, and deletes the file.
    func cancel()
}

/// Records with the iPhone's microphone, with the same settings as a spoken question:
/// M4A (AAC), 16 kHz, one channel, 32 kbps. 10 minutes is about 2.4 MB.
///
/// The screen stays on while it records, and it goes on when the phone is locked
/// (background audio), so a meeting isn't cut short.
@MainActor
final class PhoneMeetingRecorder: MeetingRecorder {
    private var recorder: AVAudioRecorder?
    private var loudest: Float = -160
    private var meter: Task<Void, Never>?
    private var interruptions: Task<Void, Never>?

    private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Recap")

    var permission: MicPermission {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: .allowed
        case .denied: .denied
        default: .notAsked
        }
    }

    func askPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    var elapsed: TimeInterval { recorder?.currentTime ?? 0 }

    func start(to file: URL) async throws {
        cancel()
        try await AudioSession.shared.begin(.recording)
        let recorder: AVAudioRecorder
        do {
            recorder = try await AudioSession.shared.recorder(to: file)
        } catch {
            endSession()
            throw error
        }
        do {
            // Left while the microphone got ready.
            try Task.checkCancellation()
            recorder.isMeteringEnabled = true
            guard recorder.record(forDuration: RecapRules.longest) else {
                throw AppError.other("The microphone didn't start.")
            }
        } catch {
            recorder.deleteRecording()
            endSession()
            throw error
        }
        self.recorder = recorder
        loudest = -160
        UIApplication.shared.isIdleTimerDisabled = true
        meter = Task { [weak self] in
            while !Task.isCancelled {
                self?.readMeter()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        // A phone call pauses the recording. It goes on when the call ends.
        interruptions = Task { [weak self] in
            for await note in NotificationCenter.default.notifications(named: AVAudioSession.interruptionNotification) {
                if Self.resumes(after: note.userInfo) { await self?.resume() }
            }
        }
    }

    /// Whether the recording goes on after an interruption: only when it has ended and the
    /// iPhone says it may. The iPhone pauses the recording by itself when one begins.
    nonisolated static func resumes(after info: [AnyHashable: Any]?) -> Bool {
        let type = (info?[AVAudioSessionInterruptionTypeKey] as? UInt)
            .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
        guard type == .ended else { return false }
        let options = AVAudioSession.InterruptionOptions(rawValue: info?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
        return options.contains(.shouldResume)
    }

    func stop() -> MeetingAudio {
        readMeter()
        let audio = MeetingAudio(seconds: recorder?.currentTime ?? 0, loudest: loudest)
        recorder?.stop()
        finish()
        return audio
    }

    func cancel() {
        guard let recorder else { return }
        recorder.stop()
        recorder.deleteRecording()
        finish()
    }

    private func resume() async {
        guard let recorder, !recorder.isRecording else { return }
        do {
            try await AudioSession.shared.resume()
            // Still the same meeting, and not stopped meanwhile.
            guard self.recorder === recorder else { return }
            // After a pause the limit counts the whole file, the part before the call too,
            // so the meeting stays under 10 minutes. Plain record() would drop the limit.
            guard recorder.record(forDuration: RecapRules.longest) else {
                Self.log.error("Recording didn't go on after a call.")
                return
            }
        } catch {
            Self.log.error("Recording didn't go on after a call: \(error)")
        }
    }

    private func readMeter() {
        guard let recorder else { return }
        recorder.updateMeters()
        loudest = max(loudest, recorder.peakPower(forChannel: 0))
    }

    private func finish() {
        meter?.cancel()
        meter = nil
        interruptions?.cancel()
        interruptions = nil
        recorder = nil
        UIApplication.shared.isIdleTimerDisabled = false
        endSession()
    }

    /// Away from the main thread, like `begin`. The microphone has already stopped.
    private func endSession() {
        Task { await AudioSession.shared.end(.recording) }
    }
}

/// For tests. Writes a small file, and `elapsed` is whatever the test sets.
@MainActor
final class FakeMeetingRecorder: MeetingRecorder {
    var permission: MicPermission
    /// What `askPermission` answers. The permission changes to match.
    var allows: Bool
    var elapsed: TimeInterval = 0
    var loudest: Float = -12
    var startError: AppError?
    private(set) var isRecording = false
    private(set) var askCount = 0
    private var file: URL?

    init(permission: MicPermission = .allowed, allows: Bool = true) {
        self.permission = permission
        self.allows = allows
    }

    func askPermission() async -> Bool {
        askCount += 1
        permission = allows ? .allowed : .denied
        return allows
    }

    func start(to file: URL) async throws {
        try Task.checkCancellation()
        if let startError { throw startError }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("fake m4a".utf8).write(to: file)
        self.file = file
        isRecording = true
    }

    func stop() -> MeetingAudio {
        isRecording = false
        return MeetingAudio(seconds: elapsed, loudest: loudest)
    }

    func cancel() {
        if let file { try? FileManager.default.removeItem(at: file) }
        isRecording = false
    }
}

// MARK: - Listen in Names

/// Plays a short bit of the recording, so the reader can tell whose voice it is.
@MainActor
protocol ClipPlayer: AnyObject {
    /// Plays `length` seconds of `file` from `start`, then stops by itself.
    /// Cancelling the task stops it at once.
    func play(_ file: URL, from start: TimeInterval, length: TimeInterval) async throws
}

/// Plays with `AVAudioPlayer`, even with the silent switch on, because the reader tapped Listen.
@MainActor
final class PhoneClipPlayer: ClipPlayer {
    private var player: AVAudioPlayer?

    func play(_ file: URL, from start: TimeInterval, length: TimeInterval) async throws {
        player?.stop()
        // Away from the main thread (ticket 5.5).
        try await AudioSession.shared.begin(.playing)
        defer { Task { await AudioSession.shared.end(.playing) } }
        let player = try await AudioSession.shared.player(contentsOf: file)
        // Stopped while the voice got ready.
        if Task.isCancelled { return }
        // Only one bit plays: the newest.
        self.player?.stop()
        self.player = player
        player.currentTime = min(start, max(0, player.duration - 0.5))
        defer {
            player.stop()
            if self.player === player { self.player = nil }
        }
        guard player.play() else { throw AppError.other("The voice didn't play.") }
        // Stops at the end of the bit, or when the task is cancelled.
        try? await Task.sleep(for: .seconds(length))
    }
}

/// For tests. Notes what was played and returns at once.
@MainActor
final class FakeClipPlayer: ClipPlayer {
    private(set) var played: [(start: TimeInterval, length: TimeInterval)] = []

    func play(_ file: URL, from start: TimeInterval, length: TimeInterval) async throws {
        played.append((start, length))
    }
}

// MARK: - The day's recap

/// Remembers that today's recap is used, so the Recaps tab shows the daily limit strip
/// and keeps the record bar turned off until tomorrow (DESIGN.md, Meeting recap, "Daily limit").
///
/// The server keeps the real count: it counts a recap when the recording is sent, and gives it back
/// when making it fails. "Tomorrow" is the phone's next calendar day.
@MainActor
final class RecapLimit {
    private let defaults: UserDefaults
    private let calendar: Calendar
    private let now: () -> Date

    /// One per person, like the server's count, so someone else signing in on this phone can still record.
    private let key: String

    init(userID: UUID, defaults: UserDefaults = .standard, calendar: Calendar = .current, now: @escaping () -> Date = Date.init) {
        self.key = "recapDailyLimitDay-\(userID.uuidString)"
        self.defaults = defaults
        self.calendar = calendar
        self.now = now
    }

    var isReached: Bool {
        guard let day = defaults.object(forKey: key) as? Date else { return false }
        return calendar.isDate(day, inSameDayAs: now())
    }

    /// A recording was sent, or the server said 429.
    func reached() {
        defaults.set(now(), forKey: key)
    }

    /// Making the recap failed, so the server gave the day's recap back.
    func givenBack() {
        defaults.removeObject(forKey: key)
    }
}
