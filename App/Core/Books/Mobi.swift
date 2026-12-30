import Foundation

/// A Palm database: the container of MOBI, AZW, AZW3, PRC and PalmDoc books. Records are read one at a time.
final class PalmDatabase {
    let name: String
    /// Type and creator, e.g. "BOOKMOBI".
    let type: String
    let count: Int
    private let offsets: [Int]
    private let data: Data

    init(url: URL) throws {
        guard let d = try? Data(contentsOf: url, options: .mappedIfSafe), d.count >= 78 else { throw BookProblem.damaged }
        data = d
        let head = [UInt8](d.prefix(78))
        let raw = Array(head[0..<32].prefix { $0 != 0 })
        name = Encodings.windows1252(raw)
        type = String(decoding: head[60..<68], as: UTF8.self)
        let n = head.u16(76)
        count = n
        guard n > 0, 78 + 8 * n <= d.count else { throw BookProblem.damaged }
        let table = [UInt8](d[d.startIndex + 78..<d.startIndex + 78 + 8 * n])
        var places: [Int] = []
        places.reserveCapacity(n + 1)
        for i in 0..<n { places.append(table.u32(i * 8)) }
        places.append(d.count)
        for i in 0..<n where places[i] > places[i + 1] { throw BookProblem.damaged }
        offsets = places
    }

    func record(_ i: Int) throws -> [UInt8] {
        guard i >= 0, i < count, offsets[i + 1] <= data.count else { throw BookProblem.damaged }
        let start = data.startIndex
        return [UInt8](data[(start + offsets[i])..<(start + offsets[i + 1])])
    }
}

/// PalmDoc's packing, the usual one of MOBI text.
enum PalmDoc {
    static func unpack(_ b: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(8192)
        var i = 0
        while i < b.count {
            let c = Int(b[i])
            i += 1
            if c == 0 || (c >= 9 && c <= 0x7F) {
                out.append(UInt8(c))
            } else if c <= 8 {
                // That many bytes follow as they are.
                let end = min(b.count, i + c)
                out.append(contentsOf: b[i..<end])
                i = end
            } else if c >= 0xC0 {
                // A space and a letter packed into one byte.
                out.append(0x20)
                out.append(UInt8(c ^ 0x80))
            } else if i < b.count {
                // Repeat 3 to 10 bytes that stood up to 2,047 bytes back. Byte by byte: the two may overlap.
                let pair = c << 8 | Int(b[i])
                i += 1
                let distance = (pair >> 3) & 0x7FF
                let length = (pair & 7) + 3
                if distance >= 1 && distance <= out.count {
                    for _ in 0..<length { out.append(out[out.count - distance]) }
                }
            }
        }
        return out
    }
}

/// HUFF/CDIC, the "high compression" of older Mobipocket and Kindle books: a Huffman code whose symbols stand for
/// phrases from a dictionary, where a phrase may itself be coded.
final class HuffCdic {
    private var quickLength = [Int](repeating: 0, count: 256)
    private var quickFinal = [Bool](repeating: false, count: 256)
    private var quickMax = [UInt64](repeating: 0, count: 256)
    private var minCode = [UInt64](repeating: 0, count: 33)
    private var maxCode = [UInt64](repeating: 0, count: 33)
    private var phrases: [[UInt8]] = []
    private var plain: [Bool] = []
    private var expanding: Set<Int> = []

    init(huff: [UInt8], dictionaries: [[UInt8]]) throws {
        guard huff.count >= 24, huff.starts("HUFF"), huff.u32(4) == 0x18 else { throw BookProblem.damaged }
        let quick = huff.u32(8)
        let ranges = huff.u32(12)
        guard huff.has(quick, 1024), huff.has(ranges, 256) else { throw BookProblem.damaged }
        for i in 0..<256 {
            let entry = UInt64(huff.u32(quick + 4 * i))
            let length = Int(entry & 0x1F)
            quickLength[i] = length
            quickFinal[i] = entry & 0x80 != 0
            quickMax[i] = (((entry >> 8) + 1) << UInt64(32 - length)) &- 1
        }
        for length in 1...32 {
            let at = ranges + 8 * (length - 1)
            let shift = UInt64(32 - length)
            minCode[length] = UInt64(huff.u32(at)) << shift
            maxCode[length] = ((UInt64(huff.u32(at + 4)) + 1) << shift) &- 1
        }
        for d in dictionaries { try load(d) }
    }

    private func load(_ d: [UInt8]) throws {
        guard d.count >= 16, d.starts("CDIC"), d.u32(4) == 0x10 else { throw BookProblem.damaged }
        let total = d.u32(8)
        let bits = d.u32(12)
        guard bits <= 16, total <= 1 << 20, total >= phrases.count else { throw BookProblem.damaged }
        let n = min(1 << bits, total - phrases.count)
        guard 16 + 2 * n <= d.count else { throw BookProblem.damaged }
        for i in 0..<n {
            let at = 16 + d.u16(16 + 2 * i)
            guard d.has(at, 2) else { throw BookProblem.damaged }
            let word = d.u16(at)
            let length = word & 0x7FFF
            guard d.has(at + 2, length) else { throw BookProblem.damaged }
            phrases.append(d.slice(at + 2, length))
            plain.append(word & 0x8000 != 0)
        }
    }

    func unpack(_ b: [UInt8], depth: Int = 0) throws -> [UInt8] {
        guard depth <= 32 else { throw BookProblem.damaged }
        var out: [UInt8] = []
        out.reserveCapacity(b.count * 3)
        var left = b.count * 8
        var position = 0
        var window = HuffCdic.window(b, position)
        var unread = 32
        while true {
            if unread <= 0 {
                position += 4
                window = HuffCdic.window(b, position)
                unread += 32
            }
            let code = (window >> UInt64(unread)) & 0xFFFF_FFFF
            let first = Int(code >> 24)
            var length = quickLength[first]
            var top = quickMax[first]
            if !quickFinal[first] {
                while length <= 32 && code < minCode[length] { length += 1 }
                guard length <= 32 else { throw BookProblem.damaged }
                top = maxCode[length]
            }
            guard length > 0 else { throw BookProblem.damaged }
            unread -= length
            left -= length
            // What remains is padding up to the byte boundary.
            if left < 0 { break }
            guard top >= code else { throw BookProblem.damaged }
            let number = Int((top - code) >> UInt64(32 - length))
            guard number < phrases.count else { throw BookProblem.damaged }
            out.append(contentsOf: try phrase(number, depth))
            guard out.count <= 1 << 20 else { throw BookProblem.damaged }
        }
        return out
    }

    private func phrase(_ n: Int, _ depth: Int) throws -> [UInt8] {
        if !plain[n] {
            // A phrase that needs itself to be decoded would loop for ever; real files never do that.
            guard expanding.insert(n).inserted else { throw BookProblem.damaged }
            phrases[n] = try unpack(phrases[n], depth: depth + 1)
            plain[n] = true
            expanding.remove(n)
        }
        return phrases[n]
    }

    private static func window(_ b: [UInt8], _ at: Int) -> UInt64 {
        var v: UInt64 = 0
        for i in at..<(at + 8) { v = v << 8 | (i < b.count ? UInt64(b[i]) : 0) }
        return v
    }
}

/// Kindle and Mobipocket books (`BOOKMOBI`) and the older PalmDoc text books (`TEXtREAd`).
enum Mobi {
    private static let none = 0xFFFF_FFFF
    private static let maxText = 64 << 20
    /// A Print Replica carries its whole PDF in the text records.
    private static let maxReplica = 600 << 20

    static func read(url: URL, name: String) throws -> RawBook {
        let db = try PalmDatabase(url: url)
        let head = try db.record(0)
        guard head.count >= 16 else { throw BookProblem.damaged }
        if db.type != "BOOKMOBI" {
            guard db.type == "TEXtREAd" else {
                throw BookProblem.unsupported("This kind of Palm book can't be read here. The same book as EPUB or PDF works.")
            }
            let raw = try text(db, head, flags: 0)
            var b = PlainText.book(Encodings.decode(raw), format: .palm)
            if b.title == nil { b.title = BookText.oneLine(db.name.replacingOccurrences(of: "_", with: " ")).nilIfEmpty }
            return b
        }
        // Any encryption on a Kindle book is the store's copy protection.
        if head.u16(12) != 0 { throw BookProblem.locked }
        // A file for old and new Kindles holds the book twice; the newer half, after a BOUNDARY record, is the better.
        if let second = boundary(db, head), let newHead = try? db.record(second), newHead.hasASCII(16, "MOBI"),
           let b = try? mobi(db, newHead, base: second, first: head) {
            return b
        }
        return try mobi(db, head, base: 0, first: head)
    }

    /// The record where the KF8 half of a combined file starts.
    private static func boundary(_ db: PalmDatabase, _ head: [UInt8]) -> Int? {
        guard head.u32(36) != 8 else { return nil }
        let entries = exth(head)
        guard let v = entries[121]?.first, v.count == 4 else { return nil }
        let at = v.u32(0)
        guard at != none, at > 0, at < db.count, let mark = try? db.record(at - 1), mark.starts("BOUNDARY") else { return nil }
        return at
    }

    private static func mobi(_ db: PalmDatabase, _ head: [UInt8], base: Int, first: [UInt8]) throws -> RawBook {
        let hasHeader = head.count >= 24 && head.hasASCII(16, "MOBI")
        let headerLength = hasHeader ? head.u32(20) : 0
        func field(_ at: Int) -> Int? { hasHeader && head.has(at, 4) ? head.u32(at) : nil }
        let encoding: String.Encoding = field(28) == 65001 ? .utf8 : Encodings.codePage(field(28) ?? 1252)
        // Newer books append bookkeeping bytes to every text record; these flags say which kinds.
        let flags = headerLength >= 228 && head.count >= 244 ? head.u16(242) : 0

        let entries = exth(head)
        func words(_ key: Int) -> [String] {
            (entries[key] ?? []).map { BookText.oneLine(decode($0, encoding)) }.filter { !$0.isEmpty }
        }
        var full: String?
        if let at = field(84), let length = field(88), length > 0, head.has(at, length) {
            full = BookText.oneLine(decode(head.slice(at, length), encoding)).nilIfEmpty
        }
        var book = RawBook(title: words(503).first ?? full, author: words(100).joined(separator: ", ").nilIfEmpty, format: .mobi,
                           language: words(524).first)

        // Amazon's Print Replica (AZW4) is a PDF in Kindle clothes.
        if db.count > base + 1, let start = try? db.record(base + 1), start.starts("%MOP") {
            let raw = try text(db, head, flags: flags, base: base, limit: maxReplica)
            guard let from = raw.find("%PDF-") else { throw BookProblem.damaged }
            let end = raw.findLast("%%EOF").map { $0 + 5 } ?? raw.count
            guard end > from else { throw BookProblem.damaged }
            book.pdf = Data(raw[from..<end])
            return book
        }

        var raw = try text(db, head, flags: flags, base: base)
        let newer = field(36) == 8
        if newer { raw = withoutStylesheets(db, head, raw, base: base) }
        let utf8 = encoding == .utf8 ? raw : Array(decode(raw, encoding).utf8)
        book.sections = Chapters.tidy(sections(utf8), tinyBelow: Chapters.tiny)
        // In a combined file the pictures belong to the first half, and are numbered from there.
        let pictures = firstPicture(db, base > 0 ? first : head)
        book.cover = cover(db, entries, pictures) ?? cover(db, exth(first), pictures)
        let count = book.sections.reduce(0) { $0 + $1.paragraphs.reduce(0) { $0 + BookText.words($1.text) } }
        if count < 400, let start = pictures {
            let pages = allPictures(db, from: start)
            if pages.count >= 3 && count < pages.count * 25 {
                book.pictures = pages.map { .bytes($0) }
                book.sections = []
            }
        }
        if book.sections.isEmpty && book.pictures.isEmpty { throw BookProblem.empty }
        return book
    }

    private static func decode(_ b: [UInt8], _ e: String.Encoding) -> String {
        if e == .utf8 { return String(decoding: b, as: UTF8.self) }
        return String(bytes: b, encoding: e) ?? Encodings.windows1252(b)
    }

    /// The book's text, unpacked record by record.
    private static func text(_ db: PalmDatabase, _ head: [UInt8], flags: Int, base: Int = 0, limit: Int = maxText) throws -> [UInt8] {
        let packing = head.u16(0)
        let length = head.u32(4)
        let records = head.u16(8)
        let size = head.u16(10)
        guard base + records < db.count, records > 0 else { throw BookProblem.damaged }
        let old = BookProblem.unsupported("This Kindle book is packed in an older way that this app can't read. The same book as EPUB works.")
        var huff: HuffCdic?
        if packing == 17480 {
            let first = head.u32(112)
            let n = head.u32(116)
            guard head.count >= 120, first != none, n >= 2, base + first + n <= db.count else { throw old }
            do {
                huff = try HuffCdic(huff: try db.record(base + first), dictionaries: try (1..<n).map { try db.record(base + first + $0) })
            } catch { throw old }
        }
        var out: [UInt8] = []
        out.reserveCapacity(min(length, limit))
        for i in 1...records {
            let record = try db.record(base + i)
            let packed = Array(record.prefix(record.count - trailing(record, flags)))
            switch packing {
            case 1:
                out += packed
            case 2:
                out += PalmDoc.unpack(packed)
            case 17480:
                guard let huff else { throw old }
                let piece: [UInt8]
                do { piece = try huff.unpack(packed) } catch { throw old }
                // Every record but the last holds one full block of text; anything else is refused rather than shown
                // as scrambled text.
                if i < records && size > 0 && piece.count != size { throw old }
                out += piece
            default:
                throw old
            }
            guard out.count <= limit else { throw BookProblem.tooLarge }
        }
        if length > 0 && length < out.count { out.removeSubrange(length...) }
        return out
    }

    /// How many bytes at the end of a text record are not text. For each flag above the lowest there is one entry
    /// whose last bytes give its size (seven bits per byte); the lowest flag adds the bytes of a letter cut in two by
    /// the record's end, counted in the low two bits of the last byte.
    private static func trailing(_ r: [UInt8], _ flags: Int) -> Int {
        var sum = 0
        var f = flags >> 1
        while f != 0 {
            if f & 1 != 0 {
                let end = r.count - sum
                var size = 0
                for i in max(0, end - 4)..<max(0, end) {
                    let b = Int(r[i])
                    if b & 0x80 != 0 { size = 0 }
                    size = size << 7 | (b & 0x7F)
                }
                // A size that does not fit means the flags lied; the record is then read as it is.
                if size <= 0 || size > end { return 0 }
                sum += size
            }
            f >>= 1
        }
        if flags & 1 != 0 {
            let end = r.count - sum
            if end <= 0 { return 0 }
            let size = Int(r[end - 1] & 3) + 1
            if size > end { return 0 }
            sum += size
        }
        return sum
    }

    /// In a KF8 book the stylesheets stand right after the markup, in the same text. The FDST record lists where each
    /// such part starts and ends; only the first is the book.
    private static func withoutStylesheets(_ db: PalmDatabase, _ head: [UInt8], _ text: [UInt8], base: Int) -> [UInt8] {
        guard head.count >= 196 else { return text }
        let at = head.u32(192)
        guard at != none, base + at < db.count, let r = try? db.record(base + at), r.starts("FDST"), r.count >= 20 else { return text }
        let table = r.u32(4)
        guard r.u32(8) >= 1, r.has(table, 8) else { return text }
        let start = r.u32(table)
        let end = r.u32(table + 4)
        guard start == 0, end >= 1, end < text.count else { return text }
        return Array(text[..<end])
    }

    /// The EXTH block: numbered entries of metadata, as raw bytes.
    private static func exth(_ head: [UInt8]) -> [Int: [[UInt8]]] {
        var found: [Int: [[UInt8]]] = [:]
        guard head.hasASCII(16, "MOBI"), head.u32(128) & 0x40 != 0 else { return found }
        let start = 16 + head.u32(20)
        guard head.has(start, 12), head.hasASCII(start, "EXTH") else { return found }
        let n = head.u32(start + 8)
        var at = start + 12
        var read = 0
        while read < n, head.has(at, 8) {
            let type = head.u32(at)
            let length = head.u32(at + 4)
            guard length >= 8, head.has(at, length) else { break }
            found[type, default: []].append(head.slice(at + 8, length - 8))
            at += length
            read += 1
        }
        return found
    }

    // MARK: Pictures

    private static func firstPicture(_ db: PalmDatabase, _ head: [UInt8]) -> Int? {
        guard head.count >= 112 else { return nil }
        let at = head.u32(108)
        guard at != none, at > 0, at < db.count else { return nil }
        return at
    }

    private static func cover(_ db: PalmDatabase, _ entries: [Int: [[UInt8]]], _ first: Int?) -> Data? {
        guard let first, let v = entries[201]?.first ?? entries[202]?.first, v.count == 4 else { return nil }
        let at = v.u32(0)
        guard at != none, let r = try? db.record(first + at), Files.isPicture(r) else { return nil }
        return Data(r)
    }

    private static func allPictures(_ db: PalmDatabase, from: Int) -> [Data] {
        var out: [Data] = []
        for i in from..<db.count {
            guard let r = try? db.record(i) else { break }
            if r.starts("BOUNDARY") { break }
            if r.count > 8_000 && Files.isPicture(r) { out.append(Data(r)) }
        }
        return out
    }

    // MARK: Chapters

    /// MOBI marks page breaks with its own tag, and a KF8 text is a run of complete XHTML files one after another.
    /// Each piece is read on its own, so the memory needed follows the longest chapter.
    private static func sections(_ b: [UInt8]) -> [RawSection] {
        var cuts: [Int] = [0]
        var i = 0
        while i < b.count {
            if b[i] == 0x3C, i + 1 < b.count {
                let c = b[i + 1] | 0x20
                if c == 0x6D, startsNoCase(b, i, "<mbp:pagebreak") {
                    cuts.append(i)
                } else if c == 0x68, startsNoCase(b, i, "<html"), i + 5 < b.count, b[i + 5] == 0x3E || b[i + 5] <= 0x20, i > 0 {
                    cuts.append(i)
                }
            }
            i += 1
        }
        cuts.append(b.count)
        var out: [RawSection] = []
        var all: [RawParagraph] = []
        for k in 0..<(cuts.count - 1) where cuts[k + 1] > cuts[k] {
            let page = HTMLText.read(utf8: Array(b[cuts[k]..<cuts[k + 1]]))
            if page.paragraphs.isEmpty { continue }
            all += page.paragraphs
            let heading = page.paragraphs.first { $0.heading > 0 && $0.heading <= 3 }?.text
            out.append(RawSection(title: heading ?? openingLine(page.paragraphs), paragraphs: page.paragraphs))
        }
        let real = out.filter { $0.paragraphs.reduce(0) { $0 + $1.text.count } >= Chapters.tiny }.count
        // No page breaks to go by: fall back to the headings, as for a web page.
        return real >= 2 ? out : Chapters.sections(all)
    }

    private static func startsNoCase(_ b: [UInt8], _ at: Int, _ text: String) -> Bool {
        let t = Array(text.utf8)
        guard b.has(at, t.count) else { return false }
        for k in 0..<t.count {
            let c = b[at + k]
            let low = c >= 0x41 && c <= 0x5A ? c | 0x20 : c
            if low != t[k] { return false }
        }
        return true
    }

    /// Older Kindle books mark a chapter title only by centring it, not with a heading tag. A short first paragraph
    /// on a new page, followed by a good deal more text, is taken to be that title.
    private static func openingLine(_ p: [RawParagraph]) -> String {
        guard let first = p.first else { return "" }
        let line = BookText.oneLine(first.text)
        let total = p.reduce(0) { $0 + $1.text.count }
        return line.count <= 120 && total > line.count * 4 ? line : ""
    }
}
