import Foundation

/// Rich Text: walks the groups and control words and keeps only the document's text.
struct Rtf {
    static func read(url: URL) throws -> RawBook {
        var r = Rtf(try Files.whole(url))
        try r.run()
        var paragraphs: [RawParagraph] = []
        for p in BookText.clean(r.body).components(separatedBy: "\n\n") where !p.isEmpty { paragraphs.append(RawParagraph(p)) }
        // RTF has no reliable chapter markup, so chapters are guessed from the text, as for a plain text file.
        var book = PlainText.book(paragraphs: paragraphs, format: .rtf)
        book.title = BookText.oneLine(r.title).nilIfEmpty
        book.author = BookText.oneLine(r.author).nilIfEmpty
        if book.sections.isEmpty { throw BookProblem.empty }
        return book
    }

    private enum Place { case body, skipped, fonts, info, title, author }
    private struct Group { let place: Place; let fallback: Int; let font: String.Encoding? }

    /// Groups whose contents are settings, pictures or page furniture rather than text.
    private static let skippedWords: Set<String> = [
        "colortbl", "stylesheet", "pict", "objdata", "fldinst", "generator", "listtable", "listoverridetable", "header", "headerl",
        "headerr", "headerf", "footer", "footerl", "footerr", "footerf", "footnote", "themedata", "colorschememapping", "latentstyles",
        "datastore", "xmlnstbl", "rsidtbl", "listtext", "pntext",
    ]
    private static let signs: [String: String] = [
        "emdash": "\u{2014}", "endash": "\u{2013}", "lquote": "\u{2018}", "rquote": "\u{2019}", "ldblquote": "\u{201C}",
        "rdblquote": "\u{201D}", "bullet": "\u{2022}", "emspace": " ", "enspace": " ", "qmspace": " ", "tab": " ", "cell": " | ",
        "line": "\n", "par": "\n\n", "sect": "\n\n", "page": "\n\n", "row": "\n\n",
    ]

    private let b: [UInt8]
    private var i = 0
    private var body = ""
    private var title = ""
    private var author = ""
    private var groups: [Group] = []
    private var place = Place.body
    /// How many old-style characters follow each `\u` as a stand-in for readers without Unicode.
    private var fallback = 1
    private var toSkip = 0
    private var charset = Encodings.latin
    /// Word writes text outside the document's code page as bytes in the code page of the font it is set in.
    private var fonts: [Int: String.Encoding] = [:]
    private var defaultFont = 0
    private var font: String.Encoding?
    private var tableFont = 0
    /// Text bytes not yet decoded: in East Asian code pages one letter is two bytes, written as two escapes.
    private var pending: [UInt8] = []
    /// The first half of a letter outside the first 65,536, written as two `\u`.
    private var high: UInt32?

    private init(_ bytes: [UInt8]) { b = bytes }

    private mutating func run() throws {
        guard b.starts("{\\rtf") else { throw BookProblem.damaged }
        i = 5
        groups.append(Group(place: place, fallback: fallback, font: font))
        while i < b.count, b[i] >= 48, b[i] <= 57 { i += 1 }
        if i < b.count, b[i] == 0x20 { i += 1 }
        while i < b.count && !groups.isEmpty {
            let c = b[i]
            i += 1
            switch c {
            case 0x7B:
                flush()
                groups.append(Group(place: place, fallback: fallback, font: font))
                toSkip = 0
            case 0x7D:
                flush()
                if let g = groups.popLast() {
                    place = g.place
                    fallback = g.fallback
                    font = g.font
                }
                toSkip = 0
            case 0x5C: control()
            case 10, 13: break
            default: byte(c)
            }
        }
        flush()
    }

    private static func isLetter(_ c: UInt8) -> Bool { (c >= 65 && c <= 90) || (c >= 97 && c <= 122) }
    private static func isDigit(_ c: UInt8) -> Bool { c >= 48 && c <= 57 }
    private static func hex(_ c: UInt8) -> UInt8? {
        if isDigit(c) { return c - 48 }
        let l = c | 0x20
        return l >= 97 && l <= 102 ? l - 87 : nil
    }

    private mutating func control() {
        guard i < b.count else { return }
        let c = b[i]
        if Rtf.isLetter(c) {
            word()
            return
        }
        i += 1
        switch c {
        case 0x27:
            guard i + 1 < b.count, let h = Rtf.hex(b[i]), let l = Rtf.hex(b[i + 1]) else { return }
            i += 2
            byte(h << 4 | l)
        case 0x5C, 0x7B, 0x7D: byte(c)
        case 0x7E: emit(" ")
        case 0x5F: emit("-")
        case 10, 13: emit("\n\n")
        case 0x2A:
            // "\*" opens a group that readers may ignore if they don't know it; none of them holds running text.
            flush()
            place = .skipped
        default: break
        }
    }

    private mutating func word() {
        let start = i
        while i < b.count, Rtf.isLetter(b[i]), i - start < 32 { i += 1 }
        let name = String(decoding: b[start..<i], as: UTF8.self)
        var value: Int?
        if i < b.count, b[i] == 0x2D || Rtf.isDigit(b[i]) {
            let from = i
            i += 1
            while i < b.count, Rtf.isDigit(b[i]), i - from < 11 { i += 1 }
            value = Int(String(decoding: b[from..<i], as: UTF8.self))
        }
        // One space after a control word belongs to it.
        if i < b.count, b[i] == 0x20 { i += 1 }
        flush()
        toSkip = 0
        if name == "bin" {
            // Raw bytes follow; they may contain braces.
            i = min(b.count, i + max(0, value ?? 0))
            return
        }
        if place == .skipped { return }
        if place == .fonts {
            if name == "f" { tableFont = value ?? 0 }
            if name == "fcharset", let e = Encodings.fontCharset(value ?? 0) { fonts[tableFont] = e }
            if name == "cpg" { fonts[tableFont] = Encodings.codePage(value ?? 1252) }
            return
        }
        if let sign = Rtf.signs[name] {
            emit(sign)
            return
        }
        switch name {
        case "u":
            guard let v = value else { return }
            letter(UInt32(v < 0 ? v + 65_536 : v))
            toSkip = fallback
        case "uc": fallback = max(0, value ?? 1)
        case "ansicpg": charset = Encodings.codePage(value ?? 1252)
        case "deff": defaultFont = value ?? 0
        case "f": font = fonts[value ?? 0]
        case "plain": font = nil
        case "fonttbl": place = .fonts
        case "mac": charset = Encodings.codePage(10000)
        case "pc": charset = Encodings.codePage(437)
        case "pca": charset = Encodings.codePage(850)
        case "info": if place == .body { place = .info }
        case "title": if place == .info { place = .title }
        case "author": if place == .info { place = .author }
        default: if Rtf.skippedWords.contains(name) { place = .skipped }
        }
    }

    private mutating func letter(_ v: UInt32) {
        if v >= 0xD800 && v < 0xDC00 {
            high = v
            return
        }
        if v >= 0xDC00 && v < 0xE000, let h = high {
            high = nil
            let joined = 0x10000 + (h - 0xD800) << 10 + (v - 0xDC00)
            if let u = Unicode.Scalar(joined) { emit(String(Character(u))) }
            return
        }
        high = nil
        if let u = Unicode.Scalar(v) { emit(String(Character(u))) }
    }

    private mutating func byte(_ c: UInt8) {
        if toSkip > 0 {
            toSkip -= 1
            return
        }
        if place == .body || place == .title || place == .author { pending.append(c) }
    }

    private mutating func emit(_ s: String) {
        flush()
        put(s)
    }

    private mutating func flush() {
        if pending.isEmpty { return }
        let e = font ?? fonts[defaultFont] ?? charset
        let s = String(bytes: pending, encoding: e) ?? Encodings.windows1252(pending)
        pending.removeAll(keepingCapacity: true)
        put(s)
    }

    private mutating func put(_ s: String) {
        switch place {
        case .body: body += s
        case .title: title += s
        case .author: author += s
        default: break
        }
    }
}
