import Foundation

/// The paragraphs of an HTML page. Used for web pages and for every format that is HTML inside (EPUB, Kindle, CHM).
enum HTMLText {
    struct Result {
        var paragraphs: [RawParagraph]
        var title: String
        var images: [String]
    }

    /// Parts of a page that are never the book's own words.
    private static let skipped: Set<String> = [
        "script", "style", "noscript", "template", "svg", "nav", "iframe", "object", "select", "button", "textarea", "rt", "rp",
    ]
    private static let blocks: Set<String> = [
        "address", "article", "aside", "blockquote", "body", "caption", "center", "dd", "details", "dir", "div", "dl", "dt",
        "fieldset", "figcaption", "figure", "footer", "form", "header", "hgroup", "hr", "li", "main", "menu", "ol", "p", "pre",
        "section", "summary", "table", "tbody", "tfoot", "thead", "ul", "pagebreak",
    ]
    private static let void: Set<String> = [
        "br", "img", "image", "hr", "meta", "link", "input", "col", "area", "base", "param", "wbr", "embed", "source", "track",
    ]

    static func read(_ bytes: [UInt8]) -> Result {
        read(utf8: Encodings.utf8(bytes, declared: Encodings.declared(in: bytes)))
    }

    /// For text that is UTF-8 already, whatever its own <meta> line still says.
    static func read(utf8: [UInt8]) -> Result {
        var r = Renderer()
        r.run(Markup(utf8, html: true))
        return Result(paragraphs: r.paragraphs, title: BookText.oneLine(r.title), images: r.images)
    }

    /// The number a page marker stands for: `title="57"`, `aria-label="Page 57"`, `id="page_57"`.
    private static func pageLabel(_ tag: Markup.Tag) -> String? {
        let type = (tag["type"] ?? "").lowercased()
        let role = (tag["role"] ?? "").lowercased()
        let marked = type.contains("pagebreak") || role.contains("doc-pagebreak")
        if marked {
            for key in ["title", "aria-label", "id", "name"] {
                if let v = tag[key], let n = number(in: v) { return n }
            }
            return ""
        }
        for key in ["id", "name"] {
            guard let v = tag[key]?.lowercased() else { continue }
            for prefix in ["page_", "page-", "page", "pg_", "pg-", "pg"] where v.hasPrefix(prefix) {
                let rest = String(v.dropFirst(prefix.count))
                if isPageNumber(rest) { return rest }
                break
            }
        }
        return nil
    }

    private static func number(in s: String) -> String? {
        let parts = s.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
        if let last = parts.last(where: isPageNumber) { return last }
        // "page57"
        let digits = String(s.reversed().prefix { $0.isNumber }.reversed())
        return digits.isEmpty ? nil : digits
    }

    static func isPageNumber(_ s: String) -> Bool {
        if s.isEmpty || s.count > 7 { return false }
        if s.allSatisfy({ $0.isASCII && $0.isNumber }) { return s.count <= 5 }
        return s.lowercased().allSatisfy { "ivxlcdm".contains($0) }
    }

    private struct Renderer {
        var paragraphs: [RawParagraph] = []
        var title = ""
        var images: [String] = []

        private var text = ""
        /// The last character of `text` is a space or a line break, or there is none yet.
        private var gap = true
        private var heading = 0
        private var pre = 0
        private var bullet = false
        /// The printed page that begins with this paragraph, and the one that begins with the next.
        private var page: String?
        private var nextPage: String?
        private var inTitle = false
        private var inHead = false
        private var skip = 0
        private var skipName = ""
        private var cells = 0
        /// Where a <sup> began, and whether a link stood in it: "word<sup><a>12</a></sup>" is a footnote number.
        private var sup: Int?
        private var supLink = false
        /// Where the text of an <a href> began.
        private var link: Int?
        /// The text of a "pagenum" element while it is being read.
        private var marginNumber: String?

        init() {}

        mutating func run(_ markup: Markup) {
            var scan = markup
            while let event = scan.next() {
                switch event {
                case .open(let tag): open(tag)
                case .close(let name): close(name)
                case .text(let s): add(s)
                }
            }
            endParagraph()
        }

        private mutating func open(_ tag: Markup.Tag) {
            let name = tag.name
            if skip > 0 {
                if name == skipName && !tag.empty { skip += 1 }
                if marginNumber != nil, let label = HTMLText.pageLabel(tag), !label.isEmpty { mark(label) }
                return
            }
            if name == "title" && title.isEmpty && (inHead || paragraphs.isEmpty) {
                inTitle = !tag.empty
                return
            }
            if name == "head" {
                inHead = !tag.empty
                return
            }
            if inHead && (HTMLText.blocks.contains(name) || name == "h1" || name == "h2") { inHead = false }
            if HTMLText.skipped.contains(name) {
                if name == "svg" { return }
                if !tag.empty { skip = 1; skipName = name }
                return
            }
            if let label = HTMLText.pageLabel(tag) {
                let isMark = (tag["type"] ?? "").lowercased().contains("pagebreak") || (tag["role"] ?? "").lowercased().contains("pagebreak")
                if isMark && HTMLText.blocks.contains(name) { endParagraph() }
                if !label.isEmpty { mark(label) }
                if isMark && !tag.empty && !HTMLText.void.contains(name) {
                    skip = 1
                    skipName = name
                    return
                }
            }
            if let c = tag["class"]?.lowercased(), c.contains("pagenum"), !tag.empty {
                // "[57]" printed in the margin: the number of the page that begins here.
                skip = 1
                skipName = name
                marginNumber = ""
                return
            }
            if name == "a", (tag["type"] ?? "").contains("noteref") || (tag["role"] ?? "").contains("noteref") {
                if !tag.empty { skip = 1; skipName = name }
                return
            }
            switch name {
            case "img", "image":
                let source = tag["src"] ?? tag["href"] ?? tag["recindex"] ?? ""
                if !source.isEmpty { images.append(source) }
            case "br":
                line()
            case "h1", "h2", "h3", "h4", "h5", "h6":
                endParagraph()
                heading = Int(String(name.dropFirst())) ?? 1
            case "li":
                endParagraph()
                bullet = true
            case "tr":
                cells = 0
                if !text.isEmpty { line() }
            case "td", "th":
                if cells > 0 && !text.isEmpty && !text.hasSuffix("\n") { text += " | "; gap = true }
                cells += 1
            case "sup":
                sup = text.utf8.count
                supLink = link != nil
            case "a":
                supLink = true
                if tag["href"] != nil && !tag.empty { link = text.utf8.count }
            default:
                if HTMLText.blocks.contains(name) {
                    endParagraph()
                    if name == "pre" && !tag.empty { pre += 1 }
                }
            }
        }

        /// A page that begins in the middle of a paragraph is counted from the next paragraph on.
        private mutating func mark(_ label: String) {
            if text.trimmed.isEmpty { page = label } else { nextPage = label }
        }

        private mutating func close(_ name: String) {
            if skip > 0 {
                if name == skipName {
                    skip -= 1
                    if skip == 0, let m = marginNumber {
                        marginNumber = nil
                        if let n = HTMLText.number(in: m) { mark(n) }
                    }
                }
                return
            }
            switch name {
            case "title":
                inTitle = false
            case "head":
                inHead = false
                inTitle = false
            case "h1", "h2", "h3", "h4", "h5", "h6":
                endParagraph()
            case "sup":
                if let start = sup, supLink, start <= text.utf8.count {
                    let mark = String(decoding: Array(text.utf8)[start...], as: UTF8.self)
                    let bare = mark.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "[](){}"))
                    let isMark = !bare.isEmpty && bare.count <= 4 && bare.allSatisfy { $0.isNumber || "*†‡§".contains($0) }
                    if isMark {
                        text = String(decoding: Array(text.utf8)[..<start], as: UTF8.self)
                        gap = false
                    }
                }
                sup = nil
            case "a":
                // "[12]" as a link to a note.
                if let start = link, start < text.utf8.count, text.utf8.count - start <= 8 {
                    let mark = String(decoding: Array(text.utf8)[start...], as: UTF8.self)
                    let inner = mark.dropFirst().dropLast()
                    let isMark = mark.hasPrefix("[") && mark.hasSuffix("]") && !inner.isEmpty
                        && (inner.allSatisfy { $0.isNumber } || inner.count == 1)
                    if isMark {
                        text = String(decoding: Array(text.utf8)[..<start], as: UTF8.self)
                        gap = false
                    }
                }
                link = nil
            case "pre":
                endParagraph()
                pre = max(0, pre - 1)
            default:
                if HTMLText.blocks.contains(name) { endParagraph() }
            }
        }

        private mutating func add(_ s: String) {
            if skip > 0 {
                if marginNumber != nil { marginNumber? += s }
                return
            }
            if inTitle {
                title += s
                return
            }
            if inHead { return }
            if pre > 0 {
                text += s
                gap = s.last?.isWhitespace ?? gap
                return
            }
            // Line breaks in the source are just spaces.
            var out: [UInt8] = []
            out.reserveCapacity(s.utf8.count)
            var space = gap
            for c in s.utf8 {
                if c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09 || c == 0x0C {
                    if !space { out.append(0x20) }
                    space = true
                } else {
                    out.append(c)
                    space = false
                }
            }
            if out.isEmpty { return }
            text += String(decoding: out, as: UTF8.self)
            gap = space
        }

        private mutating func line() {
            if text.isEmpty { return }
            text += "\n"
            gap = true
        }

        private mutating func endParagraph() {
            let level = heading
            heading = 0
            sup = nil
            if link != nil { link = 0 }
            let t = BookText.clean(text)
            text = ""
            gap = true
            let own = page
            page = nextPage ?? (t.isEmpty ? own : nil)
            nextPage = nil
            if t.isEmpty { return }
            let item = bullet && level == 0
            bullet = false
            // A <br><br> inside one block is how old pages separate paragraphs.
            if level == 0 && t.contains("\n\n") {
                var first = true
                for piece in t.components(separatedBy: "\n\n") where !piece.isEmpty {
                    paragraphs.append(RawParagraph(first && item ? "• " + piece : piece, heading: 0, page: first ? own : nil))
                    first = false
                }
                return
            }
            let line = level > 0 ? t.replacingOccurrences(of: "\n", with: " ") : (item ? "• " + t : t)
            paragraphs.append(RawParagraph(line, heading: level, page: own))
        }
    }
}

/// Web pages kept as a file: HTML, Calibre's HTMLZ, MHT and Safari's webarchive.
enum WebPage {
    static func read(url: URL, name: String) throws -> RawBook {
        let head = Files.head(url, 8)
        if head.starts("PK") { return try zipped(url, name) }
        let bytes = try Files.whole(url)
        if head.starts("bplist") { return try archive(bytes) }
        let ext = Files.ext(name)
        let top = String(decoding: bytes.prefix(2048), as: UTF8.self).lowercased()
        if ext == "mht" || ext == "mhtml" || (top.contains("mime-version:") && top.contains("multipart/")) {
            guard let page = Mime.html(bytes) else { throw BookProblem.damaged }
            return book(page)
        }
        return book(bytes)
    }

    private static func book(_ bytes: [UInt8], title: String? = nil, author: String? = nil) -> RawBook {
        let page = HTMLText.read(bytes)
        var b = RawBook(title: title, author: author, format: .html)
        b.sections = Chapters.tidy(Chapters.sections(page.paragraphs))
        if b.title == nil { b.title = page.title.nilIfEmpty }
        if b.title == nil {
            let tops = page.paragraphs.filter { $0.heading == 1 }
            if tops.count == 1 { b.title = tops[0].text }
        }
        if b.author == nil { b.author = metaAuthor(bytes) }
        return b
    }

    private static func metaAuthor(_ bytes: [UInt8]) -> String? {
        var scan = Markup(Encodings.utf8(Array(bytes.prefix(20_000)), declared: Encodings.declared(in: bytes)), html: true)
        while let event = scan.next() {
            if case .open(let tag) = event, tag.name == "meta", tag["name"]?.lowercased() == "author" {
                return BookText.oneLine(tag["content"]).nilIfEmpty
            }
        }
        return nil
    }

    private static func zipped(_ url: URL, _ name: String) throws -> RawBook {
        let zip = try ZipReader(url: url)
        let pages = zip.entries.filter { ["html", "htm", "xhtml"].contains(Files.ext($0.name)) }
        guard let root = zip["index.html"] ?? pages.first(where: { !$0.name.contains("/") }) ?? pages.first else {
            throw BookProblem.damaged
        }
        let meta = Opf.metadata(in: zip)
        var b = book(try zip.bytes(root), title: meta.title, author: meta.author)
        b.language = meta.language
        return b
    }

    private static func archive(_ bytes: [UInt8]) throws -> RawBook {
        guard let list = try? PropertyListSerialization.propertyList(from: Data(bytes), options: [], format: nil) as? [String: Any],
              let main = list["WebMainResource"] as? [String: Any],
              let data = main["WebResourceData"] as? Data else { throw BookProblem.damaged }
        var page = [UInt8](data)
        if let n = main["WebResourceTextEncodingName"] as? String, let e = Encodings.named(n) { page = Mime.marked(page, e) }
        return book(page)
    }
}

/// The HTML part of an MHT file.
enum Mime {
    static func html(_ bytes: [UInt8]) -> [UInt8]? { part(bytes, depth: 0) }

    private static func part(_ bytes: [UInt8], depth: Int) -> [UInt8]? {
        guard depth < 5, let (headers, start) = headers(bytes) else { return nil }
        let type = headers["content-type"] ?? "text/plain"
        if type.lowercased().contains("multipart/") {
            guard let r = type.range(of: "boundary=", options: .caseInsensitive) else { return nil }
            let raw = type[r.upperBound...]
            let boundary = raw.hasPrefix("\"")
                ? String(raw.dropFirst().prefix { $0 != "\"" })
                : String(raw.prefix { $0 != ";" && !$0.isWhitespace })
            guard !boundary.isEmpty else { return nil }
            let mark = "--" + boundary
            var at = bytes.find(mark, from: start)
            while let here = at {
                let from = here + mark.utf8.count
                let next = bytes.find(mark, from: from)
                var body = bytes.slice(from, (next ?? bytes.count) - from)
                while let c = body.first, c == 13 || c == 10 { body.removeFirst(); if c == 10 { break } }
                if let found = part(body, depth: depth + 1) { return found }
                at = next
            }
            return nil
        }
        guard type.lowercased().contains("html") else { return nil }
        let body = Array(bytes[start...])
        let encoding = (headers["content-transfer-encoding"] ?? "").lowercased()
        var out = body
        if encoding.contains("quoted-printable") {
            out = quoted(body)
        } else if encoding.contains("base64") {
            out = Data(base64Encoded: Data(body), options: .ignoreUnknownCharacters).map { [UInt8]($0) } ?? body
        }
        if let r = type.range(of: "charset=", options: .caseInsensitive) {
            let name = type[r.upperBound...].drop { $0 == "\"" }.prefix { $0 != "\"" && $0 != ";" && !$0.isWhitespace }
            if let e = Encodings.named(String(name)) { return marked(out, e) }
        }
        return out
    }

    /// As UTF-8 with its mark in front, so that the page's own <meta> line is not believed any more.
    static func marked(_ b: [UInt8], _ e: String.Encoding) -> [UInt8] { [0xEF, 0xBB, 0xBF] + Encodings.utf8(b, declared: e) }

    private static func headers(_ b: [UInt8]) -> ([String: String], Int)? {
        let end = b.find("\r\n\r\n").map { ($0, 4) } ?? b.find("\n\n").map { ($0, 2) }
        guard let (at, skip) = end, at < 65_536 else { return nil }
        var found: [String: String] = [:]
        var last = ""
        let text = String(decoding: b[..<at], as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
        for line in text.split(separator: "\n") {
            if line.first == " " || line.first == "\t" {
                if !last.isEmpty { found[last, default: ""] += " " + String(line).trimmed }
            } else if let colon = line.firstIndex(of: ":") {
                last = line[..<colon].lowercased()
                found[last] = String(line[line.index(after: colon)...]).trimmed
            }
        }
        return (found, at + skip)
    }

    private static func quoted(_ b: [UInt8]) -> [UInt8] {
        func hex(_ c: UInt8) -> UInt8? {
            if c >= 48 && c <= 57 { return c - 48 }
            if c >= 65 && c <= 70 { return c - 55 }
            if c >= 97 && c <= 102 { return c - 87 }
            return nil
        }
        var out: [UInt8] = []
        out.reserveCapacity(b.count)
        var i = 0
        while i < b.count {
            guard b[i] == 0x3D else {
                out.append(b[i])
                i += 1
                continue
            }
            if i + 2 < b.count, let h = hex(b[i + 1]), let l = hex(b[i + 2]) {
                out.append(h << 4 | l)
                i += 3
            } else if i + 1 < b.count, b[i + 1] == 10 {
                i += 2
            } else if i + 2 < b.count, b[i + 1] == 13, b[i + 2] == 10 {
                i += 3
            } else {
                out.append(b[i])
                i += 1
            }
        }
        return out
    }
}
