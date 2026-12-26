import Foundation

/// For previews and tests. Puts nothing on the phone.
struct FakeBookImporter: BookImporter {
    var result: Result<ReaderBook, ImportError> = .success(FakeBookImporter.sampleBook)

    func importBook(from file: URL) async throws -> ReaderBook {
        try result.get()
    }

    static let sampleBook = ReaderBook(
        id: "own-3f9c0a1b2c3d4e5f",
        title: "My Own Book",
        file: URL.temporaryDirectory.appending(path: "own-3f9c0a1b2c3d4e5f.epub", directoryHint: .notDirectory)
    )
}
