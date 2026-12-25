import Foundation

/// My guest name in `profiles`. Behind a protocol so tests and previews can use a fake.
/// The live one is SupabaseProfileService.
///
/// Errors are `AppError`, for example `.noInternet`.
nonisolated protocol ProfileService: Sendable {
    /// My name, as my club sees it.
    func myName() async throws -> String

    /// Saves a new name. The server keeps it without spaces at the ends.
    /// - Returns: the name as saved.
    func changeName(to name: String) async throws -> String
}

/// For previews, tests and the simulator demo. Never talks to the server.
actor FakeProfileService: ProfileService {
    private(set) var name: String
    /// Used for the next calls, until it is set back to nil.
    private(set) var error: AppError?
    /// Waits this long before a new name is saved, so "Saving…" shows.
    private let saveDelay: Duration
    private(set) var savedNames: [String] = []
    private(set) var nameLoads = 0

    init(name: String = "Neha", error: AppError? = nil, saveDelay: Duration = .zero) {
        self.name = name
        self.error = error
        self.saveDelay = saveDelay
    }

    func fail(with error: AppError?) {
        self.error = error
    }

    func myName() async throws -> String {
        nameLoads += 1
        if let error { throw error }
        return name
    }

    func changeName(to name: String) async throws -> String {
        if saveDelay > .zero { try await Task.sleep(for: saveDelay) }
        if let error { throw error }
        let saved = GuestName.trimmed(name)
        savedNames.append(saved)
        self.name = saved
        return saved
    }
}

/// The name and the server answers that make Settings.
enum AppProfile {
    static func make() -> any ProfileService {
        #if DEBUG
        // The Home demo has no server, so Settings uses a made-up name too.
        if HomeDemo.skipsLogin { return demo }
        #endif
        return SupabaseProfileService(client: SupabaseBackend.app.client)
    }

    #if DEBUG
    /// One for the whole run, so a changed name stays changed.
    private static let demo = FakeProfileService(name: "Neha", saveDelay: .seconds(1))
    #endif
}
