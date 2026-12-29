import AVFoundation
import OSLog

/// Turns the iPhone's audio session on and off, away from the main thread.
///
/// `setActive` waits for the system's audio server. On the main thread Xcode marks each call
/// with a purple "AVAudioSession Hang Risk" warning (ticket 5.5), so the players and recorders
/// call this actor instead. AVFoundation also turns the session on by itself the first time
/// a player or recorder gets ready, so they are made and made ready here too.
///
/// Each `begin` that succeeds is paired with one `end` for the same use. The session goes off
/// only when the last one ends, so a voice that stops late never turns off the session that
/// a newer voice or the microphone is using.
///
/// The microphone always keeps working. A voice that begins while something records joins it
/// under play-and-record, out of the speaker, instead of switching the session to playback,
/// which would stop the recording. `AudioUsers` holds these rules, so tests check them
/// without the real session.
actor AudioSession {
    static let shared = AudioSession()

    /// Who is using the session now.
    private var users = AudioUsers()

    private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Voice")

    /// Sets how the audio behaves for `use`, and turns the session on.
    func begin(_ use: AudioUse) throws {
        let session = AVAudioSession.sharedInstance()
        if users.setsCategory(for: use) {
            switch use {
            case .playing:
                // Plays even with the silent switch on, because the reader asked for it.
                try session.setCategory(.playback, mode: .spokenAudio)
            case .recording:
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            }
        }
        try session.setActive(true)
        users.began(use)
    }

    /// A player for `audio`, ready to play.
    func player(for audio: Data) throws -> sending AVAudioPlayer {
        let player = try AVAudioPlayer(data: audio)
        player.prepareToPlay()
        return player
    }

    /// A player for a recording on the phone, ready to play.
    func player(contentsOf file: URL) throws -> sending AVAudioPlayer {
        let player = try AVAudioPlayer(contentsOf: file)
        player.prepareToPlay()
        return player
    }

    /// A recorder into `file`, ready to record: M4A (AAC), 16 kHz, one channel, 32 kbps.
    /// Spoken questions and meetings use the same settings.
    func recorder(to file: URL) throws -> sending AVAudioRecorder {
        let recorder = try AVAudioRecorder(url: file, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ])
        recorder.prepareToRecord()
        return recorder
    }

    /// Turns the session on again after a phone call, for a recorder that already began.
    func resume() throws {
        try AVAudioSession.sharedInstance().setActive(true)
    }

    /// One player or recorder is done. When no one is left, the session goes off
    /// and other apps' audio comes back.
    func end(_ use: AudioUse) {
        guard users.ended(use) else {
            // An end with no begin. Turning the session off could stop a voice or the microphone.
            Self.log.error("Audio session ended more often than it began (\(String(describing: use), privacy: .public))")
            return
        }
        guard users.isEmpty else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            Self.log.error("Audio session didn't end: \(error)")
        }
    }
}

/// What the audio session is used for.
nonisolated enum AudioUse: Sendable, Equatable {
    /// An answer's voice, or a bit of a meeting.
    case playing
    /// A spoken question, or a meeting.
    case recording
}

/// Who is using the audio session, so one user never breaks another (ticket 5.5).
///
/// Recording always sets its own category: play-and-record, in which a voice still playing
/// goes on. A voice sets playback only while nothing records. Otherwise it joins the
/// recording's play-and-record, because switching to playback would stop the microphone.
nonisolated struct AudioUsers: Equatable, Sendable {
    private(set) var playing = 0
    private(set) var recording = 0

    /// No one is using the session, so it can go off.
    var isEmpty: Bool { playing == 0 && recording == 0 }

    /// Whether `begin` for `use` sets its own category, or joins the one already set.
    func setsCategory(for use: AudioUse) -> Bool {
        use == .recording || recording == 0
    }

    mutating func began(_ use: AudioUse) {
        switch use {
        case .playing: playing += 1
        case .recording: recording += 1
        }
    }

    /// False when nothing was using it that way: an end with no begin, which changes nothing.
    @discardableResult
    mutating func ended(_ use: AudioUse) -> Bool {
        switch use {
        case .playing:
            guard playing > 0 else { return false }
            playing -= 1
        case .recording:
            guard recording > 0 else { return false }
            recording -= 1
        }
        return true
    }
}
