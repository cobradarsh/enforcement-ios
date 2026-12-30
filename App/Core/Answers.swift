import Foundation

/// From Claude's structured answers to the app's own data. Tolerant of odd fields; every quote is checked against the
/// stored text, and its page number put right when it stands on another page.
enum Answers {
    typealias Plain = [Int: String]

    /// The pages in the form quotes are compared in.
    static func plain(_ pages: [BookPage], from: Int, to: Int) -> Plain {
        var out: Plain = [:]
        guard from >= 1, from <= to else { return out }
        for n in from...min(to, pages.count) { out[n] = Reading.plain(pages[n - 1].text) }
        return out
    }

    private static func clamp(_ v: Any?, _ usual: Int = 3) -> Int { min(5, max(1, J.int(v) ?? usual)) }

    private static func quote(_ o: [String: Any], in plain: Plain, last: Int) -> (String, Int?, Bool) {
        let q = J.str(o["quote"]).trimmingCharacters(in: CharacterSet(charactersIn: "\"“”„«» \n"))
        var page = J.int(o["page"]).flatMap { $0 >= 1 && $0 <= last ? $0 : nil }
        guard !q.isEmpty else { return ("", page, false) }
        if let at = Reading.find(q, near: page, in: plain) {
            page = at
            return (q, page, true)
        }
        return (q, page, false)
    }

    static func concept(_ o: [String: Any], plain: Plain, last: Int) -> Concept? {
        let name = J.str(o["name"])
        guard !name.isEmpty else { return nil }
        let (q, page, ok) = quote(o, in: plain, last: last)
        return Concept(name: name, kind: J.str(o["kind"]), idea: J.str(o["idea"]), how: J.str(o["how"]), when: J.str(o["when"]),
                       whenNot: J.str(o["when_not"]), quote: q, page: page, weight: clamp(o["weight"]), checked: ok)
    }

    static func part(_ text: String, range: PartRange, plain: Plain) throws -> PartNotes {
        guard let o = J.object(in: text) else { throw ClaudeError.misfit }
        var out = PartNotes(from: range.from, to: range.to)
        out.chapters = J.dicts(o["chapters"]).compactMap { c in
            let title = J.str(c["title"])
            guard !title.isEmpty else { return nil }
            let from = min(max(J.int(c["from"]) ?? range.from, range.from), range.to)
            let to = min(max(J.int(c["to"]) ?? range.to, from), range.to)
            return ChapterGist(title: title, from: from, to: to, gist: J.str(c["gist"]))
        }
        out.concepts = J.dicts(o["concepts"]).compactMap { concept($0, plain: plain, last: range.to) }
        out.hits = J.dicts(o["hits"]).compactMap { h in
            let name = J.str(h["concept"])
            guard !name.isEmpty else { return nil }
            let (q, page, ok) = quote(h, in: plain, last: range.to)
            return Hit(concept: name, why: J.str(h["why"]), move: J.str(h["move"]), moment: J.str(h["moment"]), quote: q, page: page,
                       fit: clamp(h["fit"]), checked: ok)
        }
        return out
    }

    /// The parts' chapters as one map: a chapter that runs over a cut is one chapter again.
    static func chapterMap(_ parts: [PartNotes]) -> [ChapterGist] {
        var out: [ChapterGist] = []
        for c in parts.sorted(by: { $0.from < $1.from }).flatMap({ $0.chapters }) {
            if let last = out.last, Reading.plain(last.title) == Reading.plain(c.title) {
                out[out.count - 1].to = max(last.to, c.to)
                if !c.gist.isEmpty, last.gist != c.gist { out[out.count - 1].gist = last.gist + " " + c.gist }
            } else {
                out.append(c)
            }
        }
        return out
    }

    static func report(_ text: String, parts: [PartNotes], plain: Plain, pages: Int, models: String) throws -> (BookReport, title: String, author: String) {
        guard let o = J.object(in: text) else { throw ClaudeError.misfit }
        let concepts = J.dicts(o["concepts"]).compactMap { concept($0, plain: plain, last: pages) }
        let uses = J.dicts(o["uses"]).compactMap { u -> BookUse? in
            let s = J.str(u["situation"])
            return s.isEmpty ? nil : BookUse(situation: s, why: J.str(u["why"]))
        }
        guard !concepts.isEmpty else { throw ClaudeError.misfit }
        let r = BookReport(line: J.str(o["line"]), thesis: J.str(o["thesis"]), readers: J.str(o["readers"]), together: J.str(o["together"]),
                           concepts: concepts, chapters: chapterMap(parts), limits: J.strs(o["limits"]), uses: uses, made: Date(), models: models)
        return (r, J.str(o["title"]), J.str(o["author"]))
    }

    /// Books that fit better: at most three, each once, each with its author, and never the one that was read.
    static func others(_ list: Any?, besides read: String) -> [OtherBook] {
        // "The Title: a longer second line" and "The Title" are the same book.
        func key(_ s: String) -> String { Reading.plain(String(s.split(separator: ":").first ?? "")) }
        var seen: Set<String> = [key(read)]
        let all = J.dicts(list).compactMap { b -> OtherBook? in
            let title = J.str(b["title"])
            let author = J.str(b["author"])
            guard !title.isEmpty, !author.isEmpty, seen.insert(key(title)).inserted else { return nil }
            return OtherBook(title: title, author: author, why: J.str(b["why"]), start: J.str(b["start"]))
        }
        return Array(all.prefix(3))
    }

    /// The answer to the small request that asks for nothing but better books.
    static func books(in text: String, besides read: String) throws -> [OtherBook] {
        let all = others(J.object(in: text)?["other_books"], besides: read)
        guard !all.isEmpty else { throw ClaudeError.misfit }
        return all
    }

    static func plan(_ text: String, plain: Plain, pages: Int, book: String = "") throws -> Plan {
        guard let o = J.object(in: text) else { throw ClaudeError.misfit }
        let moves = J.dicts(o["moves"]).compactMap { m -> Move? in
            let name = J.str(m["name"])
            guard !name.isEmpty else { return nil }
            let (q, page, ok) = quote(m, in: plain, last: pages)
            let phase = J.str(m["phase"])
            let often = J.str(m["repeat"])
            return Move(name: name, concept: J.str(m["concept"]), why: J.str(m["why"]), steps: J.strs(m["steps"]), say: J.strs(m["say"]),
                        moment: J.str(m["moment"]), signs: J.strs(m["signs"]), notWhen: J.str(m["not_when"]), fallback: J.str(m["fallback"]),
                        phase: ["before", "during", "after"].contains(phase) ? phase : "during", timing: J.str(m["timing"]),
                        offset: J.int(m["offset_minutes"]), repeats: ["daily", "weekly"].contains(often) ? often : "once",
                        question: J.str(m["question"]), quote: q, page: page, impact: clamp(m["impact"]), checked: ok)
        }
        guard !moves.isEmpty else { throw ClaudeError.misfit }
        let avoid = J.dicts(o["avoid"]).compactMap { a -> Avoid? in
            let what = J.str(a["what"])
            return what.isEmpty ? nil : Avoid(what: what, why: J.str(a["why"]), page: J.int(a["page"]))
        }
        let cue = Cue(lines: Array(J.strs(o["cue_lines"]).prefix(7)), firstWords: J.str(o["first_words"]), ifStuck: J.str(o["if_stuck"]))
        let better = others(o["other_books"], besides: book)
        return Plan(title: J.str(o["title"]), diagnosis: J.str(o["diagnosis"]), verdict: J.str(o["verdict"]), fit: clamp(o["fit"]),
                    moves: moves, avoid: avoid, cue: cue, firstStep: J.str(o["first_step"]), missing: J.strs(o["missing"]),
                    review: J.str(o["review"]).nilIfEmpty, others: better.isEmpty ? nil : better)
    }

    static let pegs = ["tie", "Noah", "Ma", "rye", "law", "shoe", "cow", "ivy", "bee", "toes", "tot", "tin"]

    static func color(_ v: Any?, _ i: Int) -> String {
        let usual = ["#E4572E", "#F3A712", "#4C9F70", "#2E86AB", "#8E5BA6", "#D64550", "#3AA6A0", "#C77D2E", "#5B7DB1", "#B0437A"]
        return RGB(hex: J.str(v))?.hex ?? usual[i % usual.count]
    }

    static func retention(_ text: String, pages: Int, models: String) throws -> Retention {
        guard let o = J.object(in: text) else { throw ClaudeError.misfit }
        var pictures: [MemoryPicture] = []
        for p in J.dicts(o["pictures"]) {
            let word = J.str(p["keyword"])
            guard !word.isEmpty else { continue }
            let i = pictures.count
            pictures.append(MemoryPicture(number: i + 1, keyword: word, idea: J.str(p["idea"]), sound: J.str(p["sound"]), scene: J.str(p["scene"]),
                                          decode: J.str(p["decode"]), peg: J.str(p["peg"]).nilIfEmpty ?? (pegs[safe: i] ?? "\(i + 1)"),
                                          pegScene: J.str(p["peg_scene"]), place: J.str(p["place"]), placeScene: J.str(p["place_scene"]),
                                          link: J.str(p["link"]), color: color(p["color"], i),
                                          page: J.int(p["page"]).flatMap { $0 >= 1 && $0 <= pages ? $0 : nil }))
        }
        guard !pictures.isEmpty else { throw ClaudeError.misfit }
        let branches = J.dicts(o["branches"]).enumerated().compactMap { i, b -> MindBranch? in
            let w = J.str(b["word"])
            return w.isEmpty ? nil : MindBranch(word: w, color: color(b["color"], i), twigs: Array(J.strs(b["twigs"]).prefix(5)))
        }
        return Retention(crux: J.str(o["crux"]), pictures: pictures, center: J.str(o["center"]), branches: branches,
                         letters: J.str(o["letters"]), lettersMeaning: J.str(o["letters_meaning"]), made: Date(), models: models)
    }

    /// The drawing out of an answer, without anything that could run or load something. nil when there is none.
    static func svg(_ text: String) -> String? {
        guard let a = text.range(of: "<svg"), let b = text.range(of: "</svg>", options: .backwards), a.lowerBound < b.lowerBound else { return nil }
        var s = String(text[a.lowerBound..<b.upperBound])
        let out = ["<script[\\s\\S]*?</script>", "<script[^>]*/>", "<foreignObject[\\s\\S]*?</foreignObject>", "<image[^>]*>", "<iframe[\\s\\S]*?</iframe>",
                   "\\son[a-zA-Z]+\\s*=\\s*\"[^\"]*\"", "\\son[a-zA-Z]+\\s*=\\s*'[^']*'", "@import[^;]*;",
                   "(xlink:)?href\\s*=\\s*\"(?!#)[^\"]*\"", "(xlink:)?href\\s*=\\s*'(?!#)[^']*'"]
        for p in out { s = s.replacingOccurrences(of: p, with: "", options: [.regularExpression, .caseInsensitive]) }
        return s.count > 200 ? s : nil
    }

    /// Page numbers named in an answer like [p. 57] or [p. 57-59], in order, without repeats.
    static func pages(in text: String, last: Int) -> [Int] {
        guard let re = try? NSRegularExpression(pattern: "\\[pp?\\.\\s*(\\d+)[^\\]]*\\]") else { return [] }
        let ns = text as NSString
        var out: [Int] = []
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            if let n = Int(ns.substring(with: m.range(at: 1))), n >= 1, n <= last, !out.contains(n) { out.append(n) }
        }
        return out
    }
}
