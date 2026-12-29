import AVFoundation

/// May the app use the microphone?
nonisolated enum MicPermission: Sendable {
    /// The iPhone hasn't asked yet. It asks on the first tap of the talk bar.
    case notAsked
    case allowed
    /// The reader said no, now or before. Only the Settings app can change it.
    case denied
}

/// A spoken question, recorded on the phone.
nonisolated struct VoiceRecording: Sendable, Equatable {
    /// An M4A file.
    let audio: Data
    /// In seconds.
    let duration: TimeInterval
    /// The loudest moment, in decibels below full scale: -160 is silence, 0 is as loud as it gets.
    let loudest: Float
}

/// Records spoken questions. The live one uses the iPhone's microphone; a fake in tests.
@MainActor
protocol VoiceRecorder: AnyObject {
    var permission: MicPermission { get }
    /// Shows the iPhone's question about the microphone. True when the reader allows it.
    func askPermission() async -> Bool
    /// Starts recording. Throws `CancellationError` when the task is cancelled before it starts.
    func start() async throws
    /// Stops, and gives back what was recorded.
    func stop() throws -> VoiceRecording
    /// Stops, and throws the recording away.
    func cancel()
}

/// Records with the iPhone's microphone: M4A (AAC), 16 kHz, one channel.
/// 30 seconds is about 120 KB, far under what hear-question takes.
@MainActor
final class PhoneVoiceRecorder: VoiceRecorder {
    private var recorder: AVAudioRecorder?
    private var startedAt: Date?
    private var loudest: Float = -160
    private var meter: Task<Void, Never>?
    private let file = URL.temporaryDirectory.appending(path: "spoken-question.m4a")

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

    func start() async throws {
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
            // Thrown away while the microphone got ready.
            try Task.checkCancellation()
            recorder.isMeteringEnabled = true
            guard recorder.record() else { throw AppError.other("The microphone didn't start.") }
        } catch {
            recorder.deleteRecording()
            endSession()
            throw error
        }
        self.recorder = recorder
        startedAt = .now
        loudest = -160
        // Notes how loud it gets, so a recording with nothing in it is never sent.
        meter = Task { [weak self] in
            while !Task.isCancelled {
                self?.readMeter()
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    func stop() throws -> VoiceRecording {
        guard let recorder, let startedAt else { throw AppError.other("Nothing was recorded.") }
        readMeter()
        let duration = Date.now.timeIntervalSince(startedAt)
        let loudest = loudest
        recorder.stop()
        finish()
        defer { try? FileManager.default.removeItem(at: file) }
        return VoiceRecording(audio: try Data(contentsOf: file), duration: duration, loudest: loudest)
    }

    func cancel() {
        guard let recorder else { return }
        recorder.stop()
        recorder.deleteRecording()
        finish()
    }

    private func readMeter() {
        guard let recorder else { return }
        recorder.updateMeters()
        loudest = max(loudest, recorder.peakPower(forChannel: 0))
    }

    private func finish() {
        meter?.cancel()
        meter = nil
        recorder = nil
        startedAt = nil
        endSession()
    }

    /// Away from the main thread, like `begin`. The microphone has already stopped.
    private func endSession() {
        Task { await AudioSession.shared.end(.recording) }
    }
}

/// For tests and the simulator demo. Gives back `recording` when stopped.
@MainActor
final class FakeVoiceRecorder: VoiceRecorder {
    var permission: MicPermission
    /// What `askPermission` answers. The permission changes to match.
    var allows: Bool
    var recording: VoiceRecording
    /// Makes `start` fail, like a microphone that is busy.
    var startError: AppError?
    /// Runs while `start` gets the microphone ready, where the real one waits for the audio session.
    var whileStarting: (@MainActor () -> Void)?
    /// The microphone comes on even when the task was cancelled while it got ready.
    var ignoresCancel = false
    private(set) var isRecording = false
    private(set) var askCount = 0
    private(set) var cancelCount = 0

    init(
        permission: MicPermission = .allowed,
        allows: Bool = true,
        recording: VoiceRecording = FakeVoiceRecorder.spoken
    ) {
        self.permission = permission
        self.allows = allows
        self.recording = recording
    }

    func askPermission() async -> Bool {
        askCount += 1
        permission = allows ? .allowed : .denied
        return allows
    }

    func start() async throws {
        try Task.checkCancellation()
        if let startError { throw startError }
        whileStarting?()
        if !ignoresCancel { try Task.checkCancellation() }
        isRecording = true
    }

    func stop() throws -> VoiceRecording {
        guard isRecording else { throw AppError.other("Nothing was recorded.") }
        isRecording = false
        return recording
    }

    func cancel() {
        if isRecording { cancelCount += 1 }
        isRecording = false
    }

    /// Two seconds of someone talking.
    static let spoken = VoiceRecording(audio: Data("fake m4a".utf8), duration: 2, loudest: -12)
    /// Two seconds of a quiet room.
    static let quiet = VoiceRecording(audio: Data("fake m4a".utf8), duration: 2, loudest: -70)
}
