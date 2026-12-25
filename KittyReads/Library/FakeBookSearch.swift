import Foundation

/// For previews and tests. Gives back the same answer for every search.
nonisolated struct FakeBookSearch: BookSearch {
    var result: Result<[GutenbergBook], AppError> = .success(FakeBookSearch.sample)
    var delay: Duration = .zero

    func search(_ query: String) async throws -> [GutenbergBook] {
        if delay > .zero { try await Task.sleep(for: delay) }
        return try result.get()
    }

    static let sample: [GutenbergBook] = [
        GutenbergBook(id: 2852, title: "The Hound of the Baskervilles", author: "Arthur Conan Doyle"),
        GutenbergBook(id: 1661, title: "The Adventures of Sherlock Holmes", author: "Arthur Conan Doyle"),
        GutenbergBook(id: 244, title: "A Study in Scarlet", author: "Arthur Conan Doyle"),
        GutenbergBook(id: 139, title: "The Lost World", author: nil),
    ]
}
