import Foundation

/// Text files, Markdown, Calibre's TXTZ, and the chapter guessing that RTF and Palm books share with them.
enum PlainText {
    private static let keywords: Set<String> = ["chapter", "part", "book", "section", "lesson", "act", "canto", "letter"]
    private static let numbers: Set<String> = [
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen",
        "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty", "first", "second", "third", "fourth", "fifth", "last",
    ]

    static func read(url: URL, name: String) throws -> RawBook {
        if Files.head(url, 4).starts("PK") {
            let zip = try ZipReader(url: url)
            guard let e = zip["index.txt"] ?? zip.entries.first(where: { ["txt", "md"].contains(Files.ext($0.name)) }) else { throw BookProblem.damaged }
            let meta = Opf.metadata(in: zip)
            var b = book(Encodings.decode(try zip.bytes(e)), format: .text)
            b.title = meta.title ?? b.title
            b.author = meta.author ?? b.author
            b.language = meta.language
            if b.sections.isEmpty { throw BookProblem.empty }
            return b
        }
        let text = Encodings.decode(try Files.whole(url))
        let b = ["md", "markdown"].contains(Files.ext(name)) ? markdown(text) : book(text, format: .text)
        if b.sections.isEmpty { throw BookProblem.empty }
        return b
    }

    /// A book from raw text: paragraphs are rebuilt from hard-wrapped lines, then chapters are looked for.
    static func book(_ text: String, format: BookFormat) -> RawBook {
        var b = book(paragraphs: paragraphs(text).map { RawParagraph($0) }, format: format)
        // Project Gutenberg's files open with "Title: …" and "Author: …" lines. Both must be there to be believed.
        let top = String(text.prefix(4000))
        if let t = stated("Title:", in: top), let a = stated("Author:", in: top) {
            b.title = t
            b.author = a
        }
        return b
    }

    private static func stated(_ key: String, in top: String) -> String? {
        for line in top.split(whereSeparator: { $0.isNewline }) where line.hasPrefix(key) {
            return String(line.dropFirst(key.count)).trimmed.nilIfEmpty
        }
        return nil
    }

    /// A book from text that already comes as paragraphs (RTF knows its own paragraph ends).
    static func book(paragraphs: [RawParagraph], format: BookFormat) -> RawBook {
        var b = RawBook(title: nil, author: nil, format: format)
        // Guessed headings also catch the lines of a contents list; folding those short pieces forward leaves the
        // real chapters.
        b.sections = Chapters.tidy(guessed(paragraphs), tinyBelow: Chapters.tiny)
        return b
    }

    /// Sections by lines that look like chapter titles.
    static func guessed(_ paragraphs: [RawParagraph]) -> [RawSection] {
        var out = paragraphs
        let byWord = paragraphs.filter { isKeywordHeading($0.text) }.count
        let byCaps = paragraphs.filter { isCapsHeading($0.text) }.count
        // Fewer than three hits is more likely a coincidence than a book's structure.
        if byWord >= 3 {
            for i in out.indices where isKeywordHeading(out[i].text) { out[i].heading = 1 }
        } else if byCaps >= 3 {
            for i in out.indices where isCapsHeading(out[i].text) { out[i].heading = 1 }
        }
        var sections: [RawSection] = []
        var current = RawSection(title: "", paragraphs: [])
        for p in out {
            if p.heading == 1 {
                if !current.paragraphs.isEmpty { sections.append(current) }
                current = RawSection(title: BookText.oneLine(p.text), paragraphs: [])
            }
            current.paragraphs.append(p)
        }
        if !current.paragraphs.isEmpty { sections.append(current) }
        return sections
    }

    /// "CHAPTER IV. The King", "Part Two", "Book 3".
    static func isKeywordHeading(_ s: String) -> Bool {
        if s.utf8.count > 160 || s.count > 80 { return false }
        let parts = s.lowercased().split(maxSplits: 2, whereSeparator: { $0 == " " || $0 == "\n" })
        guard parts.count >= 2, keywords.contains(String(parts[0])) else { return false }
        let number = parts[1].filter { $0.isLetter || $0.isNumber }
        if number.isEmpty { return false }
        // "Part of the reason …" and "book a table" are sentences, not headings.
        if number.allSatisfy({ $0.isNumber }) || numbers.contains(number) { return !s.hasSuffix(",") }
        return number.count <= 7 && number.allSatisfy { "ivxlcdm".contains($0) } && !s.hasSuffix(",")
    }

    /// A short line in capitals standing alone, e.g. "PROLOGUE" or "THE LONG WAY HOME".
    static func isCapsHeading(_ s: String) -> Bool {
        if s.count < 3 || s.count > 60 || s.contains("\n") { return false }
        let letters = s.filter { $0.isLetter }.count
        return letters >= 3 && s == s.uppercased() && s != s.lowercased()
    }

    /// Most e-texts are hard-wrapped at 70 to 80 columns with a blank line between paragraphs, and their lines have to
    /// be joined again; files that keep each paragraph on one long line must be left alone.
    static func paragraphs(_ text: String) -> [String] {
        let lines = self.lines(text)
        var filled = 0
        var blocks = 0
        var long = 0
        var before = true
        for l in lines {
            if l.isEmpty {
                before = true
                continue
            }
            filled += 1
            if before { blocks += 1 }
            before = false
            if l.utf8.count > 110 { long += 1 }
        }
        let wrapped = blocks >= 2 && blocks * 40 >= filled && long * 20 < filled
        if !wrapped { return lines.filter { !$0.isEmpty } }
        var out: [String] = []
        var current = ""
        for l in lines {
            if l.isEmpty {
                if !current.isEmpty { out.append(current) }
                current = ""
            } else if current.isEmpty && l.count <= 40 && isKeywordHeading(l) {
                out.append(l)
            } else {
                current += current.isEmpty ? l : " " + l
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// The lines without the spaces around them. Works on bytes: splitting a long book letter by letter is slow.
    static func lines(_ text: String) -> [String] {
        var out: [String] = []
        let b = Array(text.utf8)
        var start = 0
        func add(_ end: Int) {
            var from = start
            var to = end
            while from < to && (b[from] == 0x20 || b[from] == 0x09) { from += 1 }
            while to > from && (b[to - 1] == 0x20 || b[to - 1] == 0x09) { to -= 1 }
            out.append(String(decoding: b[from..<to], as: UTF8.self))
        }
        var i = 0
        while i < b.count {
            let c = b[i]
            if c == 10 || c == 13 || c == 12 {
                add(i)
                if c == 13, i + 1 < b.count, b[i + 1] == 10 { i += 1 }
                // A form feed ends a paragraph as well as a line.
                if c == 12 { out.append("") }
                start = i + 1
            }
            i += 1
        }
        add(b.count)
        return out
    }

    /// Markdown: `#` lines are the headings; the markup inside paragraphs is left as written.
    static func markdown(_ text: String) -> RawBook {
        var paragraphs: [RawParagraph] = []
        var current = ""
        var fenced = false
        func end() {
            if !current.trimmed.isEmpty { paragraphs.append(RawParagraph(current)) }
            current = ""
        }
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline }) {
            let line = String(raw).trimmed
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                end()
                fenced.toggle()
                continue
            }
            if fenced {
                current += raw + "\n"
                continue
            }
            let marks = line.prefix { $0 == "#" }.count
            if line.isEmpty {
                end()
            } else if marks >= 1 && marks <= 6 && line.dropFirst(marks).first == " " {
                end()
                var title = String(line.dropFirst(marks)).trimmed
                while title.hasSuffix("#") { title.removeLast() }
                if !title.trimmed.isEmpty { paragraphs.append(RawParagraph(title.trimmed, heading: marks)) }
            } else if startsItem(line) {
                current += current.isEmpty ? line : "\n" + line
            } else {
                current += current.isEmpty ? line : " " + line
            }
        }
        end()
        var b = RawBook(title: nil, author: nil, format: .text)
        let tops = paragraphs.filter { $0.heading == 1 }
        // A single top heading is the document's title; several of them are its chapters.
        if tops.count == 1 { b.title = tops[0].text }
        b.sections = Chapters.tidy(Chapters.split(paragraphs))
        return b
    }

    static func startsItem(_ line: String) -> Bool {
        guard let c = line.first else { return false }
        if c == "•" || c == "●" || c == "▪" || c == "◦" || c == ">" || c == "|" { return true }
        let rest = line.dropFirst()
        if (c == "-" || c == "*" || c == "+" || c == "–") && rest.first == " " { return true }
        let digits = line.prefix { $0.isNumber }
        if !digits.isEmpty && digits.count <= 3 {
            let after = line.dropFirst(digits.count)
            return (after.first == "." || after.first == ")") && after.dropFirst().first == " "
        }
        return false
    }
}
