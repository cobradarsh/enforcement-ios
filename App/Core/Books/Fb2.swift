import Foundation

/// FictionBook 2: one XML file, alone or inside a ZIP (`.fb2.zip`).
enum Fb2 {
    private static let notes: Set<String> = ["notes", "comments", "footnotes"]

    static func read(url: URL) throws -> RawBook {
        if Files.head(url, 4).starts("PK") {
            let zip = try ZipReader(url: url)
            guard let e = zip.entries.first(where: { Files.ext($0.name) == "fb2" }) else { throw BookProblem.damaged }
            return try read(try zip.bytes(e, limit: 256 << 20))
        }
        return try read(try Files.whole(url))
    }

    static func read(_ raw: [UInt8]) throws -> RawBook {
        let bytes = Encodings.utf8(raw, declared: Encodings.declared(in: raw))
        guard bytes.find("<FictionBook", to: min(bytes.count, 8192)) != nil else { throw BookProblem.damaged }
        var scan = Markup(bytes, html: false)
        var book = RawBook(title: nil, author: nil, format: .fb2)
        var paragraphs: [RawParagraph] = []
        var coverID: String?

        // Where the reader stands.
        var inInfo = false
        var inAuthor = false
        var inCover = false
        var name: [String: String] = [:]
        var authors: [String] = []
        var field = ""
        var body = false
        var depth = 0
        var titleDepth = 0
        var textDepth = 0
        var verse = false
        var poems = 0
        var text = ""
        var titleText = ""
        // Converted files often have no titles, only short paragraphs in bold.
        var titled = false
        var bold = 0
        var allBold = true
        var boldLines: [Int] = []

        func endParagraph() {
            let t = BookText.clean(text)
            text = ""
            if !t.isEmpty {
                if allBold, t.count <= 120 { boldLines.append(paragraphs.count) }
                paragraphs.append(RawParagraph(t))
            }
            allBold = true
        }

        while let event = scan.next() {
            switch event {
            case .open(let tag):
                switch tag.name {
                case "title-info": inInfo = true
                case "author" where inInfo && !tag.empty: inAuthor = true; name = [:]
                case "coverpage": inCover = !tag.empty
                case "image" where inCover:
                    if coverID == nil { coverID = tag["href"].map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 } }
                case "book-title", "first-name", "middle-name", "last-name", "nickname", "lang":
                    if inInfo { field = tag.name }
                case "body":
                    // Footnotes live in a body of their own; out of context they are not something to read through.
                    body = !notes.contains((tag["name"] ?? "").lowercased())
                    depth = 0
                case "section" where body && !tag.empty:
                    endParagraph()
                    depth += 1
                case "title" where body && !tag.empty:
                    endParagraph()
                    titleDepth += 1
                    titleText = ""
                case "p", "subtitle", "text-author", "td", "th":
                    if body && !tag.empty {
                        if tag.name == "td" || tag.name == "th" { if !text.isEmpty { text += " | " } } else if !verse { endParagraph() }
                        textDepth += 1
                    }
                case "strong" where !tag.empty: bold += 1
                case "poem" where body && !tag.empty: endParagraph(); poems += 1
                case "stanza" where body: endParagraph(); verse = true
                case "v" where body && !tag.empty: textDepth += 1
                case "binary":
                    if let id = coverID, tag["id"] == id, book.cover == nil {
                        if case .text(let s)? = scan.next(), let d = Data(base64Encoded: s, options: .ignoreUnknownCharacters) { book.cover = d }
                    } else if !tag.empty {
                        scan.skipContent(of: "binary")
                    }
                default: break
                }
            case .close(let n):
                switch n {
                case "title-info": inInfo = false
                case "author" where inAuthor:
                    inAuthor = false
                    let full = ["first-name", "middle-name", "last-name"].compactMap { name[$0]?.nilIfEmpty }.joined(separator: " ")
                    if let a = full.nilIfEmpty ?? name["nickname"]?.nilIfEmpty { authors.append(a) }
                case "coverpage": inCover = false
                case "book-title", "first-name", "middle-name", "last-name", "nickname", "lang": field = ""
                case "body": endParagraph(); body = false
                case "section" where body: endParagraph(); depth = max(0, depth - 1)
                case "title" where body && titleDepth > 0:
                    titleDepth -= 1
                    let t = BookText.oneLine(titleText)
                    titleText = ""
                    // The title of the whole body is the book's own title repeated.
                    if !t.isEmpty {
                        paragraphs.append(RawParagraph(t, heading: depth == 0 ? 0 : min(depth + (poems > 0 ? 2 : 0), 6)))
                        if depth > 0 { titled = true }
                    }
                case "p", "subtitle", "text-author":
                    if body && textDepth > 0 {
                        textDepth -= 1
                        if titleDepth > 0 { titleText += " " } else { endParagraph() }
                    }
                case "strong": bold = max(0, bold - 1)
                case "td", "th": if textDepth > 0 { textDepth -= 1 }
                case "tr" where body: endParagraph()
                case "v": if textDepth > 0 { textDepth -= 1; text += "\n" }
                case "stanza": endParagraph(); verse = false
                case "poem": endParagraph(); poems = max(0, poems - 1)
                default: break
                }
            case .text(let s):
                if !field.isEmpty {
                    if inAuthor { name[field, default: ""] += s.trimmed } else if inInfo && field == "book-title" {
                        book.title = BookText.oneLine((book.title ?? "") + s)
                    } else if inInfo && field == "lang" { book.language = s.trimmed.nilIfEmpty ?? book.language }
                } else if titleDepth > 0 {
                    titleText += s
                } else if textDepth > 0 {
                    text += s.replacingOccurrences(of: "\n", with: " ")
                    if bold == 0, !s.trimmed.isEmpty { allBold = false }
                }
            }
        }
        endParagraph()
        if !titled, boldLines.count > 1, boldLines.count * 4 < paragraphs.count {
            for i in boldLines { paragraphs[i].heading = 1 }
        }
        book.author = authors.isEmpty ? nil : authors.joined(separator: ", ")
        book.sections = Chapters.tidy(Chapters.split(paragraphs))
        if book.sections.isEmpty { throw BookProblem.empty }
        return book
    }
}
