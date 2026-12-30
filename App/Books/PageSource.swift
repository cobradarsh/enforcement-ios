import Foundation
import PDFKit
import UIKit

/// The pictures of a book's pages: a PDF's pages drawn, a scan's own pictures. For the text recognition, for the
/// pages that go to Claude as pictures, and for "Original page" in the reader.
final class PageSource {
    private enum Kind {
        case pdf(PDFDocument)
        case files([URL])
        case djvu(DjvuFile)
    }

    private let kind: Kind
    let count: Int

    /// nil when the book has no pages of its own (a flowing ebook).
    init?(folder: URL, book: Book, password: String? = nil) {
        let inner = folder.appendingPathComponent("inner.pdf")
        let dir = folder.appendingPathComponent("pictures", isDirectory: true)
        if FileManager.default.fileExists(atPath: inner.path) || book.format == .pdf {
            let url = book.format == .pdf ? folder.appendingPathComponent(book.file) : inner
            guard let d = try? PdfReader.open(url, password: password ?? Secrets.get(PdfReader.account(book.id))) else { return nil }
            kind = .pdf(d)
            count = d.pageCount
        } else if book.format == .djvu {
            guard let d = try? DjvuFile(url: folder.appendingPathComponent(book.file)) else { return nil }
            kind = .djvu(d)
            count = d.pageCount
        } else {
            let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            guard !files.isEmpty else { return nil }
            kind = .files(files)
            count = files.count
        }
    }

    /// The page counted from 1.
    func image(_ page: Int, longSide: Int) -> CGImage? {
        guard page >= 1, page <= count else { return nil }
        switch kind {
        case .pdf(let d): return PdfReader.image(d, page - 1, longSide: longSide)
        case .files(let f): return Pictures.image(f[page - 1], longSide: longSide)
        case .djvu(let d): return d.image(page - 1, longSide: longSide)
        }
    }

    static func jpeg(folder: URL, book: Book, page: Int, longSide: Int) -> Data? {
        autoreleasepool {
            guard let s = PageSource(folder: folder, book: book), let i = s.image(page, longSide: longSide) else { return nil }
            return Pictures.jpeg(i, quality: 0.78)
        }
    }

    /// Whether the reader can offer the original page.
    static func has(_ b: Book) -> Bool { [.pdf, .djvu, .comic, .pictures].contains(b.format) || b.ocrPages > 0 }
}

/// PDFs with Apple's PDFKit: their text, chapters and page labels, and pictures of the pages.
enum PdfReader {
    static func account(_ id: String) -> String { "pdf." + id }

    static func open(_ url: URL, password: String?) throws -> PDFDocument {
        guard let doc = PDFDocument(url: url) else { throw BookProblem.damaged }
        if doc.isLocked {
            guard let p = password, doc.unlock(withPassword: p) else { throw BookProblem.needsPassword }
        }
        guard doc.pageCount > 0 else { throw BookProblem.empty }
        return doc
    }

    static func image(_ doc: PDFDocument, _ index: Int, longSide: Int) -> CGImage? {
        guard let page = doc.page(at: index) else { return nil }
        let box = page.bounds(for: .cropBox)
        let turned = page.rotation % 180 != 0
        let w0 = turned ? box.height : box.width, h0 = turned ? box.width : box.height
        guard w0 > 1, h0 > 1 else { return nil }
        let k = CGFloat(longSide) / max(w0, h0)
        let size = CGSize(width: max(1, (w0 * k).rounded()), height: max(1, (h0 * k).rounded()))
        guard let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        c.fill(CGRect(origin: .zero, size: size))
        c.interpolationQuality = .high
        c.scaleBy(x: k, y: k)
        // PDFPage takes the page's own rotation and crop into account.
        page.draw(with: .cropBox, to: c)
        return c.makeImage()
    }

    /// The outline's first level, or its second where the first is a single entry (the book's title).
    static func chapters(_ doc: PDFDocument) -> [(title: String, page: Int)] {
        guard var root = doc.outlineRoot else { return [] }
        while root.numberOfChildren == 1, let only = root.child(at: 0), only.numberOfChildren > 1 { root = only }
        var out: [(title: String, page: Int)] = []
        func take(_ o: PDFOutline, depth: Int) {
            for i in 0..<o.numberOfChildren {
                guard let c = o.child(at: i) else { continue }
                var target = c.destination?.page
                if target == nil, let go = c.action as? PDFActionGoTo { target = go.destination.page }
                if let p = target {
                    let n = doc.index(for: p)
                    if n != NSNotFound, n >= 0, let t = c.label?.trimmed, !t.isEmpty { out.append((title: t, page: n + 1)) }
                }
                // "Part I" and the like carry the chapters below them.
                if depth < 1, c.numberOfChildren > 0, o.numberOfChildren < 12 { take(c, depth: depth + 1) }
            }
        }
        take(root, depth: 0)
        return out.count > 400 ? [] : out
    }

    static func meta(_ doc: PDFDocument) -> (title: String?, author: String?) {
        let a = doc.documentAttributes ?? [:]
        let title = (a[PDFDocumentAttribute.titleAttribute] as? String)?.trimmed.nilIfEmpty
        let author = (a[PDFDocumentAttribute.authorAttribute] as? String)?.trimmed.nilIfEmpty
        // Many files carry the name of the program or of the source file there.
        let junk = ["untitled", "microsoft word", ".indd", ".doc", ".qxd", ".pdf", ".tex", ".dvi", "layout 1", "unknown", "scan"]
        let low = title?.lowercased() ?? ""
        return (junk.contains(where: { low.contains($0) }) ? nil : title, author.map { a in ["unknown", "user", "admin", "owner"].contains(a.lowercased()) ? "" : a }?.nilIfEmpty)
    }
}
