import Foundation

/// Word texts. The one large XML file is walked once and never built into a tree.
enum Docx {
    static func read(url: URL) throws -> RawBook {
        let zip = try ZipReader(url: url)
        guard let e = zip["word/document.xml"] else { throw BookProblem.damaged }
        let levels = styles(zip)
        var scan = Markup(Encodings.utf8(try zip.bytes(e, limit: 256 << 20)), html: false, prefixes: true)

        struct Open { var text = ""; var level = 0; var title = false; var list = false }
        var open: [Open] = []
        var paragraphs: [RawParagraph] = []
        var titleLine: String?
        var run = 0
        var inText = false
        var fallback = 0
        var row: [String]?
        var cell = ""
        var tables = 0

        func finish(_ p: Open) {
            let t = BookText.clean(p.text)
            if t.isEmpty { return }
            if p.title && titleLine == nil { titleLine = BookText.oneLine(t) }
            if row != nil && open.isEmpty {
                cell += cell.isEmpty ? t : " " + t
                return
            }
            let level = p.title ? 1 : p.level
            paragraphs.append(RawParagraph(level == 0 && p.list ? "• " + t : t, heading: level))
        }

        while let event = scan.next() {
            switch event {
            case .open(let tag):
                // Word stores shapes twice, a modern form and a "Fallback" copy for old readers.
                if fallback > 0 || tag.name == "mc:Fallback" {
                    if !tag.empty { fallback += 1 }
                    continue
                }
                switch tag.name {
                case "w:p": if !tag.empty { open.append(Open()) }
                case "w:pStyle":
                    if let style = tag["val"], !open.isEmpty {
                        let level = levels[style] ?? guessed(style)
                        open[open.count - 1].level = max(0, level)
                        open[open.count - 1].title = level == -1
                    }
                case "w:outlineLvl":
                    if let v = tag["val"].flatMap({ Int($0) }), v < 9, !open.isEmpty, open[open.count - 1].level == 0 { open[open.count - 1].level = v + 1 }
                case "w:numPr": if !open.isEmpty { open[open.count - 1].list = true }
                case "w:r": if !tag.empty { run += 1 }
                case "w:t": inText = !tag.empty
                case "w:tab": if run > 0, !open.isEmpty { open[open.count - 1].text += " " }
                case "w:br", "w:cr": if run > 0, !open.isEmpty { open[open.count - 1].text += "\n" }
                case "w:noBreakHyphen": if run > 0, !open.isEmpty { open[open.count - 1].text += "-" }
                case "w:tbl": if !tag.empty { tables += 1 }
                case "w:tr": if tables == 1 && !tag.empty { row = []; cell = "" }
                default: break
                }
            case .close(let n):
                if fallback > 0 {
                    fallback -= 1
                    continue
                }
                switch n {
                case "w:t": inText = false
                case "w:r": run = max(0, run - 1)
                case "w:p": if let p = open.popLast() { finish(p) }
                case "w:tc": if row != nil && tables == 1 { row?.append(cell); cell = "" }
                case "w:tr":
                    if tables == 1, let cells = row {
                        let line = cells.filter { !$0.isEmpty }.joined(separator: " | ")
                        if !line.isEmpty { paragraphs.append(RawParagraph(line)) }
                        row = nil
                    }
                case "w:tbl": tables = max(0, tables - 1)
                default: break
                }
            case .text(let s):
                if inText && fallback == 0 && !open.isEmpty { open[open.count - 1].text += s }
            }
        }

        var book = RawBook(title: nil, author: nil, format: .docx)
        if let e = zip["docProps/core.xml"], let b = try? zip.bytes(e) {
            let core = XMLNode.parse(b)
            book.title = BookText.oneLine(core.first("title")?.text).nilIfEmpty
            book.author = BookText.oneLine(core.first("creator")?.text).nilIfEmpty
            book.language = core.first("language")?.text.nilIfEmpty
        }
        if book.title == nil { book.title = titleLine }
        book.sections = Chapters.tidy(Chapters.sections(paragraphs))
        if book.sections.isEmpty { throw BookProblem.empty }
        return book
    }

    /// Heading levels by style id, from the names in `styles.xml` ("heading 1" in every language of Word). -1 is "Title".
    private static func styles(_ zip: ZipReader) -> [String: Int] {
        guard let e = zip["word/styles.xml"], let b = try? zip.bytes(e) else { return [:] }
        var found: [String: Int] = [:]
        for s in XMLNode.parse(b).all("style") {
            let id = s["styleId"]
            let name = (s.child("name")?["val"] ?? "").lowercased()
            if name == "title" { found[id] = -1 }
            if name.hasPrefix("heading "), let n = Int(name.dropFirst(8)) { found[id] = n }
        }
        return found
    }

    private static func guessed(_ style: String) -> Int {
        let s = style.lowercased()
        if s == "title" { return -1 }
        if s.hasPrefix("heading"), let n = Int(s.dropFirst(7)) { return n }
        return 0
    }
}

/// OpenDocument texts (LibreOffice).
enum Odt {
    static func read(url: URL) throws -> RawBook {
        let zip = try ZipReader(url: url)
        guard let e = zip["content.xml"] else { throw BookProblem.damaged }
        var scan = Markup(Encodings.utf8(try zip.bytes(e, limit: 256 << 20)), html: false, prefixes: true)
        // Deleted passages kept for change tracking, comments, footnotes and the descriptions of pictures.
        let out: Set<String> = ["text:tracked-changes", "text:note", "office:annotation", "svg:title", "svg:desc"]
        var paragraphs: [RawParagraph] = []
        var open: [(text: String, level: Int)] = []
        var skip = 0
        var list = 0
        var firstInItem = false
        var tables = 0
        var row: [String] = []
        var cell = ""

        while let event = scan.next() {
            switch event {
            case .open(let tag):
                if skip > 0 || out.contains(tag.name) {
                    if !tag.empty { skip += 1 }
                    continue
                }
                switch tag.name {
                case "text:h": if !tag.empty { open.append(("", Int(tag["outline-level"] ?? "1") ?? 1)) }
                case "text:p": if !tag.empty { open.append(("", 0)) }
                case "text:s":
                    if !open.isEmpty { open[open.count - 1].text += " " }
                case "text:tab": if !open.isEmpty { open[open.count - 1].text += " " }
                case "text:line-break": if !open.isEmpty { open[open.count - 1].text += "\n" }
                case "text:list": if !tag.empty { list += 1 }
                case "text:list-item": firstInItem = true
                case "table:table": if !tag.empty { tables += 1 }
                case "table:table-row": if tables == 1 { row = []; cell = "" }
                default: break
                }
            case .close(let n):
                if skip > 0 {
                    skip -= 1
                    continue
                }
                switch n {
                case "text:h", "text:p":
                    guard let p = open.popLast() else { continue }
                    let t = BookText.clean(p.text)
                    if t.isEmpty { continue }
                    if tables == 1 && open.isEmpty {
                        cell += cell.isEmpty ? t : " " + t
                    } else {
                        let bullet = p.level == 0 && list > 0 && firstInItem
                        firstInItem = false
                        paragraphs.append(RawParagraph(bullet ? "• " + t : t, heading: p.level))
                    }
                case "text:list": list = max(0, list - 1)
                case "table:table-cell": if tables == 1 { row.append(cell); cell = "" }
                case "table:table-row":
                    if tables == 1 {
                        let line = row.filter { !$0.isEmpty }.joined(separator: " | ")
                        if !line.isEmpty { paragraphs.append(RawParagraph(line)) }
                        row = []
                    }
                case "table:table": tables = max(0, tables - 1)
                default: break
                }
            case .text(let s):
                if skip == 0 && !open.isEmpty { open[open.count - 1].text += s.replacingOccurrences(of: "\n", with: " ") }
            }
        }

        var book = RawBook(title: nil, author: nil, format: .odt)
        if let e = zip["meta.xml"], let b = try? zip.bytes(e) {
            let meta = XMLNode.parse(b)
            book.title = BookText.oneLine(meta.first("title")?.text).nilIfEmpty
            // "initial-creator" wrote the document; "creator" is whoever saved it last.
            book.author = BookText.oneLine(meta.first("initial-creator")?.text).nilIfEmpty ?? BookText.oneLine(meta.first("creator")?.text).nilIfEmpty
            book.language = meta.first("language")?.text.nilIfEmpty
        }
        book.sections = Chapters.tidy(Chapters.sections(paragraphs))
        if book.sections.isEmpty { throw BookProblem.empty }
        return book
    }
}
