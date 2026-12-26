import SwiftUI

/// Reads the words on a scanned PDF page (ticket 2.3.2). The live one asks our server,
/// which asks Sarvam Document AI; a fake in tests and previews.
nonisolated protocol PageReader: Sendable {
    /// The words in `image`, a JPEG of one page written in `language`, as plain text in the
    /// page's own letters. "" when the page has none. Throws `AppError`:
    /// `.server(status: 429)` when the day's pages are used up.
    func read(_ image: Data, language: AILanguage) async throws -> String
}

/// Asks read-page. Document AI is a job: when the page isn't read yet, the server answers
/// with a `job` to send back, and this keeps asking until the words come.
nonisolated struct ServerPageReader: PageReader {
    let server: any EdgeFunctionService
    /// Each wait is up to 40 seconds on the server, so this gives up after about 3 minutes.
    var maxWaits = 4

    func read(_ image: Data, language: AILanguage) async throws -> String {
        // The server turns a bigger picture away with a 413, so don't send it.
        guard !image.isEmpty, image.count <= ServerLimits.pageImage else { throw AppError.server(status: 413) }
        var reply = try await server.call(
            "read-page",
            body: ReadPageRequest(image: image.base64EncodedString(), language: language),
            as: ReadPageReply.self
        )
        var waits = 0
        while reply.text == nil, let job = reply.job {
            guard waits < maxWaits else { throw AppError.server(status: nil) }
            waits += 1
            try Task.checkCancellation()
            reply = try await server.call("read-page", body: WaitRequest(job: job), as: ReadPageReply.self)
        }
        return reply.text ?? ""
    }
}

// Field names match `supabase/functions/read-page/index.ts`. Don't change one side without the other.

private nonisolated struct ReadPageRequest: Encodable, Sendable {
    /// A JPEG, in base64.
    let image: String
    let language: AILanguage
}

private nonisolated struct WaitRequest: Encodable, Sendable {
    let job: String
}

/// What read-page returns: `{ "text": "..." }`, or `{ "job": "..." }` while it is still reading.
nonisolated struct ReadPageReply: CheckedReply {
    let text: String?
    let job: String?

    func check() throws {
        if (text == nil) == (job == nil) || job?.isEmpty == true {
            throw ReplyCheckError(reason: "needs text or job")
        }
    }
}

extension EnvironmentValues {
    /// Reads a scanned PDF page. The app sets the live one at its root.
    @Entry var pageReader: any PageReader = MissingPageReader()
}

/// Used when no view above sets a reader. Every page says "That didn't work."
nonisolated struct MissingPageReader: PageReader {
    func read(_ image: Data, language: AILanguage) async throws -> String {
        throw AppError.server(status: nil)
    }
}

/// For previews and simulator checks: no server and no Sarvam credits.
nonisolated struct FakePageReader: PageReader {
    var result: Result<String, AppError> = .success(FakePageReader.sample)
    var delay: Duration = .zero

    func read(_ image: Data, language: AILanguage) async throws -> String {
        try await Task.sleep(for: delay)
        return try result.get()
    }

    static let sample = """
        CHAPTER I. MR. SHERLOCK HOLMES

        Mr. Sherlock Holmes, who was usually very late in the mornings, save upon those not infrequent occasions when he was up all night, was seated at the breakfast table. I stood upon the hearth-rug and picked up the stick which our visitor had left behind him the night before.
        """
}

/// The page reader the app uses.
///
/// In a debug build, `-pageDemo answer | empty | offline | error | limit` uses a fake instead.
enum AppPageReader {
    static func make() -> any PageReader {
        #if DEBUG
        let delay = Duration.seconds(2)
        switch UserDefaults.standard.string(forKey: "pageDemo") {
        case "answer": return FakePageReader(delay: delay)
        case "empty": return FakePageReader(result: .success(""), delay: delay)
        case "offline": return FakePageReader(result: .failure(.noInternet), delay: delay)
        case "error": return FakePageReader(result: .failure(.badReply), delay: delay)
        case "limit": return FakePageReader(result: .failure(.server(status: 429)), delay: delay)
        default: break
        }
        #endif
        return ServerPageReader(server: SupabaseBackend.app)
    }
}
