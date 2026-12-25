import Foundation

// CLAUDE.md, AI rules: "Ask for JSON, check it, retry once, then show an error."

/// A reply that can check itself after decoding, for example
/// "the chapter is one the reader has reached" or "there are two suggestions".
nonisolated protocol CheckedReply: Decodable, Sendable {
    /// Throw `ReplyCheckError` if the reply is not usable.
    func check() throws
}

nonisolated struct ReplyCheckError: Error, Equatable {
    let reason: String
}

/// Runs `request`, decodes and checks the reply, and tries once more if the
/// reply is bad. No retry for "no internet" or for "the server said no".
/// After the retry it throws `AppError.badReply`.
nonisolated func fetchChecked<Reply: CheckedReply>(
    _ type: Reply.Type = Reply.self,
    attempts: Int = 2,
    request: @Sendable () async throws -> Reply
) async throws -> Reply {
    var lastError: Error = AppError.badReply
    for _ in 0..<max(1, attempts) {
        try Task.checkCancellation()
        do {
            let reply = try await request()
            try reply.check()
            return reply
        } catch is DecodingError {
            lastError = AppError.badReply
        } catch let error as ReplyCheckError {
            lastError = error
        } catch {
            // Not a bad reply, so trying again won't help.
            throw AppError.from(error)
        }
    }
    throw AppError.from(lastError)
}
