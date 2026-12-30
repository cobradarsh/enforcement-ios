import Foundation
import BookNative

/// Compiled help files, a common wrapping for technical books: web pages, a contents list, and little else.
enum ChmReader {
    private static let pageLimit = 32 << 20

    static func read(url: URL, name: String) throws -> RawBook {
        let opened = url.withUnsafeFileSystemRepresentation { path in path.flatMap { bn_chm_open($0) } }
        guard let file = opened else { throw BookProblem.damaged }
        defer { bn_chm_close(file) }

        let names = list(file)
        guard !names.isEmpty else { throw BookProblem.damaged }
        let pages = names.filter { isPage($0) }
        guard !pages.isEmpty else { throw BookProblem.empty }
        var byName: [String: String] = [:]
        for n in names { byName[n.lowercased()] = n }

        let system = notes(bytes(file, "/#SYSTEM") ?? [])
        let contentsPath = system.contents.flatMap { byName[key($0)] } ?? names.first { $0.lowercased().hasSuffix(".hhc") }
        let listed = contentsPath.flatMap { bytes(file, $0) }
            .map { contents(of: text($0, codePage: system.codePage)) } ?? []

        // Each page once, where the contents list names it first; pages nobody lists come after them.
        var order: [(title: String, path: String)] = []
        var seen = Set<String>()
        for entry in listed {
            guard let path = byName[key(entry.path)], isPage(path), seen.insert(path).inserted else { continue }
            order.append((title: entry.title, path: path))
        }
        let unlisted = pages.filter { !seen.contains($0) }.sorted { $0.compare($1, options: [.numeric, .caseInsensitive]) == .orderedAscending }
        for path in unlisted { order.append((title: "", path: path)) }

        var book = RawBook(title: system.title, author: nil, format: .chm)
        var unreadable = 0
        var pageTitle: String?
        for (i, page) in order.enumerated() {
            guard let raw = bytes(file, page.path), !raw.isEmpty else { unreadable += 1; continue }
            let result = HTMLText.read(utf8(raw, codePage: system.codePage))
            guard !result.paragraphs.isEmpty else { continue }
            // Of the pages outside the contents list, only real text is worth keeping, not menus and pop-ups.
            let isListed = i < order.count - unlisted.count
            if !isListed && !listed.isEmpty && result.paragraphs.reduce(0, { $0 + $1.text.count }) < 500 { continue }
            if pageTitle == nil, !result.title.isEmpty { pageTitle = result.title }
            let title = page.title.isEmpty ? result.title : page.title
            book.sections.append(RawSection(title: title, paragraphs: result.paragraphs))
        }
        guard !book.sections.isEmpty else { throw unreadable > 0 ? BookProblem.damaged : BookProblem.empty }
        if book.title == nil { book.title = pageTitle }
        if unreadable > 0 {
            book.warnings.append(unreadable == 1 ? "1 page of this book could not be read and was left out."
                                                 : "\(unreadable) pages of this book could not be read and were left out.")
        }
        return book
    }

    // MARK: Files

    private static func list(_ file: OpaquePointer) -> [String] {
        guard let c = bn_chm_names(file) else { return [] }
        defer { bn_free(c) }
        // A damaged directory can name the same file again and again.
        var seen = Set<Substring>()
        return String(cString: c).split(separator: "\n").filter { seen.insert($0).inserted }.map(String.init)
    }

    private static func bytes(_ file: OpaquePointer, _ path: String) -> [UInt8]? {
        var length = 0
        guard let b = bn_chm_read(file, path, pageLimit, &length) else { return nil }
        defer { bn_free(b) }
        return Array(UnsafeBufferPointer(start: b, count: length))
    }

    private static func isPage(_ path: String) -> Bool {
        let p = path.lowercased()
        return p.hasSuffix(".htm") || p.hasSuffix(".html") || p.hasSuffix(".xhtml")
    }

    /// The path a link means, as the archive spells it: a leading slash, no fragment, lower case for looking it up.
    private static func key(_ link: String) -> String {
        var p = link
        if let r = p.range(of: "::") { p = String(p[r.upperBound...]) }
        if let hash = p.firstIndex(of: "#") { p = String(p[..<hash]) }
        p = p.replacingOccurrences(of: "\\", with: "/")
        p = p.removingPercentEncoding ?? p
        while p.hasPrefix("./") { p.removeFirst(2) }
        return (p.hasPrefix("/") ? p : "/" + p).lowercased()
    }

    // MARK: Text

    /// The bytes as UTF-8 when the page does not say what it is written in; otherwise they are left for the reader.
    private static func utf8(_ raw: [UInt8], codePage: Int?) -> [UInt8] {
        let top = String(decoding: raw.prefix(4096), as: UTF8.self).lowercased()
        if top.contains("charset=") || String(bytes: raw, encoding: .utf8) != nil { return raw }
        return Array(text(raw, codePage: codePage).utf8)
    }

    private static func text(_ raw: [UInt8], codePage: Int?) -> String {
        if let s = String(bytes: raw, encoding: .utf8) { return s }
        if let codePage {
            let cf = CFStringConvertWindowsCodepageToEncoding(UInt32(codePage))
            if cf != kCFStringEncodingInvalidId,
               let s = String(bytes: raw, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))) { return s }
        }
        return String(bytes: raw, encoding: .windowsCP1252) ?? String(decoding: raw, as: UTF8.self)
    }

    /// The help file's own notes: its title, its contents file and the language it was made in.
    private static func notes(_ b: [UInt8]) -> (title: String?, contents: String?, codePage: Int?) {
        func n(_ at: Int, _ size: Int) -> Int { (0..<size).reduce(0) { $0 | Int(b[at + $1]) << (8 * $1) } }
        var raw: [Int: [UInt8]] = [:]
        var at = 4
        while at + 4 <= b.count {
            let code = n(at, 2), length = n(at + 2, 2)
            guard at + 4 + length <= b.count else { break }
            if raw[code] == nil { raw[code] = Array(b[(at + 4)..<(at + 4 + length)]) }
            at += 4 + length
        }
        var codePage: Int?
        if let locale = raw[4], locale.count >= 4 {
            let language = Locale.identifier(fromWindowsLocaleCode: Int(locale[0]) | Int(locale[1]) << 8) ?? ""
            codePage = codePages.first { language.hasPrefix($0.key) }?.value
            if language.contains("TW") || language.contains("HK") || language.contains("Hant") { codePage = 950 }
        }
        func string(_ code: Int) -> String? {
            guard let bytes = raw[code] else { return nil }
            let s = text(Array(bytes.prefix { $0 != 0 }), codePage: codePage).trimmingCharacters(in: .whitespacesAndNewlines)
            return s.isEmpty ? nil : s
        }
        return (string(3), string(0), codePage)
    }

    private static let codePages: [String: Int] = [
        "ru": 1251, "uk": 1251, "bg": 1251, "be": 1251, "sr": 1251, "el": 1253, "tr": 1254, "he": 1255, "ar": 1256, "fa": 1256,
        "lt": 1257, "lv": 1257, "et": 1257, "vi": 1258, "pl": 1250, "cs": 1250, "hu": 1250, "ro": 1250, "hr": 1250, "sk": 1250,
        "sl": 1250, "ja": 932, "zh": 936, "ko": 949, "th": 874,
    ]

    /// The entries of a contents file (.hhc): sitemap objects with a "Name" and a "Local" value each.
    static func contents(of html: String) -> [(title: String, path: String)] {
        var out: [(title: String, path: String)] = []
        var name = "", local = ""
        var i = html.startIndex
        while let open = html[i...].firstIndex(of: "<") {
            var quote: Character?
            var j = html.index(after: open)
            while j < html.endIndex {
                let c = html[j]
                // No value goes past the end of its line, so one stray quotation mark spoils only one entry.
                if let q = quote { if c == q || c.isNewline { quote = nil } } else if c == "\"" || c == "'" { quote = c } else if c == ">" { break }
                j = html.index(after: j)
            }
            let tag = String(html[html.index(after: open)..<j])
            let lower = tag.lowercased()
            if lower.hasPrefix("object") {
                name = ""
                local = ""
            } else if lower.hasPrefix("param") {
                let value = attribute("value", of: tag)
                switch attribute("name", of: tag).lowercased() {
                case "name": if name.isEmpty { name = value }
                case "local": local = value
                default: break
                }
            } else if lower.hasPrefix("/object"), !local.isEmpty {
                out.append((title: unescaped(name).trimmingCharacters(in: .whitespacesAndNewlines), path: unescaped(local)))
            }
            guard j < html.endIndex else { break }
            i = html.index(after: j)
        }
        return out
    }

    private static func attribute(_ name: String, of tag: String) -> String {
        guard let r = tag.range(of: "\\b" + name + "\\s*=\\s*", options: [.regularExpression, .caseInsensitive]) else { return "" }
        let rest = tag[r.upperBound...]
        guard let q = rest.first else { return "" }
        if q == "\"" || q == "'" { return String(rest.dropFirst().prefix { $0 != q }) }
        return String(rest.prefix { !$0.isWhitespace })
    }

    private static func unescaped(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = s
        for (from, to) in [("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&amp;", "&")] {
            out = out.replacingOccurrences(of: from, with: to)
        }
        return out
    }
}
