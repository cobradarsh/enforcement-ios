import Foundation

/// Title, author and language as an OPF file records them (EPUB, and the `metadata.opf` in HTMLZ and TXTZ).
struct Opf {
    var title: String?
    var author: String?
    var language: String?

    static func metadata(_ opf: XMLNode) -> Opf {
        let scope = opf.first("metadata") ?? opf
        var m = Opf()
        m.title = scope.all("title").map { BookText.oneLine($0.text) }.first { !$0.isEmpty }
        var authors: [String] = []
        for c in scope.all("creator") {
            let name = BookText.oneLine(c.text)
            if !name.isEmpty && !authors.contains(name) { authors.append(name) }
        }
        m.author = authors.isEmpty ? nil : authors.joined(separator: ", ")
        m.language = scope.all("language").map { $0.text.trimmed }.first { !$0.isEmpty }
        return m
    }

    static func metadata(in zip: ZipReader) -> Opf {
        guard let e = zip["metadata.opf"], let b = try? zip.bytes(e) else { return Opf() }
        return metadata(XMLNode.parse(b))
    }
}

enum Epub {
    /// Scrambling of embedded fonts. It does not lock the text, so a book that only has these is not copy-protected.
    private static let fontOnly: Set<String> = ["http://www.idpf.org/2008/embedding", "http://ns.adobe.com/pdf/enc#RC"]

    /// No single chapter is this long; a merged one beyond it means the contents list was too thin to trust.
    private static let maxChapterWords = 30_000

    private struct Item {
        let path: String
        let type: String
        let properties: String
        var isPage: Bool { type.contains("html") || ["xhtml", "html", "htm"].contains(Files.ext(path)) }
        var isPicture: Bool { type.hasPrefix("image/") && !type.contains("svg") }
    }

    private struct Page {
        let listed: String?
        let heading: String
        let paragraphs: [RawParagraph]
    }

    static func read(url: URL) throws -> RawBook {
        let zip = try ZipReader(url: url)
        try checkProtection(zip)
        let opfPath = try packagePath(zip)
        guard let opfEntry = zip[opfPath] else { throw BookProblem.damaged }
        let opf = XMLNode.parse(try zip.bytes(opfEntry))
        let folder = Files.folder(opfPath)
        var items: [String: Item] = [:]
        var order: [Item] = []
        for node in opf.first("manifest")?.all("item") ?? [] {
            let item = Item(path: resolve(folder, node["href"]), type: node["media-type"].lowercased(), properties: node["properties"])
            items[node["id"]] = item
            order.append(item)
        }
        guard let spine = opf.first("spine") else { throw BookProblem.damaged }
        var reading = spine.all("itemref").compactMap { items[$0["idref"]] }
        if reading.isEmpty { reading = order.filter { $0.isPage } }
        let nav = order.first { $0.properties.split(separator: " ").contains("nav") }
        let titles = contents(zip, nav: nav, ncx: items[spine["toc"]] ?? order.first { $0.type == "application/x-dtbncx+xml" })

        var pages: [Page] = []
        var unreadable = 0
        var pictures: [PictureSource] = []
        var picturePages = 0
        for item in reading {
            if item.isPicture {
                pictures.append(.entry(item.path))
                picturePages += 1
                continue
            }
            // The contents page of an EPUB 3 is a list of links, not something to read.
            if !item.isPage || item.path == nav?.path { continue }
            guard let entry = zip[item.path], let bytes = try? zip.bytes(entry) else {
                unreadable += 1
                continue
            }
            let page = HTMLText.read(bytes)
            for source in page.images {
                let path = resolve(Files.folder(item.path), source)
                if zip[path] != nil { pictures.append(.entry(path)) }
            }
            if page.paragraphs.isEmpty {
                if !page.images.isEmpty { picturePages += 1 }
                continue
            }
            let heading = page.paragraphs.first { $0.heading > 0 && $0.heading <= 3 }?.text ?? ""
            pages.append(Page(listed: titles[item.path], heading: heading, paragraphs: page.paragraphs))
        }

        let meta = Opf.metadata(opf)
        var book = RawBook(title: meta.title, author: meta.author, format: .epub, language: meta.language)
        book.sections = Chapters.tidy(sections(pages), tinyBelow: Chapters.tiny)
        book.cover = cover(opf, zip, folder, items, order)
        if unreadable > 0 {
            book.warnings.append(unreadable == 1 ? "1 part of this book could not be read and was left out."
                                                 : "\(unreadable) parts of this book could not be read and were left out.")
        }
        let words = book.sections.reduce(0) { $0 + $1.paragraphs.reduce(0) { $0 + BookText.words($1.text) } }
        if pictures.count >= 3 && words < pictures.count * 25 {
            // A scanned book in an EPUB: the pictures are its pages.
            book.pictures = pictures
            book.sections = []
        } else if picturePages >= 3 {
            book.warnings.append("\(picturePages) pages of this book are pictures without text and were left out.")
        }
        if book.sections.isEmpty && book.pictures.isEmpty { throw BookProblem.empty }
        return book
    }

    /// Real copy protection encrypts the pages and lists them in `encryption.xml`. Adobe also adds `rights.xml`, Apple
    /// `sinf.xml`, Readium `license.lcpl`.
    private static func checkProtection(_ zip: ZipReader) throws {
        for name in ["META-INF/rights.xml", "META-INF/license.lcpl", "META-INF/sinf.xml"] where zip[name] != nil {
            throw BookProblem.locked
        }
        guard let e = zip["META-INF/encryption.xml"], let b = try? zip.bytes(e) else { return }
        for method in XMLNode.parse(b).all("EncryptionMethod") where !fontOnly.contains(method["Algorithm"].trimmed) {
            throw BookProblem.locked
        }
    }

    private static func packagePath(_ zip: ZipReader) throws -> String {
        if let e = zip["META-INF/container.xml"], let b = try? zip.bytes(e) {
            for root in XMLNode.parse(b).all("rootfile") {
                let path = resolve("", root["full-path"])
                if zip[path] != nil { return path }
            }
        }
        // A few home-made books lack the container file but are otherwise fine.
        guard let opf = zip.entries.first(where: { Files.ext($0.name) == "opf" }) else { throw BookProblem.damaged }
        return opf.name
    }

    /// Chapter titles by file, from the EPUB 3 contents page or, failing that, the older `toc.ncx`.
    private static func contents(_ zip: ZipReader, nav: Item?, ncx: Item?) -> [String: String] {
        var titles: [String: String] = [:]
        func add(_ folder: String, _ href: String, _ title: String) {
            let path = resolve(folder, href)
            let t = BookText.oneLine(title)
            // The first entry for a file names the file; later ones point at sub-headings inside it.
            if !path.isEmpty && !t.isEmpty && titles[path] == nil { titles[path] = t }
        }
        if let nav, let e = zip[nav.path], let b = try? zip.bytes(e) {
            let lists = XMLNode.parse(b, html: true).all("nav")
            if let list = lists.first(where: { $0["type"].contains("toc") }) ?? lists.first {
                for a in list.all("a") { add(Files.folder(nav.path), a["href"], a.text) }
            }
        }
        if !titles.isEmpty { return titles }
        if let ncx, let e = zip[ncx.path], let b = try? zip.bytes(e) {
            for point in XMLNode.parse(b).all("navPoint") {
                add(Files.folder(ncx.path), point.child("content")?["src"] ?? "", point.child("navLabel")?.text ?? "")
            }
        }
        return titles
    }

    private static func sections(_ pages: [Page]) -> [RawSection] {
        // One long file with all the chapters in it: go by its headings.
        if pages.count == 1 { return Chapters.sections(pages[0].paragraphs) }
        let separate = pages.map { RawSection(title: $0.listed ?? $0.heading, paragraphs: $0.paragraphs) }
        if pages.filter({ $0.listed != nil }).count < 3 { return separate }
        // Converters cut long chapters into several files and list only the first; a file that is neither listed nor
        // starts a heading of its own is the rest of the chapter before it.
        var joined: [RawSection] = []
        var inside = false
        for p in pages {
            if inside && p.listed == nil && p.heading.isEmpty {
                joined[joined.count - 1].paragraphs += p.paragraphs
            } else {
                joined.append(RawSection(title: p.listed ?? p.heading, paragraphs: p.paragraphs))
                inside = p.listed != nil
            }
        }
        for s in joined where s.paragraphs.reduce(0, { $0 + BookText.words($1.text) }) > maxChapterWords { return separate }
        return joined
    }

    private static func cover(_ opf: XMLNode, _ zip: ZipReader, _ folder: String, _ items: [String: Item], _ order: [Item]) -> Data? {
        var paths: [String] = []
        for i in order where i.properties.split(separator: " ").contains("cover-image") { paths.append(i.path) }
        for m in opf.first("metadata")?.all("meta") ?? [] where m["name"].lowercased() == "cover" {
            if let i = items[m["content"]] { paths.append(i.path) } else { paths.append(resolve(folder, m["content"])) }
        }
        for i in order where i.isPicture && i.path.lowercased().contains("cover") { paths.append(i.path) }
        for p in paths {
            guard let e = zip[p], let b = try? zip.bytes(e, limit: 24 << 20), Files.isPicture(b) else { continue }
            return Data(b)
        }
        return nil
    }

    /// The ZIP entry a link points at: relative to `folder`, without `#fragment`, `%20` escapes or `../`.
    static func resolve(_ folder: String, _ href: String) -> String {
        let bare = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        if bare.isEmpty { return "" }
        let path = bare.removingPercentEncoding ?? bare
        var parts: [Substring] = path.hasPrefix("/") ? [] : folder.split(separator: "/")
        for p in path.split(separator: "/") {
            if p == "." { continue }
            if p == ".." { _ = parts.popLast() } else { parts.append(p) }
        }
        return parts.joined(separator: "/")
    }
}
