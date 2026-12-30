import Foundation

/// A forgiving reader for HTML and XML that walks the bytes once and reports tags and text, without building a tree:
/// a long chapter never needs more memory than itself, and broken markup never stops it.
struct Markup {
    struct Tag {
        /// Lower case for HTML; without its namespace prefix in both ("dc:title" is "title").
        var name: String
        var attributes: [(String, String)]
        /// Closed at once ("<br/>").
        var empty: Bool

        /// An attribute by its name, with or without a namespace prefix.
        subscript(key: String) -> String? {
            for (k, v) in attributes where k == key { return v }
            for (k, v) in attributes where Markup.local(k) == key { return v }
            return nil
        }
    }

    enum Event {
        case open(Tag)
        case close(String)
        case text(String)
    }

    private let b: [UInt8]
    private let html: Bool
    /// Names are reported as written ("w:p"), for files that mix vocabularies.
    private let prefixes: Bool
    private var i = 0
    /// In HTML, the element whose content is not markup (script, style) and has to be passed over.
    private var raw: String?

    /// `bytes` must be UTF-8.
    init(_ bytes: [UInt8], html: Bool, prefixes: Bool = false) {
        b = bytes
        self.html = html
        self.prefixes = prefixes
    }

    /// Jumps over the rest of an element whose content is of no interest (a picture in base64), up to its closing tag.
    mutating func skipContent(of name: String) {
        i = b.find("</" + name, from: i) ?? b.count
    }

    static func local(_ name: String) -> String {
        guard let colon = name.lastIndex(of: ":") else { return name }
        return String(name[name.index(after: colon)...])
    }

    mutating func next() -> Event? {
        if let name = raw {
            raw = nil
            skipRaw(name)
            return .close(name)
        }
        while i < b.count {
            if b[i] != 0x3C { return .text(textRun()) }
            let declaration = i + 1 < b.count && b[i + 1] == 0x21
            if declaration && b.hasASCII(i, "<!--") {
                i = b.find("-->", from: i + 4).map { $0 + 3 } ?? b.count
                continue
            }
            if declaration && b.hasASCII(i, "<![CDATA[") {
                let end = b.find("]]>", from: i + 9)
                let piece = b.slice(i + 9, (end ?? b.count) - i - 9)
                i = end.map { $0 + 3 } ?? b.count
                if piece.isEmpty { continue }
                return .text(String(decoding: piece, as: UTF8.self))
            }
            guard i + 1 < b.count else {
                i = b.count
                return nil
            }
            let c = b[i + 1]
            if c == 0x21 || c == 0x3F {
                skipDeclaration()
                continue
            }
            if c == 0x2F {
                i += 2
                let name = tagName()
                while i < b.count && b[i] != 0x3E { i += 1 }
                i = min(b.count, i + 1)
                if name.isEmpty { continue }
                return .close(name)
            }
            if Markup.isNameStart(c) {
                i += 1
                let tag = openTag()
                if html && !tag.empty && (tag.name == "script" || tag.name == "style") { raw = tag.name }
                return .open(tag)
            }
            // A lone "<" in the text.
            i += 1
            return .text("<")
        }
        return nil
    }

    // MARK: Pieces

    private static func isNameStart(_ c: UInt8) -> Bool {
        (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F || c >= 0x80
    }

    private static func isSpace(_ c: UInt8) -> Bool { c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09 || c == 0x0C }

    private mutating func skipRaw(_ name: String) {
        let want = Array(name.utf8)
        while i < b.count {
            if b[i] == 0x3C, i + 1 < b.count, b[i + 1] == 0x2F, b.has(i + 2, want.count) {
                var same = true
                for k in 0..<want.count where (b[i + 2 + k] | 0x20) != want[k] { same = false; break }
                if same {
                    while i < b.count && b[i] != 0x3E { i += 1 }
                    i = min(b.count, i + 1)
                    return
                }
            }
            i += 1
        }
    }

    /// "<!DOCTYPE …>" with a bracketed part of its own, or "<?xml …?>".
    private mutating func skipDeclaration() {
        var depth = 0
        while i < b.count {
            let c = b[i]
            i += 1
            if c == 0x5B { depth += 1 } else if c == 0x5D { depth = max(0, depth - 1) } else if c == 0x3E && depth == 0 { return }
        }
    }

    private mutating func tagName() -> String {
        let start = i
        while i < b.count {
            let c = b[i]
            if Markup.isSpace(c) || c == 0x3E || c == 0x2F || c == 0x3D { break }
            i += 1
        }
        let name = String(decoding: b[start..<i], as: UTF8.self)
        return prefixes ? name : Markup.local(html ? name.lowercased() : name)
    }

    private mutating func openTag() -> Tag {
        var tag = Tag(name: tagName(), attributes: [], empty: false)
        while i < b.count {
            let c = b[i]
            if c == 0x3E {
                i += 1
                break
            }
            if c == 0x2F {
                i += 1
                if i < b.count, b[i] == 0x3E {
                    tag.empty = true
                    i += 1
                    break
                }
                continue
            }
            if Markup.isSpace(c) || c == 0x3D {
                i += 1
                continue
            }
            let start = i
            while i < b.count {
                let d = b[i]
                if Markup.isSpace(d) || d == 0x3D || d == 0x3E || d == 0x2F { break }
                i += 1
            }
            if i == start {
                i += 1
                continue
            }
            var name = String(decoding: b[start..<i], as: UTF8.self)
            if html { name = name.lowercased() }
            while i < b.count && Markup.isSpace(b[i]) { i += 1 }
            guard i < b.count, b[i] == 0x3D else {
                tag.attributes.append((name, ""))
                continue
            }
            i += 1
            while i < b.count && Markup.isSpace(b[i]) { i += 1 }
            guard i < b.count else { break }
            let quote = b[i]
            let from: Int
            let to: Int
            if quote == 0x22 || quote == 0x27 {
                i += 1
                from = i
                while i < b.count && b[i] != quote { i += 1 }
                to = i
                i = min(b.count, i + 1)
            } else {
                from = i
                while i < b.count && !Markup.isSpace(b[i]) && b[i] != 0x3E { i += 1 }
                to = i
            }
            tag.attributes.append((name, Entities.decode(b, from, to)))
        }
        return tag
    }

    private mutating func textRun() -> String {
        let start = i
        while i < b.count && b[i] != 0x3C { i += 1 }
        return Entities.decode(b, start, i)
    }
}

/// "&eacute;", "&#233;" and "&#xE9;".
enum Entities {
    static func decode(_ b: [UInt8], _ from: Int, _ to: Int) -> String {
        guard from < to else { return "" }
        var amp = false
        for k in from..<to where b[k] == 0x26 { amp = true; break }
        if !amp { return String(decoding: b[from..<to], as: UTF8.self) }
        var out: [UInt8] = []
        out.reserveCapacity(to - from)
        var i = from
        while i < to {
            let c = b[i]
            if c != 0x26 {
                out.append(c)
                i += 1
                continue
            }
            var end = i + 1
            let last = min(to, i + 34)
            while end < last && b[end] != 0x3B && b[end] != 0x26 && b[end] > 0x20 { end += 1 }
            if end < last, b[end] == 0x3B, let s = scalar(String(decoding: b[(i + 1)..<end], as: UTF8.self)) {
                out.append(contentsOf: Array(String(Character(s)).utf8))
                i = end + 1
            } else {
                out.append(c)
                i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func scalar(_ name: String) -> Unicode.Scalar? {
        if name.hasPrefix("#") {
            let digits = name.dropFirst()
            let value: UInt32?
            if digits.hasPrefix("x") || digits.hasPrefix("X") {
                value = UInt32(digits.dropFirst(), radix: 16)
            } else {
                value = UInt32(digits)
            }
            guard let v = value else { return nil }
            // Numbers 128 to 159 mean Windows-1252 letters in every browser.
            if v >= 0x80 && v < 0xA0 { return Unicode.Scalar(Encodings.high1252[Int(v) - 0x80]) }
            return Unicode.Scalar(v == 0 ? 0xFFFD : v)
        }
        if let v = named[name] { return Unicode.Scalar(v) }
        return nil
    }

    private static let latinNames = """
    nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr deg plusmn sup2 sup3 acute micro \
    para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde Auml Aring AElig Ccedil \
    Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash Ugrave \
    Uacute Ucirc Uuml Yacute THORN szlig agrave aacute acirc atilde auml aring aelig ccedil egrave eacute ecirc euml \
    igrave iacute icirc iuml eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml yacute \
    thorn yuml
    """

    private static let greekUpper = "Alpha Beta Gamma Delta Epsilon Zeta Eta Theta Iota Kappa Lambda Mu Nu Xi Omicron Pi Rho - Sigma Tau Upsilon Phi Chi Psi Omega"
    private static let greekLower = "alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigmaf sigma tau upsilon phi chi psi omega"

    private static let others = """
    amp:38 lt:60 gt:62 quot:34 apos:39 OElig:338 oelig:339 Scaron:352 scaron:353 Yuml:376 fnof:402 circ:710 tilde:732 \
    thetasym:977 upsih:978 piv:982 ensp:8194 emsp:8195 thinsp:8201 zwnj:8204 zwj:8205 lrm:8206 rlm:8207 ndash:8211 \
    mdash:8212 horbar:8213 lsquo:8216 rsquo:8217 sbquo:8218 ldquo:8220 rdquo:8221 bdquo:8222 dagger:8224 Dagger:8225 \
    bull:8226 hellip:8230 permil:8240 prime:8242 Prime:8243 lsaquo:8249 rsaquo:8250 oline:8254 frasl:8260 euro:8364 \
    image:8465 weierp:8472 real:8476 trade:8482 alefsym:8501 larr:8592 uarr:8593 rarr:8594 darr:8595 harr:8596 \
    crarr:8629 lArr:8656 uArr:8657 rArr:8658 dArr:8659 hArr:8660 forall:8704 part:8706 exist:8707 empty:8709 \
    nabla:8711 isin:8712 notin:8713 ni:8715 prod:8719 sum:8721 minus:8722 lowast:8727 radic:8730 prop:8733 infin:8734 \
    ang:8736 and:8743 or:8744 cap:8745 cup:8746 int:8747 there4:8756 sim:8764 cong:8773 asymp:8776 ne:8800 equiv:8801 \
    le:8804 ge:8805 sub:8834 sup:8835 nsub:8836 sube:8838 supe:8839 oplus:8853 otimes:8855 perp:8869 sdot:8901 \
    lceil:8968 rceil:8969 lfloor:8970 rfloor:8971 lang:9001 rang:9002 loz:9674 spades:9824 clubs:9827 hearts:9829 \
    diams:9830 check:10003 star:9734 starf:9733 numsp:8199 hyphen:8208 dash:8208
    """

    static let named: [String: UInt32] = {
        var t: [String: UInt32] = [:]
        var n: UInt32 = 160
        for name in latinNames.split(whereSeparator: { $0 == " " || $0 == "\n" }) {
            t[String(name)] = n
            n += 1
        }
        n = 913
        for name in greekUpper.split(separator: " ") {
            if name != "-" { t[String(name)] = n }
            n += 1
        }
        n = 945
        for name in greekLower.split(separator: " ") {
            t[String(name)] = n
            n += 1
        }
        for pair in others.split(whereSeparator: { $0 == " " || $0 == "\n" }) {
            let halves = pair.split(separator: ":")
            if halves.count == 2, let v = UInt32(halves[1]) { t[String(halves[0])] = v }
        }
        return t
    }()
}

/// A small tree for the short XML files of a book (its contents list, its metadata). The text itself is never read
/// this way.
final class XMLNode {
    let name: String
    let attributes: [(String, String)]
    var children: [XMLNode] = []
    private var own = ""

    init(name: String, attributes: [(String, String)]) {
        self.name = name
        self.attributes = attributes
    }

    subscript(key: String) -> String {
        for (k, v) in attributes where k == key { return v }
        for (k, v) in attributes where Markup.local(k) == key { return v }
        return ""
    }

    /// All the text inside, on one line.
    var text: String {
        var out = own
        for c in children { out += " " + c.text }
        return out.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "\r" }).joined(separator: " ")
    }

    /// Every element of that name below this one, in order.
    func all(_ name: String) -> [XMLNode] {
        var found: [XMLNode] = []
        var stack = Array(children.reversed())
        while let n = stack.popLast() {
            if n.name.caseInsensitiveCompare(name) == .orderedSame { found.append(n) }
            stack.append(contentsOf: n.children.reversed())
        }
        return found
    }

    func first(_ name: String) -> XMLNode? { all(name).first }

    func child(_ name: String) -> XMLNode? {
        children.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    static func parse(_ bytes: [UInt8], html: Bool = false) -> XMLNode {
        let root = XMLNode(name: "", attributes: [])
        var open: [XMLNode] = [root]
        var scan = Markup(Encodings.utf8(bytes, declared: Encodings.declared(in: bytes)), html: html)
        let void: Set<String> = html ? ["br", "img", "hr", "meta", "link", "input", "col", "area", "base", "param", "wbr"] : []
        while let event = scan.next() {
            switch event {
            case .open(let tag):
                let node = XMLNode(name: tag.name, attributes: tag.attributes)
                open[open.count - 1].children.append(node)
                if !tag.empty && !void.contains(tag.name) && open.count < 400 { open.append(node) }
            case .close(let name):
                // Closing something that was never opened is ignored; closing an outer element closes the inner ones.
                if let at = open.lastIndex(where: { $0.name == name }), at > 0 { open.removeSubrange(at...) }
            case .text(let s):
                open[open.count - 1].own += s
            }
        }
        return root
    }
}
