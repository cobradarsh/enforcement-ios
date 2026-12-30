import Foundation

/// Clean-up and counting shared by every format, so all books reach the app in the same shape.
enum BookText {
    /// NFC, single spaces, trimmed lines, no invisible characters. A line break inside a paragraph is kept; blank
    /// lines become one blank line.
    static func clean(_ s: String) -> String {
        // Plain ASCII, the bulk of most books, has nothing to compose.
        let text = s.utf8.allSatisfy({ $0 < 0x80 }) ? s : s.precomposedStringWithCanonicalMapping
        var out = String.UnicodeScalarView()
        var line = String.UnicodeScalarView()
        var blankBefore = false
        var afterReturn = false

        func endLine() {
            if line.last == " " { line.removeLast() }
            if line.isEmpty {
                blankBefore = true
                return
            }
            if !out.isEmpty {
                out.append("\n")
                if blankBefore { out.append("\n") }
            }
            out.append(contentsOf: line)
            line.removeAll(keepingCapacity: true)
            blankBefore = false
        }

        for u in text.unicodeScalars {
            let v = u.value
            if v == 10 && afterReturn {
                afterReturn = false
                continue
            }
            afterReturn = false
            if v > 32 && v < 127 {
                line.append(u)
                continue
            }
            switch v {
            case 10, 0x2028:
                endLine()
            case 13:
                endLine()
                afterReturn = true
            case 12, 0x2029:
                endLine()
                blankBefore = true
            case 9, 32, 0xA0, 0x1680, 0x2000...0x200A, 0x202F, 0x205F, 0x3000:
                if let last = line.last, last != " " { line.append(" ") }
            case 0xAD, 0x200B, 0xFEFF, 0xFFFC, 0...8, 11, 14...31, 127...159:
                // Soft hyphens, zero-width spaces and controls only get in the way of finding a quote.
                break
            default:
                line.append(u)
            }
        }
        endLine()
        return String(out)
    }

    /// A title or name on one line, cut short if a whole paragraph was marked as a heading.
    static func oneLine(_ s: String?) -> String {
        guard let s, !s.isEmpty else { return "" }
        let line = clean(s).split(whereSeparator: { $0 == "\n" || $0 == " " }).joined(separator: " ")
        return line.count <= 140 ? line : String(line.prefix(139)) + "…"
    }

    static func words(_ s: String) -> Int {
        var n = 0
        var inside = false
        for c in s.utf8 {
            let space = c == 32 || c == 10 || c == 9 || c == 13
            if !space && !inside { n += 1 }
            inside = !space
        }
        if n > 0 { return max(n, wide(s)) }
        return n
    }

    /// Chinese and Japanese write no spaces; two characters count as a word there.
    private static func wide(_ s: String) -> Int {
        var n = 0
        for u in s.unicodeScalars where isWide(u.value) { n += 1 }
        return n / 2
    }

    private static func isWide(_ v: UInt32) -> Bool {
        (v >= 0x3040 && v <= 0x30FF) || (v >= 0x3400 && v <= 0x9FFF) || (v >= 0xAC00 && v <= 0xD7AF) || (v >= 0x20000 && v <= 0x2FFFF)
    }

    /// About how many tokens the text is for Claude.
    static func tokens(_ s: String) -> Int {
        var ascii = 0
        var wide = 0
        var other = 0
        for u in s.unicodeScalars {
            let v = u.value
            if v < 128 { ascii += 1 } else if isWide(v) { wide += 1 } else { other += 1 }
        }
        let sum = Double(ascii) / 3.3 + Double(wide) + Double(other) * 0.8
        return Int(sum.rounded(.up))
    }
}

/// Chapters out of paragraphs, for the formats that only have headings to go by.
enum Chapters {
    /// Below this many characters a section is a cover line or a dedication rather than a chapter.
    static let tiny = 200

    /// By the headings a file marks or, when it marks none, by the lines that look like chapter titles.
    static func sections(_ paragraphs: [RawParagraph]) -> [RawSection] {
        paragraphs.contains { $0.heading > 0 } ? split(paragraphs) : PlainText.guessed(paragraphs)
    }

    /// Cuts at the headings that make chapters: the deepest level whose sections are still long enough to be ones.
    static func split(_ paragraphs: [RawParagraph]) -> [RawSection] {
        var words = 0
        var count = [Int](repeating: 0, count: 8)
        for p in paragraphs {
            words += BookText.words(p.text)
            if p.heading > 0 { count[min(p.heading, 7)] += 1 }
        }
        var level = 0
        var sum = 0
        for l in 1...6 where count[l] > 0 {
            sum += count[l]
            if sum < 2 { continue }
            if level == 0 || (words / sum >= 700 && sum <= 120) { level = l } else { break }
        }
        if level == 0 { return [RawSection(title: "", paragraphs: paragraphs)] }
        var out: [RawSection] = []
        var current = RawSection(title: "", paragraphs: [])
        for p in paragraphs {
            if p.heading > 0 && p.heading <= level {
                if !current.paragraphs.isEmpty { out.append(current) }
                current = RawSection(title: BookText.oneLine(p.text), paragraphs: [])
            }
            current.paragraphs.append(p)
        }
        if !current.paragraphs.isEmpty { out.append(current) }
        return out
    }

    /// The last step for every format: drops empty pieces, folds a section that is no more than a heading or a few
    /// lines into the one after it, and cuts one giant untitled section into parts.
    static func tidy(_ sections: [RawSection], tinyBelow: Int = 0) -> [RawSection] {
        var cleaned: [RawSection] = []
        for s in sections {
            var kept: [RawParagraph] = []
            var page: String?
            for p in s.paragraphs {
                let text = BookText.clean(p.text)
                let mark = p.page ?? page
                if text.isEmpty {
                    // An empty paragraph may still say that a printed page begins here.
                    page = mark
                    continue
                }
                kept.append(RawParagraph(text, heading: p.heading, page: mark))
                page = nil
            }
            if !kept.isEmpty { cleaned.append(RawSection(title: BookText.oneLine(s.title), paragraphs: kept)) }
        }
        var out: [RawSection] = []
        var carried = RawSection(title: "", paragraphs: [])
        for s in cleaned {
            let length = s.paragraphs.reduce(0) { $0 + $1.text.count }
            let onlyTitle = s.paragraphs.count == 1 && s.paragraphs[0].text.caseInsensitiveCompare(s.title) == .orderedSame
            let short = length < tinyBelow || onlyTitle || s.paragraphs.allSatisfy { $0.heading > 0 } || (s.title.isEmpty && length < tiny)
            carried.paragraphs += s.paragraphs
            if short {
                if !s.title.isEmpty { carried.title = s.title }
            } else {
                out.append(RawSection(title: s.title.isEmpty ? carried.title : s.title, paragraphs: carried.paragraphs))
                carried = RawSection(title: "", paragraphs: [])
            }
        }
        if !carried.paragraphs.isEmpty {
            if out.isEmpty { out.append(carried) } else { out[out.count - 1].paragraphs += carried.paragraphs }
        }
        if out.count == 1 { out = parts(out[0]) }
        for i in out.indices where out[i].title.isEmpty { out[i].title = out.count == 1 ? "" : "Part \(i + 1)" }
        return out
    }

    /// A book without any chapters is cut into parts of about 5,000 words, so that it has something to jump to.
    private static func parts(_ s: RawSection) -> [RawSection] {
        let total = s.paragraphs.reduce(0) { $0 + BookText.words($1.text) }
        if total <= 8_000 { return [s] }
        var out: [RawSection] = []
        var current = RawSection(title: "", paragraphs: [])
        var words = 0
        for p in s.paragraphs {
            current.paragraphs.append(p)
            words += BookText.words(p.text)
            if words >= 5_000 {
                out.append(current)
                current = RawSection(title: "", paragraphs: [])
                words = 0
            }
        }
        if !current.paragraphs.isEmpty {
            if words < 1_250, !out.isEmpty { out[out.count - 1].paragraphs += current.paragraphs } else { out.append(current) }
        }
        return out
    }
}

/// Cuts a book into numbered pages.
enum Paginator {
    static let pageWords = 300

    /// Printed pages when the file marks enough of them, else pages counted at about 300 words.
    static func pages(_ book: RawBook) -> (pages: [BookPage], sections: [BookSection], counted: Bool) {
        var words = 0
        var marks = 0
        for s in book.sections {
            for p in s.paragraphs {
                words += BookText.words(p.text)
                if p.page != nil { marks += 1 }
            }
        }
        // A handful of stray anchors is not a page list, and a mark on every paragraph is not one either.
        let printed = marks >= 5 && words / marks <= 1_200 && words / marks >= 80
        var pages: [BookPage] = []
        var sections: [BookSection] = []
        for s in book.sections {
            let pieces = printed ? byMark(s.paragraphs, last: pages.last?.label) : byWords(s.paragraphs)
            if pieces.isEmpty { continue }
            let index = sections.count
            sections.append(BookSection(title: s.title, first: pages.count + 1))
            for (label, paragraphs) in pieces {
                pages.append(BookPage(text: text(paragraphs), label: label, section: index))
            }
        }
        return (pages, sections, !printed)
    }

    /// For PDFs and scans: one entry for every physical page, empty ones included, so that numbers match the file.
    static func pages(ofPrinted printed: [[RawParagraph]], labels: [String?], chapters: [(title: String, page: Int)],
                      ocr: [Double?]) -> (pages: [BookPage], sections: [BookSection]) {
        var sections: [BookSection] = []
        let sorted = chapters.filter { $0.page >= 1 && $0.page <= max(1, printed.count) }.sorted { $0.page < $1.page }
        for c in sorted {
            let title = BookText.oneLine(c.title)
            if title.isEmpty { continue }
            // Two entries on one page: the first is the chapter, the second a heading inside it.
            if let last = sections.last, last.first == c.page { continue }
            sections.append(BookSection(title: title, first: c.page))
        }
        if sections.isEmpty { sections = guessed(printed) }
        if sections.isEmpty {
            sections = [BookSection(title: "", first: 1)]
        } else if sections[0].first > 1 {
            sections.insert(BookSection(title: "Beginning", first: 1), at: 0)
        }
        var pages: [BookPage] = []
        pages.reserveCapacity(printed.count)
        var section = 0
        for (i, paragraphs) in printed.enumerated() {
            while section + 1 < sections.count && sections[section + 1].first <= i + 1 { section += 1 }
            var page = BookPage(text: text(paragraphs), label: labels[safe: i] ?? nil, section: section)
            if i < ocr.count, let sure = ocr[i] {
                page.ocr = true
                page.sure = sure
            }
            pages.append(page)
        }
        return (pages, sections)
    }

    /// Chapters by their headings, for a PDF without an outline.
    private static func guessed(_ printed: [[RawParagraph]]) -> [BookSection] {
        var found: [BookSection] = []
        for (i, paragraphs) in printed.enumerated() {
            for p in paragraphs.prefix(3) where PlainText.isKeywordHeading(p.text) {
                if found.last?.first != i + 1 { found.append(BookSection(title: BookText.oneLine(p.text), first: i + 1)) }
                break
            }
        }
        // A contents page names every chapter once more; real chapters are pages apart.
        return found.count >= 3 && printed.count / found.count >= 3 ? found : []
    }

    static func text(_ paragraphs: [RawParagraph]) -> String {
        var out: [String] = []
        for p in paragraphs {
            let t = BookText.clean(p.text)
            if t.isEmpty { continue }
            if p.heading > 0 {
                out.append((p.heading == 1 ? "# " : "## ") + t.replacingOccurrences(of: "\n", with: " "))
            } else {
                out.append(t)
            }
        }
        return out.joined(separator: "\n\n")
    }

    private static func byMark(_ paragraphs: [RawParagraph], last: String?) -> [(String?, [RawParagraph])] {
        var out: [(String?, [RawParagraph])] = []
        var label = last
        var current: [RawParagraph] = []
        func close() {
            if current.isEmpty { return }
            // A stretch without marks (the notes at the end) is not one endless page.
            if current.reduce(0, { $0 + BookText.words($1.text) }) > pageWords * 4 {
                for (_, piece) in byWords(current) { out.append((label, piece)) }
            } else {
                out.append((label, current))
            }
            current = []
        }
        for p in paragraphs {
            if let mark = p.page {
                // A chapter's title stands before the mark of its page in many files.
                if current.contains(where: { $0.heading == 0 }) { close() }
                label = mark
            }
            current.append(p)
        }
        close()
        return out
    }

    private static func byWords(_ paragraphs: [RawParagraph]) -> [(String?, [RawParagraph])] {
        var out: [(String?, [RawParagraph])] = []
        var current: [RawParagraph] = []
        var words = 0
        for p in paragraphs {
            for piece in cut(p) {
                let n = BookText.words(piece.text)
                // A heading goes with the text after it, not at the foot of a page.
                if !current.isEmpty && (words + n > pageWords + 60 || (piece.heading > 0 && words > pageWords * 3 / 4)) {
                    out.append((nil, current))
                    current = []
                    words = 0
                }
                current.append(piece)
                words += n
                if words >= pageWords {
                    out.append((nil, current))
                    current = []
                    words = 0
                }
            }
        }
        if !current.isEmpty {
            // A last line or two stays on the page before.
            if words < 40, let last = out.last { out[out.count - 1] = (nil, last.1 + current) } else { out.append((nil, current)) }
        }
        return out
    }

    /// A paragraph longer than a page is cut at sentence ends.
    private static func cut(_ p: RawParagraph) -> [RawParagraph] {
        let total = BookText.words(p.text)
        if total <= pageWords + 60 || p.heading > 0 { return [p] }
        var out: [RawParagraph] = []
        var piece = ""
        var words = 0
        func close() {
            if piece.isEmpty { return }
            out.append(RawParagraph(piece, heading: 0, page: out.isEmpty ? p.page : nil))
            piece = ""
            words = 0
        }
        for sentence in sentences(p.text) {
            let n = BookText.words(sentence)
            if words > 0 && words + n > pageWords { close() }
            piece += piece.isEmpty ? sentence : " " + sentence
            words += n
        }
        close()
        return out
    }

    /// Sentences, none longer than a page (text without any full stops is cut at spaces).
    private static func sentences(_ s: String) -> [String] {
        var out: [String] = []
        var current = ""
        var words = 0
        for word in s.split(separator: " ", omittingEmptySubsequences: true) {
            current += current.isEmpty ? String(word) : " " + word
            words += max(1, BookText.words(String(word)))
            let last = word.unicodeScalars.last?.value ?? 0
            let ends = last == 0x2E || last == 0x21 || last == 0x3F || last == 0x2026 || last == 0x3002 || last == 0x964
                || last == 0x201D || last == 0x22
            if (ends && words >= 8) || words >= 240 {
                out.append(current)
                current = ""
                words = 0
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}
