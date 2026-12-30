import Foundation

/// Small helpers around files and their names.
enum Files {
    static func ext(_ name: String) -> String {
        let last = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? name
        guard let dot = last.lastIndex(of: "."), dot != last.startIndex else { return "" }
        return last[last.index(after: dot)...].lowercased()
    }

    static func folder(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    /// The file name as a fallback title: no folders, no extension, underscores as spaces.
    static func title(_ name: String) -> String {
        var last = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? name
        if last.lowercased().hasSuffix(".fb2.zip") { last = String(last.dropLast(8)) } else if let dot = last.lastIndex(of: "."), dot != last.startIndex {
            last = String(last[..<dot])
        }
        let t = BookText.oneLine(last.replacingOccurrences(of: "_", with: " "))
        return t.isEmpty ? "Untitled" : t
    }

    static func head(_ url: URL, _ count: Int) -> [UInt8] {
        guard let f = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? f.close() }
        return ((try? f.read(upToCount: count)) ?? nil).map { [UInt8]($0) } ?? []
    }

    /// Formats that have to be held in memory whole stop here rather than exhaust the phone.
    static func whole(_ url: URL, limit: Int = 256 << 20) throws -> [UInt8] {
        guard let d = try? Data(contentsOf: url, options: .mappedIfSafe) else { throw BookProblem.damaged }
        guard d.count <= limit else { throw BookProblem.tooLarge }
        guard !d.isEmpty else { throw BookProblem.empty }
        return [UInt8](d)
    }

    static func isPicture(_ b: [UInt8]) -> Bool {
        if b.count < 12 { return false }
        if b[0] == 0xFF && b[1] == 0xD8 { return true }
        if b[0] == 0x89 && b.hasASCII(1, "PNG") { return true }
        if b.starts("GIF8") || b.starts("BM") { return true }
        if b.starts("RIFF") && b.hasASCII(8, "WEBP") { return true }
        if (b[0] == 0x49 && b[1] == 0x49 && b[2] == 0x2A && b[3] == 0) || (b[0] == 0x4D && b[1] == 0x4D && b[2] == 0 && b[3] == 0x2A) { return true }
        if b.hasASCII(4, "ftyp") {
            for brand in ["heic", "heix", "hevc", "mif1", "msf1", "heim", "heis", "avif"] where b.hasASCII(8, brand) { return true }
        }
        return false
    }
}

/// Works out what kind of book a file is, and hands it to the reader for that kind.
enum BookReader {
    static let pictureTypes: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "webp", "gif", "bmp", "avif"]

    private static let byName: [String: BookFormat] = [
        "epub": .epub, "kepub": .epub, "mobi": .mobi, "azw": .mobi, "azw3": .mobi, "azw4": .mobi, "prc": .mobi, "pdb": .palm,
        "fb2": .fb2, "fbz": .fb2, "docx": .docx, "odt": .odt, "rtf": .rtf, "html": .html, "htm": .html, "xhtml": .html, "htmlz": .html,
        "mht": .html, "mhtml": .html, "webarchive": .html, "txt": .text, "text": .text, "md": .text, "markdown": .text, "txtz": .text,
        "pdf": .pdf, "djvu": .djvu, "djv": .djvu, "kfx": .kfx, "cbz": .comic, "cbr": .comic, "cb7": .comic, "cbt": .comic, "lit": .lit,
        "lrf": .lrf, "lrx": .lrf, "chm": .chm, "doc": .office, "ppt": .office, "pptx": .office, "pages": .office, "key": .office,
    ]

    static func detect(url: URL, name: String) -> BookFormat {
        let head = Files.head(url, 4096)
        let ext = Files.ext(name)
        if let f = bySignature(head, url, ext) { return f }
        if let f = byMarkup(head, ext) { return f }
        if let f = byName[ext], head.isEmpty == false { return f }
        if pictureTypes.contains(ext) { return .pictures }
        return Encodings.looksLikeText(head) ? .text : .unknown
    }

    static func read(url: URL, name: String, format: BookFormat) throws -> RawBook {
        var book: RawBook
        do {
            switch format {
            case .epub: book = try Epub.read(url: url)
            case .mobi, .palm: book = try Mobi.read(url: url, name: name)
            case .fb2: book = try Fb2.read(url: url)
            case .docx: book = try Docx.read(url: url)
            case .odt: book = try Odt.read(url: url)
            case .rtf: book = try Rtf.read(url: url)
            case .html: book = try WebPage.read(url: url, name: name)
            case .text: book = try PlainText.read(url: url, name: name)
            case .kfx:
                throw BookProblem.unsupported("This is a Kindle KFX book, which only Amazon's own apps can read. The same book as EPUB, AZW3 or PDF works.")
            case .lit:
                throw BookProblem.unsupported("Microsoft Reader (LIT) books can't be read here. The same book as EPUB or PDF works.")
            case .lrf:
                throw BookProblem.unsupported("Old Sony (LRF) books can't be read here. The same book as EPUB or PDF works.")
            default:
                throw BookProblem.unsupported("This type of file can't be read as a book. EPUB, PDF, Kindle, Word and text files work.")
            }
        } catch let p as BookProblem {
            throw p
        } catch {
            throw BookProblem.damaged
        }
        if book.pdf == nil && book.pictures.isEmpty && book.sections.isEmpty { throw BookProblem.empty }
        if book.title?.nilIfEmpty == nil { book.title = Files.title(name) }
        return book
    }

    // MARK: What a file is

    private static func bySignature(_ h: [UInt8], _ url: URL, _ ext: String) -> BookFormat? {
        if h.count >= 4 && h[0] == 0x50 && h[1] == 0x4B && (h[2] == 3 || h[2] == 5) { return insideZip(url, ext) }
        // Before PDF: a Kindle Print Replica has a whole PDF inside.
        if h.hasASCII(60, "BOOKMOBI") { return .mobi }
        // Some PDFs carry a few stray bytes before their mark.
        if let at = h.find("%PDF-", to: min(h.count, 1024)), at < 1024 { return .pdf }
        if h.starts("{\\rtf") { return .rtf }
        if h.starts("AT&TFORM") { return .djvu }
        if h.starts("ITOLITLS") { return .lit }
        if h.starts("ITSF") { return .chm }
        if h.count >= 7 && h[0] == 0xEA && h.hasASCII(1, "DRMION") { return .kfx }
        // The container's version is checked too: a text may well begin with the word "CONTENTS".
        if h.starts("CONT") && h.count >= 6 && (h[4] == 1 || h[4] == 2) && h[5] == 0 { return .kfx }
        if h.count > 8 && h[0] == 0x4C && h[1] == 0 && h[2] == 0x52 && h[3] == 0 && h[4] == 0x46 { return .lrf }
        if h.hasASCII(60, "TEXtREAd") { return .palm }
        if Files.isPicture(h) && !(h.starts("BM") && ["txt", "md"].contains(ext)) { return .pictures }
        if h.starts("bplist") { return ext == "webarchive" ? .html : nil }
        if h.starts("Rar!") || (h.count > 6 && h[0] == 0x37 && h[1] == 0x7A && h[2] == 0xBC && h[3] == 0xAF) || h.hasASCII(257, "ustar") { return .comic }
        // The container of the old Office formats.
        if h.count > 8 && h[0] == 0xD0 && h[1] == 0xCF && h[2] == 0x11 && h[3] == 0xE0 { return .office }
        return nil
    }

    /// Many formats are ZIP files; what is inside tells them apart.
    private static func insideZip(_ url: URL, _ ext: String) -> BookFormat? {
        guard let zip = try? ZipReader(url: url) else { return byName[ext] }
        let kind = zip["mimetype"].map { String(decoding: zip.head($0, 256), as: UTF8.self).trimmed } ?? ""
        if kind.hasPrefix("application/epub+zip") || zip["META-INF/container.xml"] != nil { return .epub }
        if zip["word/document.xml"] != nil { return .docx }
        if kind.hasPrefix("application/vnd.oasis.opendocument.text") { return .odt }
        if kind.isEmpty, let c = zip["content.xml"], zip.head(c, 2048).find("office:document-content") != nil { return .odt }
        let names = zip.entries.map { $0.name }
        if names.contains(where: { $0.hasPrefix("ppt/") }) || zip["Index/Document.iwa"] != nil || zip["Index.zip"] != nil { return .office }
        if names.filter({ Files.ext($0) == "fb2" }).count == 1 { return .fb2 }
        if zip["metadata.opf"] != nil || ext == "htmlz" || ext == "txtz" {
            if zip["index.txt"] != nil { return .text }
            if names.contains(where: { ["html", "htm", "xhtml"].contains(Files.ext($0)) }) { return .html }
        }
        let real = names.filter { !$0.hasPrefix("__MACOSX") && !$0.hasSuffix(".DS_Store") }
        let pictures = real.filter { pictureTypes.contains(Files.ext($0)) }.count
        if ext == "cbz" || (pictures > 0 && pictures * 5 >= real.count * 4) { return .comic }
        if zip["index.txt"] != nil { return .text }
        if zip["index.html"] != nil { return .html }
        return byName[ext]
    }

    /// FictionBook and web pages are text, recognised by how they begin.
    private static func byMarkup(_ h: [UInt8], _ ext: String) -> BookFormat? {
        guard Encodings.looksLikeText(h) else { return nil }
        let text = Encodings.decode(h).lowercased()
        var rest = Substring(text).drop { $0.isWhitespace || $0 == "\u{FEFF}" }
        while rest.hasPrefix("<?") || rest.hasPrefix("<!--") {
            let mark = rest.hasPrefix("<?") ? "?>" : "-->"
            guard let r = rest.range(of: mark) else { break }
            rest = rest[r.upperBound...].drop { $0.isWhitespace }
        }
        if rest.hasPrefix("<fictionbook") { return .fb2 }
        if rest.hasPrefix("<!doctype html") || rest.hasPrefix("<html") { return .html }
        if rest.hasPrefix("mime-version:") || rest.hasPrefix("from: <saved by") { return .html }
        if ["txt", "md", "markdown", "text"].contains(ext) || !rest.hasPrefix("<") { return nil }
        for t in ["head", "body", "title", "meta", "div", "p", "h1", "h2", "span", "table", "section", "article", "center", "font"]
        where rest.hasPrefix("<" + t + ">") || rest.hasPrefix("<" + t + " ") { return .html }
        return nil
    }
}
