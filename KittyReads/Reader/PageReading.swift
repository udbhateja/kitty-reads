import Foundation
import Observation
import OSLog

/// "Read page" on a scanned PDF page: its words, read by Sarvam Document AI, and Listen
/// (ticket 2.3.2). It lives while the words are on screen.
///
/// Only the page on screen is sent, as a picture, and only because the reader tapped.
@MainActor
@Observable
final class PageReading {
    enum State: Equatable {
        case loading
        case read(String)
        /// Read, but the page has no words.
        case empty
        /// The day's pages are used up.
        case limit
        case offline
        case failed
    }

    /// The page, from 1.
    let page: Int
    private(set) var language: AILanguage
    private(set) var state: State = .loading
    /// The Listen button, and why the voice didn't play, if it didn't.
    private(set) var listen: ListenState = .ready
    private(set) var voiceProblem: VoiceProblem?

    private let pages: any PDFPageSource
    private let reader: any PageReader
    private let voice: any VoiceService
    private let member: AIVoice
    private let player: any VoicePlayer
    private let cache: VoiceCache
    private let languages: PageLanguage
    /// So going back to a language doesn't count, or cost, a second time.
    private var done: [AILanguage: String] = [:]
    private var listenTask: Task<Void, Never>?

    private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "ReadPage")

    init(
        page: Int,
        pages: any PDFPageSource,
        reader: any PageReader,
        voice: any VoiceService,
        member: AIVoice,
        player: (any VoicePlayer)? = nil,
        cache: VoiceCache = VoiceCache(),
        languages: PageLanguage = PageLanguage()
    ) {
        self.page = page
        self.pages = pages
        self.reader = reader
        self.voice = voice
        self.member = member
        self.player = player ?? PhoneVoicePlayer()
        self.cache = cache
        self.languages = languages
        language = languages.language
    }

    /// From the language menu: the language the page is written in. Kept for the next page.
    func pick(_ language: AILanguage) {
        guard language != self.language else { return }
        stopListening()
        self.language = language
        state = .loading
        languages.remember(language)
    }

    /// Reads the page in `language`. The view calls it when it shows, when the language
    /// changes, and from "Try again".
    func load() async {
        let language = language
        if let text = done[language] {
            state = text.isBlank ? .empty : .read(text)
            return
        }
        state = .loading
        do {
            let picture = try pages.picture(ofPage: page)
            let text = try await reader.read(picture, language: language).trimmingCharacters(in: .whitespacesAndNewlines)
            done[language] = text
            // Another language may have been picked while this one was on its way.
            if language == self.language { state = text.isBlank ? .empty : .read(text) }
        } catch {
            guard !Task.isCancelled, language == self.language else { return }
            Self.log.error("Page not read: \(error)")
            state = switch AppError.from(error) {
            case .noInternet: .offline
            case .server(status: 429): .limit
            default: .failed
            }
        }
    }

    /// Listen or Stop. While loading, a tap does nothing.
    func tapListen() {
        switch listen {
        case .playing: stopListening()
        case .loading: break
        case .ready: startListening()
        }
    }

    /// Stops the voice: on Stop, a new language and when the words close.
    func stopListening() {
        listenTask?.cancel()
        listenTask = nil
        listen = .ready
    }

    /// Waits for the voice to finish. For tests.
    func listened() async {
        await listenTask?.value
    }

    private func startListening() {
        guard case .read(let text) = state else { return }
        stopListening()
        voiceProblem = nil
        listen = .loading
        let language = language
        listenTask = Task {
            do {
                // The voice reads 1,000 characters at a time, so a page plays in parts.
                for part in Self.parts(of: text) {
                    let key = VoiceCache.key(text: part, language: language, voice: member)
                    let audio: Data
                    if let saved = cache.audio(for: key) {
                        audio = saved
                    } else {
                        if listen != .playing { listen = .loading }
                        audio = try await voice.speak(part, language: language, voice: member)
                        try? cache.save(audio, for: key)
                    }
                    try Task.checkCancellation()
                    listen = .playing
                    try await player.play(audio)
                    try Task.checkCancellation()
                }
            } catch {
                if !Task.isCancelled {
                    Self.log.error("Page voice didn't play: \(error)")
                    voiceProblem = AppError.from(error) == .server(status: 429) ? .usedUp : .notWorking
                }
            }
            guard !Task.isCancelled else { return }
            listen = .ready
        }
    }

    /// The page's words in parts the voice takes, each ending at a sentence, or a space
    /// when a sentence is longer than one part.
    nonisolated static func parts(of text: String, limit: Int = ServerLimits.voiceText) -> [String] {
        var parts: [String] = []
        var rest = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        while !rest.isEmpty {
            if rest.utf16.count <= limit {
                parts.append(String(rest))
                break
            }
            let cut = String(rest).prefix(utf16: limit)
            let end = cut.lastIndex(where: { ".!?।॥\n".contains($0) }) ?? cut.lastIndex(of: " ")
            let part = end.map { String(cut[...$0]) } ?? cut
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { parts.append(trimmed) }
            rest = rest.dropFirst(part.count).drop(while: { $0.isWhitespace })
        }
        return parts
    }
}

/// The language picked for reading a page, kept on the phone. English until one is
/// picked, because books here are mostly English.
nonisolated struct PageLanguage: Sendable {
    /// nil for the app's own settings. Tests use their own.
    private let suiteName: String?

    static let key = "pageLanguage"

    init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    var language: AILanguage {
        defaults.string(forKey: Self.key).flatMap(AILanguage.init(rawValue:)) ?? .english
    }

    func remember(_ language: AILanguage) {
        defaults.set(language.rawValue, forKey: Self.key)
    }

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }
}
