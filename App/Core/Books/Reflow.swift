import Foundation

/// Paragraphs out of the lines of a printed page, for PDFs and for pages read with text recognition.
enum Reflow {
    /// Takes out what is printed on every page: running titles, page numbers.
    static func withoutRunningLines(_ pages: [[String]]) -> [[String]] {
        var tops: [[String]] = []
        var ends: [[String]] = []
        for lines in pages {
            let filled = lines.filter { !$0.trimmed.isEmpty }
            tops.append(filled.prefix(2).map(key))
            ends.append(filled.suffix(2).map(key))
        }
        func runs(_ k: String, _ p: Int, _ all: [[String]]) -> Bool {
            if k.isEmpty { return false }
            var hits = 0
            for q in max(0, p - 5)...min(all.count - 1, p + 5) where q != p && all[q].contains(k) { hits += 1 }
            return hits >= 2
        }
        var out: [[String]] = []
        for (p, lines) in pages.enumerated() {
            var kept = lines
            var seen = 0
            var i = 0
            while i < kept.count && seen < 2 {
                if kept[i].trimmed.isEmpty { i += 1; continue }
                if isPageNumber(kept[i]) || runs(key(kept[i]), p, tops) { kept.remove(at: i) } else { i += 1 }
                seen += 1
            }
            seen = 0
            i = kept.count - 1
            while i >= 0 && seen < 2 {
                if kept[i].trimmed.isEmpty { i -= 1; continue }
                if isPageNumber(kept[i]) || runs(key(kept[i]), p, ends) { kept.remove(at: i) }
                i -= 1
                seen += 1
            }
            out.append(kept)
        }
        return out
    }

    /// A line without its digits: "12 THE PRINCE" and "14 THE PRINCE" are the same running title.
    private static func key(_ line: String) -> String {
        let bare = line.lowercased().filter { !$0.isNumber && !$0.isWhitespace && $0 != "|" && $0 != "-" && $0 != "–" && $0 != "—" }
        return bare.count >= 3 && bare.count <= 90 ? bare : ""
    }

    /// "57", "- 57 -", "[57]", "xii", "Page 57 of 300".
    static func isPageNumber(_ line: String) -> Bool {
        var t = line.lowercased().trimmed
        if t.isEmpty || t.count > 18 { return false }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "[](){}|-–—~.• "))
        if t.isEmpty { return false }
        if t.hasPrefix("page ") { t = String(t.dropFirst(5)) }
        let parts = t.split(whereSeparator: { $0 == " " || $0 == "/" })
        if parts.count == 3 && parts[1] == "of" { return parts[0].allSatisfy(\.isNumber) && parts[2].allSatisfy(\.isNumber) }
        if parts.count == 2 && line.contains("/") { return parts[0].allSatisfy(\.isNumber) && parts[1].allSatisfy(\.isNumber) }
        guard parts.count == 1 else { return false }
        if parts[0].allSatisfy(\.isNumber) { return parts[0].count <= 4 }
        // Roman numbers, but not the pronoun "I" or a word like "mix".
        return parts[0].count >= 2 && parts[0].count <= 7 && parts[0].allSatisfy { "ivxl".contains($0) }
    }

    /// A text layer that can't be trusted: private-use letters, hardly any letters, words without spaces.
    static func looksBroken(_ text: String) -> Bool {
        var letters = 0
        var strange = 0
        var total = 0
        var spaces = 0
        var vowels = 0
        var latin = 0
        for u in text.unicodeScalars {
            let v = u.value
            if v == 32 || v == 10 || v == 13 || v == 9 { spaces += 1; continue }
            total += 1
            if v == 0xFFFD || (v >= 0xE000 && v <= 0xF8FF) || v < 32 || (v >= 127 && v < 160) { strange += 1; continue }
            if u.properties.isAlphabetic {
                letters += 1
                if v < 0x250 {
                    latin += 1
                    let low = v | 0x20
                    if low == 97 || low == 101 || low == 105 || low == 111 || low == 117 || low == 121 || v >= 0xC0 { vowels += 1 }
                }
            }
        }
        if total < 20 { return false }
        if strange * 20 > total { return true }
        // Tables of figures have few letters too, so only a real lack of letters and digits counts.
        if letters * 5 < total * 2 && !mostlyFigures(text) { return true }
        if latin > 200 && latin * 10 > letters * 9 {
            // Wrongly mapped fonts give letters in no order at all: hardly any vowels, or no spaces.
            if vowels * 100 < latin * 18 { return true }
            if spaces * 25 < total { return true }
        }
        return false
    }

    private static func mostlyFigures(_ text: String) -> Bool {
        var digits = 0
        var total = 0
        for c in text.utf8 where c > 32 {
            total += 1
            if (c >= 48 && c <= 57) || c == 44 || c == 46 || c == 37 || c == 45 || c == 36 { digits += 1 }
        }
        return digits * 2 > total
    }

    // MARK: Lines without places (the text layer of a PDF)

    static func paragraphs(lines: [String]) -> [RawParagraph] {
        let clean = lines.map { BookText.clean($0).replacingOccurrences(of: "\n", with: " ") }
        let widths = clean.filter { !$0.isEmpty }.map { $0.count }.sorted()
        guard !widths.isEmpty else { return [] }
        let full = widths[min(widths.count - 1, widths.count * 4 / 5)]
        var out: [RawParagraph] = []
        var current = ""
        var count = 0
        var last = ""
        func end() {
            if !current.isEmpty { out.append(finished(current, lines: count, full: full)) }
            current = ""
            count = 0
        }
        for line in clean {
            if line.isEmpty {
                end()
                continue
            }
            if !current.isEmpty && breaks(last, line, full) { end() }
            current = current.isEmpty ? line : joined(current, line)
            count += 1
            last = line
        }
        end()
        return out
    }

    private static func breaks(_ last: String, _ next: String, _ full: Int) -> Bool {
        if PlainText.startsItem(next) || PlainText.isKeywordHeading(next) { return true }
        if PlainText.isKeywordHeading(last) || (PlainText.isCapsHeading(last) && !PlainText.isCapsHeading(next)) { return true }
        if PlainText.isCapsHeading(next) && !PlainText.isCapsHeading(last) && next.count >= 5 && endsSentence(last) { return true }
        // Lines are only a guide on pages with real text lines.
        if full < 30 { return endsSentence(last) }
        let n = last.count
        if n * 100 < full * 78 && endsSentence(last) { return true }
        return n * 100 < full * 45 && !(next.first?.isLowercase ?? false)
    }

    private static func finished(_ s: String, lines: Int, full: Int) -> RawParagraph {
        if lines <= 2 && s.count <= 90 && !endsSentence(s) {
            if PlainText.isKeywordHeading(s) { return RawParagraph(s, heading: 1) }
            if PlainText.isCapsHeading(s) { return RawParagraph(s, heading: 2) }
        }
        return RawParagraph(s)
    }

    static func endsSentence(_ s: String) -> Bool {
        var t = Substring(s)
        while let c = t.last, "\"”’')]»".contains(c) { t = t.dropLast() }
        guard let c = t.last else { return false }
        return ".!?…:;।。！？".contains(c)
    }

    private static let keepHyphen: Set<String> = [
        "self", "well", "ex", "non", "co", "anti", "cross", "high", "low", "long", "short", "half", "all", "pre", "post", "semi", "so",
    ]

    /// Two lines of one paragraph: a word cut at the line's end is made whole again.
    static func joined(_ a: String, _ b: String) -> String {
        guard let last = a.unicodeScalars.last, let first = b.unicodeScalars.first else { return a + b }
        let hyphen = last.value == 0x2D || last.value == 0x2010 || last.value == 0xAD
        if hyphen {
            let stem = a.dropLast()
            if let before = stem.last, before.isLetter, first.properties.isLowercase {
                let word = String(stem.reversed().prefix { $0.isLetter }.reversed()).lowercased()
                return keepHyphen.contains(word) ? a + b : String(stem) + b
            }
            return a + b
        }
        // Chinese and Japanese lines run on without a space.
        if last.value >= 0x3000 && last.value < 0xA000 && first.value >= 0x3000 && first.value < 0xA000 { return a + b }
        return a + " " + b
    }

    // MARK: Lines with places (text recognition)

    /// One recognised line. Places run from 0 to 1 across the page, from its top left corner.
    struct Line {
        var text: String
        var x: Double
        var y: Double
        var w: Double
        var h: Double
        var sure: Double

        init(text: String, x: Double, y: Double, w: Double, h: Double, sure: Double = 1) {
            self.text = text
            self.x = x
            self.y = y
            self.w = w
            self.h = h
            self.sure = sure
        }

        var right: Double { x + w }
        var middle: Double { y + h / 2 }
    }

    static func paragraphs(scan: [Line]) -> [RawParagraph] {
        var lines = scan.filter { !$0.text.trimmed.isEmpty && $0.w > 0 && $0.h > 0 }
        guard !lines.isEmpty else { return [] }
        lines = withoutNumber(lines)
        var out: [RawParagraph] = []
        let height = median(lines.map { $0.h })
        for column in columns(lines) {
            let made = column1(rows(column), height)
            guard let first = made.first else { continue }
            // A sentence that runs from the foot of one column to the head of the next is one paragraph.
            if let last = out.last, last.heading == 0, first.heading == 0, !endsSentence(last.text), first.text.first?.isLowercase ?? false {
                out[out.count - 1].text = joined(last.text, first.text)
                out += made.dropFirst()
            } else {
                out += made
            }
        }
        return out
    }

    private static func median(_ v: [Double]) -> Double {
        if v.isEmpty { return 0 }
        let s = v.sorted()
        return s[s.count / 2]
    }

    private static func withoutNumber(_ lines: [Line]) -> [Line] {
        guard lines.count > 2 else { return lines }
        var kept = lines
        if let top = kept.indices.min(by: { kept[$0].y < kept[$1].y }), kept[top].y < 0.12, isPageNumber(kept[top].text) { kept.remove(at: top) }
        if let low = kept.indices.max(by: { kept[$0].y < kept[$1].y }), kept[low].y > 0.85, isPageNumber(kept[low].text) { kept.remove(at: low) }
        return kept
    }

    /// The page as runs of lines in reading order: one run for a plain page, left then right for two columns, with
    /// lines across both (titles) in between.
    private static func columns(_ lines: [Line]) -> [[Line]] {
        let byTop = lines.sorted { $0.middle < $1.middle }
        guard lines.count >= 12 else { return [byTop] }
        var best: (x: Double, crossing: Int)?
        var step = 34
        while step <= 66 {
            let g = Double(step) / 100
            var crossing = 0
            var left = 0
            var right = 0
            for l in lines {
                if l.right <= g + 0.012 { left += 1 } else if l.x >= g - 0.012 { right += 1 } else { crossing += 1 }
            }
            let enough = left * 5 >= lines.count && right * 5 >= lines.count
            if enough && crossing * 8 <= lines.count {
                if let b = best {
                    let nearer = abs(g - 0.5) < abs(b.x - 0.5)
                    if crossing < b.crossing || (crossing == b.crossing && nearer) { best = (g, crossing) }
                } else {
                    best = (g, crossing)
                }
            }
            step += 1
        }
        guard let gutter = best?.x else { return [byTop] }
        var out: [[Line]] = []
        var left: [Line] = []
        var right: [Line] = []
        func flush() {
            if !left.isEmpty { out.append(left) }
            if !right.isEmpty { out.append(right) }
            left = []
            right = []
        }
        for l in byTop {
            if l.right <= gutter + 0.012 {
                left.append(l)
            } else if l.x >= gutter - 0.012 {
                right.append(l)
            } else {
                flush()
                if var last = out.last, last.count == 1, last[0].x < gutter, last[0].right > gutter {
                    last.append(l)
                    out[out.count - 1] = last
                } else {
                    out.append([l])
                }
            }
        }
        flush()
        return out
    }

    /// Pieces of one printed line are put together again.
    private static func rows(_ lines: [Line]) -> [Line] {
        var out: [Line] = []
        for l in lines {
            if let last = out.last {
                let overlap = min(last.y + last.h, l.y + l.h) - max(last.y, l.y)
                let same = overlap > 0.6 * min(last.h, l.h) && (l.x >= last.right - 0.005 || l.right <= last.x + 0.005)
                if same {
                    let first = l.x < last.x ? l : last
                    let second = l.x < last.x ? last : l
                    let x = min(l.x, last.x)
                    let y = min(l.y, last.y)
                    out[out.count - 1] = Line(text: first.text + " " + second.text, x: x, y: y, w: max(l.right, last.right) - x,
                                              h: max(last.y + last.h, l.y + l.h) - y, sure: min(l.sure, last.sure))
                    continue
                }
            }
            out.append(l)
        }
        return out
    }

    private static func column1(_ lines: [Line], _ height: Double) -> [RawParagraph] {
        guard !lines.isEmpty else { return [] }
        let lefts = lines.map { $0.x }.sorted()
        let rights = lines.map { $0.right }.sorted()
        let left = lefts[lefts.count / 5]
        let right = rights[min(rights.count - 1, rights.count * 4 / 5)]
        let width = max(0.05, right - left)
        var steps: [Double] = []
        for i in lines.indices.dropFirst() {
            let d = lines[i].middle - lines[i - 1].middle
            if d > 0 { steps.append(d) }
        }
        let step = median(steps)
        var out: [RawParagraph] = []
        var current = ""
        var big = false
        var single = 0
        func end() {
            let t = BookText.clean(current).replacingOccurrences(of: "\n", with: " ")
            current = ""
            if t.isEmpty { return }
            if big && t.count <= 140 {
                out.append(RawParagraph(t, heading: 1))
            } else if single <= 2 && PlainText.isKeywordHeading(t) {
                out.append(RawParagraph(t, heading: 1))
            } else {
                out.append(RawParagraph(t))
            }
        }
        for (i, l) in lines.enumerated() {
            let isBig = height > 0 && l.h > height * 1.35 && l.text.count <= 90
            var new = i == 0 || isBig != big || PlainText.startsItem(l.text)
            if !new {
                let p = lines[i - 1]
                let gap = l.middle - p.middle
                let indented = l.x - left > 0.018 && p.x - left < 0.012 && l.x - left < 0.15
                let short = right - p.right > width * 0.14
                if step > 0 && gap > step * 1.55 { new = true }
                if indented && (endsSentence(p.text) || short) { new = true }
                if short && endsSentence(p.text) { new = true }
                if !isBig && PlainText.isKeywordHeading(p.text) { new = true }
            }
            if new {
                end()
                big = isBig
                single = 0
                current = l.text
            } else {
                current = joined(current, l.text)
            }
            single += 1
        }
        end()
        return out
    }
}
