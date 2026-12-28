import Foundation
import PDFKit

/// What the app reads from a PDF with PDFKit, on the phone: its outline and its page text
/// (ticket 2.3.3). The reader and the AI member both get the chapters here, so they count
/// the same pages as the same chapters.
nonisolated enum PDFBook {
    /// The PDF's chapters: from its outline, or blocks of 15 pages.
    static func chapters(of document: PDFDocument) -> BookChapters {
        PDFChapters.chapters(outline: outline(of: document), pageCount: document.pageCount)
    }

    /// The outline's entries, with the page each one points to.
    static func outline(of document: PDFDocument) -> [PDFChapters.OutlineEntry] {
        guard let root = document.outlineRoot else { return [] }
        return entries(under: root, in: document)
    }

    private static func entries(under parent: PDFOutline, in document: PDFDocument) -> [PDFChapters.OutlineEntry] {
        (0..<parent.numberOfChildren).compactMap { index in
            guard let child = parent.child(at: index) else { return nil }
            // Some PDFs point with a "go to" action instead of a destination.
            let target = child.destination?.page ?? (child.action as? PDFActionGoTo)?.destination.page
            let page = target.map { document.index(for: $0) + 1 }
            return PDFChapters.OutlineEntry(
                title: child.label ?? "",
                page: page,
                children: entries(under: child, in: document)
            )
        }
    }

    /// Each page's text, page 1 first. Empty for a page with none, like a scanned one.
    static func pageTexts(of document: PDFDocument) -> [String] {
        (0..<document.pageCount).map { document.page(at: $0)?.string ?? "" }
    }

    /// The PDF's own title, when it has one.
    static func title(of document: PDFDocument) -> String? {
        attribute(.titleAttribute, of: document)
    }

    /// The PDF's own author, when it has one.
    static func author(of document: PDFDocument) -> String? {
        attribute(.authorAttribute, of: document)
    }

    private static func attribute(_ key: PDFDocumentAttribute, of document: PDFDocument) -> String? {
        guard let value = document.documentAttributes?[key] as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
