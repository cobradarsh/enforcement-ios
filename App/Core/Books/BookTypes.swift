import Foundation

enum BookFormat: String, Codable, CaseIterable {
    case epub, pdf, mobi, palm, fb2, docx, odt, rtf, html, text, djvu, comic, chm, office, pictures
    case kfx, lit, lrf, unknown

    var label: String {
        switch self {
        case .epub: return "EPUB"
        case .pdf: return "PDF"
        case .mobi: return "Kindle"
        case .palm: return "Palm"
        case .fb2: return "FB2"
        case .docx: return "Word"
        case .odt: return "ODT"
        case .rtf: return "RTF"
        case .html: return "Web page"
        case .text: return "Text"
        case .djvu: return "DjVu"
        case .comic: return "Comic"
        case .chm: return "CHM"
        case .office: return "Document"
        case .pictures: return "Pictures"
        case .kfx: return "Kindle KFX"
        case .lit: return "LIT"
        case .lrf: return "LRF"
        case .unknown: return "Unknown"
        }
    }
}

/// Why a file can't be used as a book, in words for the screen.
enum BookProblem: Error, Equatable, LocalizedError {
    case locked, needsPassword, damaged, empty, tooLarge
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .locked:
            return "This book is copy-protected by the store it came from, so no other app can read it. A copy without protection works."
        case .needsPassword: return "This file asks for a password."
        case .damaged: return "This file looks damaged or incomplete. Try downloading or copying it again."
        case .empty: return "No text and no readable pictures were found in this file."
        case .tooLarge: return "This file is too large to open as a book."
        case .unsupported(let why): return why
        }
    }
}

/// One paragraph as it comes out of a file. `heading` is 0 for running text, 1 for a chapter title, 2 and more below it.
struct RawParagraph: Equatable {
    var text: String
    var heading = 0
    /// The printed page that begins with this paragraph, when the file says so.
    var page: String?

    init(_ text: String, heading: Int = 0, page: String? = nil) {
        self.text = text
        self.heading = heading
        self.page = page
    }
}

/// A chapter-like stretch of the book.
struct RawSection: Equatable {
    var title: String
    var paragraphs: [RawParagraph]
}

/// A page that is a picture and has to be read with text recognition.
enum PictureSource: Equatable {
    /// A file inside the book's ZIP.
    case entry(String)
    case bytes(Data)
}

/// What a reader makes of a file, before it is cut into pages.
struct RawBook {
    var title: String?
    var author: String?
    var format: BookFormat
    var language: String?
    var sections: [RawSection] = []
    var warnings: [String] = []
    var cover: Data?
    /// Filled when the book is made of pictures (a scanned EPUB, a comic): the pages in order.
    var pictures: [PictureSource] = []
    /// Set when the file is only a wrapper around a PDF (Kindle Print Replica).
    var pdf: Data?
}

/// One page of a stored book. Its number is its place in the list, counted from 1: the reader, the notes and the
/// answers all use that number. `label` is the number printed on the paper, when the file knows it.
struct BookPage: Codable, Equatable {
    var text: String
    var label: String?
    var section: Int = 0
    /// Read from a picture.
    var ocr: Bool = false
    /// How sure the text recognition was, 0 to 1.
    var sure: Double?
    /// The page's picture says more than its text (a diagram, handwriting, poor recognition), so it is sent along.
    var picture: Bool = false
}

struct BookSection: Codable, Equatable {
    var title: String
    /// Number of its first page.
    var first: Int
}
