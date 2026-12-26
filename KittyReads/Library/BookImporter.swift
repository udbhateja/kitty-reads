import CryptoKit
import Foundation
import OSLog

/// Why a picked file didn't go on the shelf.
nonisolated enum ImportError: Error, Equatable {
    /// Not a kind of book the app takes, or a broken file. "This file didn't open."
    case didntOpen
    /// Protected with DRM. We never try to unlock those.
    case protected
}

/// Puts a book the reader picked in Files on the shelf.
protocol BookImporter {
    /// Copies the file into the books folder and returns the book, ready for the reader.
    /// A book already on the shelf is not copied twice: the same book comes back.
    /// - Throws: `ImportError`.
    func importBook(from file: URL) async throws -> ReaderBook
}

/// Copies picked files into the books folder, next to the downloaded ones.
///
/// The book is checked before it goes on the shelf, with the same opener the reader uses,
/// so a broken or protected file never shows in My books.
struct PhoneBookImporter: BookImporter {
    var booksFolder: URL = GutenbergDownloader.booksFolder
    var opener: any BookOpener = ReadiumBookOpener()

    private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Library")

    func importBook(from file: URL) async throws -> ReaderBook {
        guard let format = BookFormat(file: file), BookFormat.importable.contains(format) else {
            throw ImportError.didntOpen
        }

        // A file from Files is lent to the app only while it reads it.
        let lent = file.startAccessingSecurityScopedResource()
        defer { if lent { file.stopAccessingSecurityScopedResource() } }

        // Copied first, so the book is checked as the app will keep it.
        let copy = URL.temporaryDirectory.appending(path: "import-\(UUID().uuidString).\(format.fileExtension)")
        defer { try? FileManager.default.removeItem(at: copy) } // Gone already once moved.
        let id: String
        do {
            try FileManager.default.copyItem(at: file, to: copy)
            id = OwnBook.idPrefix + (try await Self.fingerprint(of: copy))
        } catch {
            Self.log.error("A picked file can't be copied: \(error)")
            throw ImportError.didntOpen
        }

        let opened: OpenedBook
        do {
            opened = try await opener.open(copy)
        } catch ReadiumBookOpener.OpenError.protected {
            throw ImportError.protected
        } catch {
            Self.log.error("A picked file didn't open: \(error)")
            throw ImportError.didntOpen
        }

        let kept = booksFolder.appending(path: "\(id).\(format.fileExtension)", directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: booksFolder, withIntermediateDirectories: true)
            // The same book again: the copy on the shelf stays as it is.
            if !FileManager.default.fileExists(atPath: kept.path(percentEncoded: false)) {
                try FileManager.default.moveItem(at: copy, to: kept)
            }
        } catch {
            Self.log.error("Book \(id, privacy: .public) not put on the shelf: \(error)")
            throw ImportError.didntOpen
        }

        let name = file.deletingPathExtension().lastPathComponent
        do {
            try Data(name.utf8).write(to: OwnBook.nameFile(for: id, in: booksFolder), options: .atomic)
        } catch {
            // Only the title on Home is worse for it: the book itself is on the shelf.
            Self.log.error("Name of \(id, privacy: .public) not kept: \(error)")
        }

        let metadata = opened.publication?.metadata
        let title = metadata?.title.flatMap { $0.isEmpty ? nil : $0 } ?? name
        return ReaderBook(id: id, title: title, file: kept, author: metadata?.authors.first?.name)
    }

    /// The first 16 hex digits of the file's SHA-256. The same book gives the same
    /// digits whatever the file is called.
    @concurrent
    nonisolated static func fingerprint(of file: URL) async throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() } // Only read from, so nothing is lost.
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hash.update(data: chunk)
        }
        return hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
