import Foundation

/// Errors the user can see. Each one has the short sentence for a note strip.
nonisolated enum AppError: LocalizedError, Equatable {
    case noInternet
    case notSignedIn
    /// The server answered, but not with what we asked for, even after one retry.
    case badReply
    /// The server said no. `status` is the HTTP code, if there was one.
    case server(status: Int?)
    /// A book didn't download. Shown with a "Try again" button.
    case downloadFailed
    /// The AI member has no text at all from where the reader is, so nothing is sent (ticket 4.11).
    case nothingReadYet
    case other(String)

    var errorDescription: String? {
        switch self {
        case .noInternet: "No internet."
        case .notSignedIn: "Please sign in again."
        case .badReply, .server: "That didn't work."
        case .downloadFailed: "That didn't download."
        case .nothingReadYet: ChatWords.nothingReadYet
        case .other(let message): message
        }
    }

    /// Turns any error into one the user can read.
    static func from(_ error: Error) -> AppError {
        if let error = error as? AppError { return error }
        if let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed,
                 .internationalRoamingOff, .cannotFindHost, .cannotConnectToHost, .timedOut:
                return .noInternet
            default:
                return .server(status: nil)
            }
        }
        if error is DecodingError || error is ReplyCheckError { return .badReply }
        return .server(status: nil)
    }
}
