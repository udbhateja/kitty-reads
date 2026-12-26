import Foundation
import PDFKit
import Testing
import UIKit
@testable import KittyReads

/// Its own settings, empty at the start.
private func emptySettings() -> String {
    "ReadPageTests-\(UUID().uuidString)"
}

private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3])

struct ServerPageReaderTests {
    @Test func sendsThePictureAndLanguageAndGivesTheWords() async throws {
        let server = FakeBackend()
        await server.setReply(for: "read-page", data: Data(#"{"text":"Mr. Holmes sat down."}"#.utf8))

        let text = try await ServerPageReader(server: server).read(jpeg, language: .hindi)

        #expect(text == "Mr. Holmes sat down.")
        let body = try #require(await server.sentBodies.first)
        #expect(body.function == "read-page")
        let sent = try #require(try JSONSerialization.jsonObject(with: body.body) as? [String: Any])
        #expect(sent["image"] as? String == jpeg.base64EncodedString())
        #expect(sent["language"] as? String == "hi-IN")
    }

    @Test func waitsWithTheJobUntilThePageIsRead() async throws {
        let server = FakeBackend()
        await server.setReplies(for: "read-page", [
            .success(Data(#"{"job":"j1.1.sig"}"#.utf8)),
            .success(Data(#"{"job":"j1.1.sig"}"#.utf8)),
            .success(Data(#"{"text":"Read at last."}"#.utf8)),
        ])

        let text = try await ServerPageReader(server: server).read(jpeg, language: .english)

        #expect(text == "Read at last.")
        let bodies = await server.sentBodies
        #expect(bodies.count == 3)
        // Only the first call sends the picture. The others send the job alone.
        for body in bodies.dropFirst() {
            let sent = try #require(try JSONSerialization.jsonObject(with: body.body) as? [String: Any])
            #expect(sent.keys.sorted() == ["job"])
            #expect(sent["job"] as? String == "j1.1.sig")
        }
    }

    @Test func givesUpAfterTheLastWait() async {
        let server = FakeBackend()
        await server.setReply(for: "read-page", data: Data(#"{"job":"j1.1.sig"}"#.utf8))
        await #expect(throws: AppError.server(status: nil)) {
            try await ServerPageReader(server: server, maxWaits: 2).read(jpeg, language: .english)
        }
        #expect(await server.calls.count == 3)
    }

    @Test func aPageWithNoWordsIsEmpty() async throws {
        let server = FakeBackend()
        await server.setReply(for: "read-page", data: Data(#"{"text":""}"#.utf8))
        #expect(try await ServerPageReader(server: server).read(jpeg, language: .english) == "")
    }

    @Test(arguments: [Data(), Data(count: ServerLimits.pageImage + 1)])
    func sendsNoPictureTheServerWouldTurnAway(picture: Data) async {
        let server = FakeBackend()
        await #expect(throws: AppError.self) {
            try await ServerPageReader(server: server).read(picture, language: .english)
        }
        #expect(await server.calls.isEmpty)
    }

    @Test func aReplyWithNeitherIsABadReply() async {
        let server = FakeBackend()
        await server.setReply(for: "read-page", data: Data(#"{}"#.utf8))
        await #expect(throws: AppError.badReply) {
            try await ServerPageReader(server: server).read(jpeg, language: .english)
        }
    }
}

/// Counts the pages read and answers with the language's name, or fails.
private actor CountingPageReader: PageReader {
    private(set) var asked: [AILanguage] = []
    private(set) var pictures: [Data] = []
    var error: AppError?
    var text: String?

    func fail(with error: AppError?) { self.error = error }
    func answer(_ text: String) { self.text = text }

    func read(_ image: Data, language: AILanguage) async throws -> String {
        asked.append(language)
        pictures.append(image)
        if let error { throw error }
        return text ?? "Words in \(language.name)."
    }
}

@MainActor
struct PageReadingTests {
    private func reading(
        reader: some PageReader,
        pages: FakePDFPages = FakePDFPages(),
        voice: FakeVoiceService = FakeVoiceService(),
        player: FakeVoicePlayer = FakeVoicePlayer(),
        settings: String = emptySettings()
    ) -> PageReading {
        PageReading(
            page: 7,
            pages: pages,
            reader: reader,
            voice: voice,
            member: .ishita,
            player: player,
            cache: VoiceCache(folder: .temporaryDirectory.appending(path: "ReadPageTests-\(UUID().uuidString)")),
            languages: PageLanguage(suiteName: settings)
        )
    }

    @Test func readsOnlyThePageOnScreenInEnglishAtFirst() async {
        let reader = CountingPageReader()
        let pages = FakePDFPages()
        let model = reading(reader: reader, pages: pages)
        #expect(model.state == .loading)

        await model.load()

        #expect(model.state == .read("Words in English."))
        #expect(pages.pictured == [7])
        #expect(await reader.asked == [.english])
    }

    @Test func aPickedLanguageReadsAgainOnceAndIsKept() async {
        let reader = CountingPageReader()
        let settings = emptySettings()
        let model = reading(reader: reader, settings: settings)
        await model.load()

        model.pick(.hindi)
        #expect(model.state == .loading)
        await model.load()
        #expect(model.state == .read("Words in Hindi."))

        // Back to English: no second call.
        model.pick(.english)
        await model.load()
        #expect(model.state == .read("Words in English."))
        #expect(await reader.asked == [.english, .hindi])
        #expect(PageLanguage(suiteName: settings).language == .english)
        model.pick(.tamil)
        #expect(PageLanguage(suiteName: settings).language == .tamil)
    }

    @Test(arguments: [
        (AppError.noInternet, PageReading.State.offline),
        (AppError.server(status: 429), PageReading.State.limit),
        (AppError.server(status: 500), PageReading.State.failed),
        (AppError.badReply, PageReading.State.failed),
    ])
    func problemsGetTheirOwnWords(error: AppError, state: PageReading.State) async {
        let reader = CountingPageReader()
        await reader.fail(with: error)
        let model = reading(reader: reader)
        await model.load()
        #expect(model.state == state)

        // "Try again" reads it again.
        await reader.fail(with: nil)
        await model.load()
        #expect(model.state == .read("Words in English."))
    }

    @Test func aPageWithNoWordsSaysSo() async {
        let reader = CountingPageReader()
        await reader.answer("  \n ")
        let model = reading(reader: reader)
        await model.load()
        #expect(model.state == .empty)
    }

    @Test func aPictureThatCantBeMadeSendsNothing() async {
        let reader = CountingPageReader()
        let pages = FakePDFPages()
        pages.pictureError = .server(status: 413)
        let model = reading(reader: reader, pages: pages)
        await model.load()
        #expect(model.state == .failed)
        #expect(await reader.asked.isEmpty)
    }

    @Test func listenReadsALongPageInPartsInItsLanguage() async throws {
        let reader = CountingPageReader()
        // Each sentence is different, so no part comes from the voice cache.
        let page = (1...12).map { number in
            "Sentence \(number) " + String(repeating: "word ", count: 38).trimmingCharacters(in: .whitespaces) + ". "
        }.joined() // about 2,400 characters
        await reader.answer(page)
        let voice = FakeVoiceService()
        let player = FakeVoicePlayer()
        let model = reading(reader: reader, voice: voice, player: player)
        await model.load()

        model.tapListen()
        for _ in 0..<3 {
            try await waitUntil { player.isPlaying }
            #expect(model.listen == .playing)
            player.finish()
            try await waitUntil { !player.isPlaying }
        }
        await model.listened()

        #expect(voice.speaks.count == 3)
        #expect(voice.speaks.allSatisfy { $0.language == .english && $0.voice == .ishita })
        #expect(voice.speaks.allSatisfy { $0.text.utf16Length <= ServerLimits.voiceText })
        #expect(voice.speaks.map(\.text).joined(separator: " ") == page.trimmingCharacters(in: .whitespaces))
        #expect(model.listen == .ready)
        #expect(model.voiceProblem == nil)
    }

    @Test func stopEndsTheVoice() async throws {
        let reader = CountingPageReader()
        let player = FakeVoicePlayer()
        let model = reading(reader: reader, player: player)
        await model.load()
        model.tapListen()
        try await waitUntil { player.isPlaying }

        model.tapListen()

        #expect(model.listen == .ready)
        try await waitUntil { !player.isPlaying }
    }

    @Test(arguments: [
        (AppError.server(status: 429), VoiceProblem.usedUp),
        (AppError.server(status: 500), VoiceProblem.notWorking),
    ])
    func aVoiceProblemIsShown(error: AppError, problem: VoiceProblem) async {
        let reader = CountingPageReader()
        let model = reading(reader: reader, voice: FakeVoiceService(spoken: .failure(error)))
        await model.load()
        model.tapListen()
        await model.listened()
        #expect(model.voiceProblem == problem)
        #expect(model.listen == .ready)
    }

    @Test func partsEndAtSentencesAndNeverCutAWord() {
        let text = "One two three. Four five six seven. Eight nine."
        #expect(PageReading.parts(of: text, limit: 20) == ["One two three.", "Four five six seven.", "Eight nine."])
        #expect(PageReading.parts(of: "averyveryverylongword and more", limit: 12) == ["averyveryver", "ylongword", "and more"])
        #expect(PageReading.parts(of: "  short  ") == ["short"])
        #expect(PageReading.parts(of: "") == [])
    }

    /// Waits up to a second for `condition`, letting other tasks run.
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(condition())
    }
}

@MainActor
struct PhonePDFPagesTests {
    /// A PDF with a page of words, then a page that is only a picture.
    private func makePDF() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "ReadPageTests-\(UUID().uuidString).pdf")
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            ("It was the best of times, it was the worst of times." as NSString)
                .draw(at: CGPoint(x: 72, y: 72), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
            context.beginPage()
            let picture = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 100)).image { image in
                UIColor.black.setFill()
                image.fill(CGRect(x: 10, y: 10, width: 280, height: 20))
            }
            picture.draw(in: CGRect(x: 72, y: 72, width: 300, height: 100))
        }
        try data.write(to: url)
        return url
    }

    @Test func aPictureOnlyPageHasNoWords() throws {
        let pages = PhonePDFPages(file: try makePDF())
        #expect(pages.hasWords(onPage: 1))
        #expect(!pages.hasWords(onPage: 2))
        // A page that isn't there is never offered.
        #expect(pages.hasWords(onPage: 3))
    }

    @Test func thePictureIsAJPEGOfOnePage() throws {
        let pages = PhonePDFPages(file: try makePDF())
        let picture = try pages.picture(ofPage: 2)
        #expect(Array(picture.prefix(3)) == [0xFF, 0xD8, 0xFF])
        #expect(picture.count <= ServerLimits.pageImage)
        let image = try #require(UIImage(data: picture))
        #expect(image.size.width == PhonePDFPages.pictureWidth)
        #expect(throws: AppError.self) { try pages.picture(ofPage: 9) }
    }
}
