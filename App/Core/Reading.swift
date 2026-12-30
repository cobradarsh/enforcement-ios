import Foundation

/// A stretch of pages that goes to Claude in one request.
struct PartRange: Codable, Equatable {
    var from: Int
    var to: Int
    var tokens: Int
}

/// Cutting a book into parts, laying its pages out for Claude, and checking what comes back against the text.
enum Reading {
    /// About 80 pages: small enough that every page gets attention, large enough to follow an argument.
    static let partTokens = 36_000

    static func parts(pages: [BookPage], sections: [BookSection], target: Int = partTokens) -> [PartRange] {
        guard !pages.isEmpty else { return [] }
        let sizes = pages.map { BookText.tokens($0.text) + 12 + ($0.picture ? 1_600 : 0) }
        let total = sizes.reduce(0, +)
        if total <= target * 3 / 2 { return [PartRange(from: 1, to: pages.count, tokens: total)] }
        let starts = Set(sections.map { $0.first })
        var out: [PartRange] = []
        var from = 1, sum = 0
        for n in 1...pages.count {
            // A chapter that starts here is a good place to cut, once there is enough before it.
            let full = sum >= target * 5 / 4 || sum + sizes[n - 1] > target * 3 / 2
            if n > from, (starts.contains(n) && sum >= target * 7 / 10) || full {
                out.append(PartRange(from: from, to: n - 1, tokens: sum))
                from = n
                sum = 0
            }
            sum += sizes[n - 1]
        }
        // A short tail goes with the part before it.
        if let last = out.last, sum < target / 4 {
            out[out.count - 1] = PartRange(from: last.from, to: pages.count, tokens: last.tokens + sum)
        } else {
            out.append(PartRange(from: from, to: pages.count, tokens: sum))
        }
        return out
    }

    /// Pages as Claude reads them, each with its number.
    static func layout(_ pages: [BookPage], from: Int, to: Int) -> String {
        guard from >= 1, from <= to else { return "" }
        var out = ""
        for n in from...min(to, pages.count) {
            out += "<page n=\"\(n)\">\n" + pages[n - 1].text + "\n</page>\n"
        }
        return out
    }

    static func chapters(_ sections: [BookSection], pages: Int) -> String {
        sections.enumerated().map { i, s in
            let end = i + 1 < sections.count ? max(s.first, sections[i + 1].first - 1) : pages
            return "pages \(s.first)-\(end): \(s.title)"
        }.joined(separator: "\n")
    }

    // MARK: Quotes

    /// Letters and digits only, in lower case, so that line ends, hyphens and curly quotes don't matter.
    static func plain(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.lowercased().decomposedStringWithCompatibilityMapping.unicodeScalars where CharacterSet.alphanumerics.contains(u) {
            out.append(u)
        }
        return String(out)
    }

    /// Where a quote stands: the page given, its neighbours, then the whole stretch. nil when it is not in the text.
    static func find(_ quote: String, near page: Int?, in plainPages: [Int: String]) -> Int? {
        let pieces = quote.replacingOccurrences(of: "…", with: "...").components(separatedBy: "...")
            .map(plain).filter { $0.count >= 8 }
        guard let longest = pieces.max(by: { $0.count < $1.count }) else { return nil }
        func has(_ n: Int) -> Bool {
            guard let own = plainPages[n] else { return false }
            let both = own + (plainPages[n + 1] ?? "")
            // It has to begin on this page; it may run over to the next.
            guard let r = both.range(of: longest), r.lowerBound < own.endIndex || own.count > both.distance(from: both.startIndex, to: r.lowerBound) else { return false }
            return pieces.allSatisfy { both.contains($0) || (plainPages[n - 1] ?? "").contains($0) }
        }
        if let page {
            for n in [page, page - 1, page + 1, page - 2, page + 2] where has(n) { return n }
        }
        return plainPages.keys.sorted().first(where: has)
    }

    // MARK: Search in the book

    static func stems(_ s: String) -> [String] {
        let stop: Set<String> = ["the", "a", "an", "of", "to", "and", "in", "is", "it", "for", "on", "with", "as", "at", "by", "be",
                                 "or", "that", "this", "what", "how", "when", "why", "does", "do", "did", "are", "was", "from", "i",
                                 "my", "me", "you", "your", "about", "say", "says", "book", "author"]
        return s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 1 && !stop.contains($0) }
            .map { w in
                for end in ["ings", "ing", "edly", "ed", "ies", "es", "ly", "s"] where w.count - end.count >= 4 && w.hasSuffix(end) {
                    return String(w.dropLast(end.count))
                }
                return w
            }
    }

    struct Found: Equatable { var page: Int; var snippet: String; var score: Double }

    /// The pages that say most about the words asked for (BM25), best first, each with the passage around them.
    static func search(_ query: String, pages: [BookPage], limit: Int = 8) -> [Found] {
        let words = Array(Set(stems(query)))
        guard !words.isEmpty, !pages.isEmpty else { return [] }
        let texts = pages.map { $0.text.lowercased() }
        let mean = max(1, Double(texts.reduce(0) { $0 + $1.utf8.count }) / Double(texts.count))
        var counts = [[Int]](repeating: [Int](repeating: 0, count: words.count), count: texts.count)
        var seen = [Int](repeating: 0, count: words.count)
        for (p, t) in texts.enumerated() {
            for (w, word) in words.enumerated() {
                var c = 0
                var from = t.startIndex
                while c < 30, let r = t.range(of: word, range: from..<t.endIndex) {
                    c += 1
                    from = r.upperBound
                }
                counts[p][w] = c
                if c > 0 { seen[w] += 1 }
            }
        }
        var found: [Found] = []
        let n = Double(texts.count)
        for p in texts.indices {
            var score = 0.0
            let size = Double(texts[p].utf8.count) / mean
            for w in words.indices where counts[p][w] > 0 {
                let c = Double(counts[p][w])
                let rare = log(1 + (n - Double(seen[w]) + 0.5) / (Double(seen[w]) + 0.5))
                score += rare * c * 2.2 / (c + 1.2 * (0.25 + 0.75 * size))
            }
            if score > 0 { found.append(Found(page: p + 1, snippet: "", score: score)) }
        }
        found.sort { $0.score > $1.score }
        return found.prefix(limit).map { f in
            Found(page: f.page, snippet: snippet(pages[f.page - 1].text, words: words), score: f.score)
        }
    }

    static func snippet(_ text: String, words: [String], length: Int = 420) -> String {
        let low = text.lowercased()
        let first = words.compactMap { low.range(of: $0)?.lowerBound }.min()
        guard let at = first else { return String(text.prefix(length)) }
        let offset = low.distance(from: low.startIndex, to: at)
        let start = text.index(text.startIndex, offsetBy: max(0, min(offset, text.count) - 120))
        let piece = String(text[start...].prefix(length)).replacingOccurrences(of: "\n\n", with: " ")
        return (start > text.startIndex ? "…" : "") + piece + "…"
    }
}
