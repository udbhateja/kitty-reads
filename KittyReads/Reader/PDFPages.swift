import PDFKit
import UIKit

/// The pages of a PDF on the phone, for "Read page" (ticket 2.3.2): whether a page has
/// words PDFKit can read, and a picture of one page to send. Never the whole file.
@MainActor
protocol PDFPageSource: AnyObject {
    /// False for a scanned page: a picture with no words in it. `page` counts from 1.
    func hasWords(onPage page: Int) -> Bool
    /// False when no page has words, like a scanned book: Ask has nothing to send (ticket 2.3.3).
    var hasAnyWords: Bool { get }
    /// A JPEG of the page, no bigger than `ServerLimits.pageImage`. Throws when it can't be made.
    func picture(ofPage page: Int) throws -> Data
}

/// Reads the PDF with PDFKit, once, when first asked.
@MainActor
final class PhonePDFPages: PDFPageSource {
    private let file: URL
    private var document: PDFDocument?
    private var words: [Int: Bool] = [:]
    private var anyWords: Bool?

    /// A page needs this many letters to count as having words. A scanned page often has
    /// none, or only a page number. The AI member uses the same check (`PDFText`).
    static let fewestLetters = PDFText.fewestLetters
    /// Wide enough for small print to read well, small enough to send quickly.
    static let pictureWidth: CGFloat = 1600

    init(file: URL) {
        self.file = file
    }

    func hasWords(onPage page: Int) -> Bool {
        if let known = words[page] { return known }
        // A page we can't read is not offered: nothing could be sent anyway.
        guard let pdfPage = pdfPage(page) else { return true }
        let has = PDFText.hasWords(pdfPage.string ?? "")
        words[page] = has
        return has
    }

    /// Stops at the first page with words, so a book of text answers at once. A scanned page
    /// has no text to read, so a scanned book is quick too.
    var hasAnyWords: Bool {
        if let anyWords { return anyWords }
        if document == nil { document = PDFDocument(url: file) }
        guard let document, !document.isLocked else { return false }
        let found = document.pageCount > 0 && (1...document.pageCount).contains { hasWords(onPage: $0) }
        anyWords = found
        return found
    }

    func picture(ofPage page: Int) throws -> Data {
        guard let pdfPage = pdfPage(page) else { throw AppError.server(status: nil) }
        let box = pdfPage.bounds(for: .mediaBox)
        guard box.width > 0, box.height > 0 else { throw AppError.server(status: nil) }
        // Keeps the page's shape. A very tall page is held to twice the width.
        let width = min(Self.pictureWidth, Self.pictureWidth * 2 * box.width / box.height)
        let size = CGSize(width: width, height: width * box.height / box.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let cg = context.cgContext
            // PDF pages draw from the bottom left.
            cg.translateBy(x: 0, y: size.height)
            cg.scaleBy(x: size.width / box.width, y: -size.height / box.height)
            pdfPage.draw(with: .mediaBox, to: cg)
        }
        for quality in [0.7, 0.5, 0.3] {
            if let jpeg = image.jpegData(compressionQuality: quality), jpeg.count <= ServerLimits.pageImage {
                return jpeg
            }
        }
        throw AppError.server(status: 413)
    }

    private func pdfPage(_ number: Int) -> PDFPage? {
        if document == nil { document = PDFDocument(url: file) }
        guard let document, !document.isLocked, number >= 1, number <= document.pageCount else { return nil }
        return document.page(at: number - 1)
    }
}

/// For tests and previews: every page has words, or none.
@MainActor
final class FakePDFPages: PDFPageSource {
    var pagesWithWords: Set<Int>
    var pictureError: AppError?
    private(set) var pictured: [Int] = []

    init(pagesWithWords: Set<Int> = []) {
        self.pagesWithWords = pagesWithWords
    }

    func hasWords(onPage page: Int) -> Bool { pagesWithWords.contains(page) }

    var hasAnyWords: Bool { !pagesWithWords.isEmpty }

    func picture(ofPage page: Int) throws -> Data {
        if let pictureError { throw pictureError }
        pictured.append(page)
        return Data([0xFF, 0xD8, 0xFF, 0xE0, UInt8(page % 256)])
    }
}
