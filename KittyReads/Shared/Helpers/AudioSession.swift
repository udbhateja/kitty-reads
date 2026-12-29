import AVFoundation
import OSLog

/// Turns the iPhone's audio session on and off, away from the main thread.
///
/// `setActive` waits for the system's audio server. On the main thread Xcode marks each call
/// with a purple "AVAudioSession Hang Risk" warning (ticket 5.5), so the players and recorders
/// call this actor instead. AVFoundation also turns the session on by itself the first time
/// a player or recorder gets ready, so they are made and made ready here too.
///
/// Each `begin` that succeeds is paired with one `end`. The session goes off only when
/// the last one ends, so a voice that stops late never turns off the session that a newer
/// voice or the microphone is using.
actor AudioSession {
    static let shared = AudioSession()

    /// How many players and recorders are using the session now.
    private var users = 0

    private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Voice")

    /// Sets how the audio behaves, and turns the session on.
    func begin(
        _ category: AVAudioSession.Category,
        mode: AVAudioSession.Mode,
        options: AVAudioSession.CategoryOptions = []
    ) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(category, mode: mode, options: options)
        try session.setActive(true)
        users += 1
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
    func end() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            Self.log.error("Audio session didn't end: \(error)")
        }
    }
}
