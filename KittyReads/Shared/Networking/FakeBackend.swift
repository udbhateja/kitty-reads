import Foundation

/// For tests and previews. Give it replies by function name.
///
///   let fake = FakeBackend()
///   await fake.setReply(for: "ask", data: Data(#"{"answer":"..."}"#.utf8))
actor FakeBackend: Backend {
    private var userID: UUID? {
        didSet {
            for watcher in watchers { watcher.yield(userID) }
        }
    }
    private var watchers: [AsyncStream<UUID?>.Continuation] = []
    private var replies: [String: [Result<Data, Error>]] = [:]
    private(set) var calls: [String] = []
    /// The JSON body of each call, in order, with its function name.
    /// For tests that check what would be sent to the server.
    private(set) var sentBodies: [(function: String, body: Data)] = []
    /// The name the last guest login sent.
    private(set) var guestName: String?
    private var signInError: AppError?
    private var kind: SignInKind?
    /// Apple Accounts that already have a user here, by their token, so the same one comes back.
    private var appleUsers: [String: UUID] = [:]
    /// What the last Apple sign-in or link sent.
    private(set) var appleCredentials: [AppleCredential] = []

    init(signedIn: Bool = true, kind: SignInKind = .guest) {
        userID = signedIn ? UUID() : nil
        self.kind = signedIn ? kind : nil
    }

    /// Queue replies for a function. Each call takes the next one;
    /// the last one repeats. Use two replies to test the retry.
    func setReplies(for function: String, _ results: [Result<Data, Error>]) {
        replies[function] = results
    }

    func setReply(for function: String, data: Data) {
        replies[function] = [.success(data)]
    }

    func currentUserID() async -> UUID? { userID }

    func userChanges() async -> AsyncStream<UUID?> {
        let (users, continuation) = AsyncStream.makeStream(of: UUID?.self)
        continuation.yield(userID)
        watchers.append(continuation)
        return users
    }

    /// Makes the next guest logins, Apple sign-ins and links fail with `error`. Nil works again.
    func setSignInError(_ error: AppError?) {
        signInError = error
    }

    func signInAsGuest(name: String) async throws -> UUID {
        if let signInError { throw signInError }
        guestName = name
        let id = UUID()
        kind = .guest
        userID = id
        return id
    }

    /// Gives this Apple token a user of its own already, as if it signed in on another phone.
    func addAppleUser(token: String, id: UUID = UUID()) {
        appleUsers[token] = id
    }

    func signInWithApple(_ credential: AppleCredential) async throws -> UUID {
        if let signInError { throw signInError }
        appleCredentials.append(credential)
        let id = appleUsers[credential.idToken] ?? UUID()
        appleUsers[credential.idToken] = id
        kind = .apple
        userID = id
        return id
    }

    func linkApple(_ credential: AppleCredential) async throws {
        if let signInError { throw signInError }
        guard let userID else { throw AppError.notSignedIn }
        if let owner = appleUsers[credential.idToken], owner != userID { throw AppleSignInError.accountTaken }
        appleCredentials.append(credential)
        appleUsers[credential.idToken] = userID
        kind = .apple
    }

    func signInKind() async -> SignInKind? { userID == nil ? nil : kind }

    func signOut() async throws {
        kind = nil
        userID = nil
    }

    /// Like the server: "delete-account" answers with what `setReplies` gave it. The phone stays signed in.
    func deleteAccount(appleCode: String?) async throws {
        _ = try await call("delete-account", body: DeleteAccountRequest(appleCode: appleCode), as: DeleteAccountReply.self)
    }

    /// What each "Delete my account" sent, in order.
    var deleteRequests: [DeleteAccountRequest] {
        sentBodies.filter { $0.function == "delete-account" }
            .compactMap { try? JSONDecoder().decode(DeleteAccountRequestCopy.self, from: $0.body) }
            .map { DeleteAccountRequest(appleCode: $0.appleCode) }
    }

    private struct DeleteAccountRequestCopy: Decodable {
        let appleCode: String?
    }

    func call<Body: Encodable & Sendable, Reply: CheckedReply>(
        _ function: String,
        body: Body,
        as reply: Reply.Type
    ) async throws -> Reply {
        guard userID != nil else { throw AppError.notSignedIn }
        sentBodies.append((function, try JSONEncoder().encode(body)))
        return try await fetchChecked(Reply.self, attempts: 1) {
            let data = try await self.nextReply(for: function)
            return try JSONDecoder().decode(Reply.self, from: data)
        }
    }

    private func nextReply(for function: String) throws -> Data {
        calls.append(function)
        guard var queue = replies[function], let next = queue.first else {
            throw AppError.server(status: 404)
        }
        if queue.count > 1 {
            queue.removeFirst()
            replies[function] = queue
        }
        return try next.get()
    }
}
