import Foundation
import Synchronization

/// For tests, previews and the simulator demo. No server, no Sarvam credits.
nonisolated final class FakeVoiceService: VoiceService {
    struct Spoken: Equatable, Sendable {
        let text: String
        let language: AILanguage
        let voice: AIVoice
    }

    let heard: Result<HeardQuestion, AppError>
    let spoken: Result<Data, AppError>
    /// Waits this long first, to show "Sending…" and "Loading…".
    let delay: Duration
    private let log = Mutex<(hearCount: Int, speaks: [Spoken])>((0, []))

    init(
        heard: Result<HeardQuestion, AppError> = .success(FakeVoiceService.sampleQuestion),
        spoken: Result<Data, AppError> = .success(FakeVoiceService.tone(seconds: 3)),
        delay: Duration = .zero
    ) {
        self.heard = heard
        self.spoken = spoken
        self.delay = delay
    }

    /// How many recordings were sent to hear-question.
    var hearCount: Int { log.withLock { $0.hearCount } }
    /// What was sent to speak-answer, in order.
    var speaks: [Spoken] { log.withLock { $0.speaks } }

    func hear(_ audio: Data) async throws -> HeardQuestion {
        log.withLock { $0.hearCount += 1 }
        if delay > .zero { try await Task.sleep(for: delay) }
        return try heard.get()
    }

    func speak(_ text: String, language: AILanguage, voice: AIVoice) async throws -> Data {
        log.withLock { $0.speaks.append(Spoken(text: text, language: language, voice: voice)) }
        if delay > .zero { try await Task.sleep(for: delay) }
        return try spoken.get()
    }

    /// A spoken Hindi question, as hear-question gives it back: English letters.
    static let sampleQuestion = HeardQuestion(text: "Mortimer ki chhadi par kya likha tha?", language: .hindi)

    /// A soft tone, as a WAV file, so the simulator demo has something to play.
    static func tone(seconds: Double) -> Data {
        let rate = 16_000
        let count = Int(Double(rate) * seconds)
        var samples = Data(capacity: count * 2)
        for index in 0..<count {
            let time = Double(index) / Double(rate)
            // 440 Hz, quiet, fading in and out so it doesn't click.
            let fade = min(1, time * 10, (seconds - time) * 10)
            let value = Int16(sin(2 * .pi * 440 * time) * 3_000 * fade)
            withUnsafeBytes(of: value.littleEndian) { samples.append(contentsOf: $0) }
        }
        var file = Data()
        func add(_ text: String) { file.append(contentsOf: Array(text.utf8)) }
        func add<T: FixedWidthInteger>(_ number: T) { withUnsafeBytes(of: number.littleEndian) { file.append(contentsOf: $0) } }
        add("RIFF"); add(UInt32(36 + samples.count)); add("WAVE")
        add("fmt "); add(UInt32(16)); add(UInt16(1)); add(UInt16(1))
        add(UInt32(rate)); add(UInt32(rate * 2)); add(UInt16(2)); add(UInt16(16))
        add("data"); add(UInt32(samples.count))
        file.append(samples)
        return file
    }
}
