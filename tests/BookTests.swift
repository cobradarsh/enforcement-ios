import Foundation

// Checks of the book readers. Every fixture is built here, in code; nothing real is needed.

private var failures = 0
private var passed = 0

private func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if ok {
        passed += 1
        print("  ok    \(name)")
    } else {
        failures += 1
        print("  FAIL  \(name)  \(detail())")
    }
}

private let folder: URL = {
    let u = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("booktests-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}()

private func file(_ name: String, _ bytes: [UInt8]) -> URL {
    let u = folder.appendingPathComponent(name)
    try? Data(bytes).write(to: u)
    return u
}

private func zip(_ name: String, _ parts: [(String, String)]) -> URL {
    let u = folder.appendingPathComponent(name)
    if let w = try? ZipWriter(url: u) {
        for (n, s) in parts { try? w.add(name: n, bytes: Array(s.utf8)) }
        try? w.close()
    }
    return u
}

private func open(_ url: URL, as expected: BookFormat, _ label: String) -> RawBook? {
    let name = url.lastPathComponent
    let format = BookReader.detect(url: url, name: name)
    check("\(label): recognised as \(expected.label)", format == expected, "got \(format)")
    do {
        return try BookReader.read(url: url, name: name, format: format)
    } catch {
        check("\(label): opens", false, "\(error)")
        return nil
    }
}

private func problem(_ url: URL, _ format: BookFormat? = nil) -> BookProblem? {
    let name = url.lastPathComponent
    do {
        _ = try BookReader.read(url: url, name: name, format: format ?? BookReader.detect(url: url, name: name))
        return nil
    } catch let p as BookProblem {
        return p
    } catch {
        return nil
    }
}

private func text(_ b: RawBook) -> String {
    b.sections.map { s in s.paragraphs.map { $0.text }.joined(separator: "\n") }.joined(separator: "\n")
}

/// Running text long enough to count as a chapter.
private func filler(_ seed: Int, paragraphs: Int = 6) -> [String] {
    let words = ["ground", "army", "general", "supply", "river", "march", "signal", "morning", "strength", "advance", "retreat", "enemy",
                 "terrain", "patience", "victory", "command", "weather", "season", "order", "plan"]
    var out: [String] = []
    for p in 0..<paragraphs {
        var line: [String] = []
        for w in 0..<45 { line.append(words[(seed * 7 + p * 3 + w * 11) % words.count]) }
        out.append("Paragraph \(p + 1) of part \(seed): " + line.joined(separator: " ") + ".")
    }
    return out
}

private func p(_ s: [String]) -> String { s.map { "<p>\($0)</p>" }.joined() }

func bookTests() -> Int {
    print("ZIP")
    zipTests()
    print("Markup")
    markupTests()
    print("EPUB")
    epubTests()
    print("Kindle")
    mobiTests()
    print("FB2, Word, OpenDocument, RTF")
    officeTests()
    print("Web pages and text")
    webTests()
    print("Pages")
    pageTests()
    print("PDF and scan lines")
    reflowTests()
    print("Broken files")
    brokenTests()
    try? FileManager.default.removeItem(at: folder)
    print("\(passed) checks passed, \(failures) failed")
    return failures
}

private func zipTests() {
    let big = (0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 ^ ($0 >> 9)) }
    let source = file("big.bin", big)
    let u = folder.appendingPathComponent("a.zip")
    do {
        let w = try ZipWriter(url: u)
        try w.add(name: "Text/one.txt", bytes: Array(String(repeating: "hello book ", count: 500).utf8))
        try w.add(name: "empty.txt", bytes: [])
        try w.add(name: "big.bin", file: source)
        try w.add(name: "ünï/हिन्दी.txt", bytes: Array("ok".utf8))
        try w.close()
        let r = try ZipReader(url: u)
        check("four entries", r.entries.count == 4, "\(r.entries.count)")
        let one = try r["text/ONE.txt"].map { try r.bytes($0) } ?? []
        check("packed text comes back, any letter case", one.count == 5500 && one.starts("hello book"))
        check("empty entry", try r["empty.txt"].map { try r.bytes($0).isEmpty } ?? false)
        let out = folder.appendingPathComponent("out/big.bin")
        if let e = r["big.bin"] { try r.extract(e, to: out) }
        check("large file comes back whole", (try? Data(contentsOf: out)).map { [UInt8]($0) == big } ?? false)
        check("names beyond ASCII", r["ünï/हिन्दी.txt"] != nil)
        var crc = CRC32()
        crc.add(Array("123456789".utf8))
        check("checksum", crc.value == 0xCBF4_3926)
        // The system's own unzip must accept what the app writes.
        let t = Process()
        t.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        t.arguments = ["-tqq", u.path]
        try t.run()
        t.waitUntilExit()
        check("unzip accepts the file", t.terminationStatus == 0)
    } catch {
        check("ZIP round trip", false, "\(error)")
    }
    check("no way out of the folder", ZipReader.safe("../x") == nil && ZipReader.safe("/etc/x") == nil && ZipReader.safe("a/b.txt") == "a/b.txt")
}

private func markupTests() {
    let page = """
    <!DOCTYPE html [<!ENTITY x "y">]><html><head><title>My &amp; Page</title><style>p > a { }</style></head><body>
    <h1>Chapter&nbsp;One</h1><p>He said &ldquo;caf&eacute;&rdquo;<sup><a href="#n1">12</a></sup> and E=mc<sup>2</sup> &#8212; &#x1F600;.</p>
    <!-- not this --><script>if (a < b) { document.write("<p>no</p>") }</script>
    <ul><li>first</li><li><p>second</p></li></ul><table><tr><td>a</td><td>b</td></tr><tr><td>c</td><td>d</td></tr></table>
    <span epub:type="pagebreak" id="p57" title="57"/><p>After the page   break
    goes on.</p><p>x<br/>y</p><span class="pagenum"><a id="Page_58">[58]</a></span><p>Next page 3 < 4 & so on</p></body></html>
    """
    let r = HTMLText.read(Array(page.utf8))
    let t = r.paragraphs.map { $0.text }
    check("title", r.title == "My & Page", r.title)
    check("heading level", r.paragraphs.first?.heading == 1 && t.first == "Chapter One", "\(r.paragraphs.first as Any)")
    check("entities, footnote number left out, exponent kept", t.contains("He said “café” and E=mc2 — 😀."), "\(t)")
    check("no script", !t.joined().contains("no"), "\(t)")
    check("list", t.contains("• first") && t.contains("• second"), "\(t)")
    check("table rows", t.contains("a | b\nc | d"), "\(t)")
    let after = r.paragraphs.first { $0.text.hasPrefix("After") }
    check("printed page mark", after?.page == "57" && after?.text == "After the page break goes on.", "\(after as Any)")
    check("page number in the margin", r.paragraphs.last?.page == "58" && r.paragraphs.last?.text == "Next page 3 < 4 & so on", "\(r.paragraphs.last as Any)")
    check("line break", t.contains("x\ny"))
    let marks = HTMLText.read(Array("<p>one<a href=\"n.html#f1\">[12]</a> two <a id=\"page_9\"></a>three<a href=\"#f\"><sup>4</sup></a>.</p><p>four <a href=\"x.html\">[see here]</a></p><p>five <span class=\"pagenum\"><a id=\"Page_10\"></a>[Pg 10]</span>six</p><p>seven</p>".utf8)).paragraphs
    check("notes as links, page marks inside paragraphs", marks == [RawParagraph("one two three."), RawParagraph("four [see here]", page: "9"), RawParagraph("five six"), RawParagraph("seven", page: "10")], "\(marks)")
    let latin = HTMLText.read([0x3C, 0x70, 0x3E, 0x63, 0x61, 0x66, 0xE9, 0x20, 0x93, 0x61, 0x94, 0x3C, 0x2F, 0x70, 0x3E])
    check("Windows-1252 without a word about it", latin.paragraphs.first?.text == "café “a”", "\(latin.paragraphs)")
    var big = "<html><body>"
    for i in 0..<12_000 { big += "<p class=\"c\">" + "The general who wins a battle makes many calculations &mdash; line \(i). ".padding(toLength: 420, withPad: "and so on ", startingAt: 0) + "</p>\n" }
    let start = Date()
    let read = HTMLText.read(Array(big.utf8))
    let took = Date().timeIntervalSince(start)
    check("5 MB of HTML in \(String(format: "%.2f", took)) s", read.paragraphs.count == 12_000 && took < 4)
}

private func epubParts(_ extra: [(String, String)] = [], chapters: [String]? = nil) -> [(String, String)] {
    let body = chapters ?? (1...4).map { "<h1>Chapter \($0)</h1><p>Known sentence number \($0) stands here.</p>" + p(filler($0)) }
    var parts: [(String, String)] = [
        ("mimetype", "application/epub+zip"),
        ("META-INF/container.xml", "<?xml version=\"1.0\"?><container><rootfiles><rootfile full-path=\"OEBPS/content.opf\" media-type=\"application/oebps-package+xml\"/></rootfiles></container>"),
    ]
    var manifest = "<item id=\"nav\" href=\"nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/><item id=\"cov\" href=\"images/c.jpg\" media-type=\"image/jpeg\" properties=\"cover-image\"/>"
    var spine = "<itemref idref=\"nav\"/>"
    var nav = ""
    for (i, b) in body.enumerated() {
        manifest += "<item id=\"c\(i)\" href=\"Text/ch%20\(i).xhtml\" media-type=\"application/xhtml+xml\"/>"
        spine += "<itemref idref=\"c\(i)\"/>"
        nav += "<li><a href=\"Text/ch%20\(i).xhtml#top\">Chapter \(i + 1): Listed</a></li>"
        parts.append(("OEBPS/Text/ch \(i).xhtml", "<?xml version=\"1.0\" encoding=\"utf-8\"?><html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title/></head><body>\(b)</body></html>"))
    }
    parts.append(("OEBPS/content.opf", "<?xml version=\"1.0\"?><package><metadata xmlns:dc=\"x\"><dc:title>The Test Book</dc:title><dc:creator>A. Writer</dc:creator><dc:creator>B. Helper</dc:creator><dc:language>en</dc:language></metadata><manifest>\(manifest)</manifest><spine>\(spine)</spine></package>"))
    parts.append(("OEBPS/nav.xhtml", "<html><body><nav epub:type=\"toc\"><ol>\(nav)</ol></nav></body></html>"))
    return parts + extra
}

private func epubTests() {
    if let b = open(zip("book.epub", epubParts()), as: .epub, "EPUB") {
        check("title, authors, language", b.title == "The Test Book" && b.author == "A. Writer, B. Helper" && b.language == "en", "\(b.title as Any) \(b.author as Any)")
        check("chapters from the contents list", b.sections.map { $0.title } == (1...4).map { "Chapter \($0): Listed" }, "\(b.sections.map { $0.title })")
        check("known sentence", text(b).contains("Known sentence number 3 stands here."))
        let pages = Paginator.pages(b)
        check("counted pages", pages.counted && pages.pages.count >= 4 && pages.sections.count == 4, "\(pages.pages.count)")
        check("chapter starts on a new page with its heading", pages.sections.allSatisfy { pages.pages[$0.first - 1].text.hasPrefix("# Chapter") })
    }
    check("without its mimetype, by its container", BookReader.detect(url: zip("x.zip", Array(epubParts().dropFirst())), name: "x.zip") == .epub)
    let fonts = "<encryption><EncryptedData><EncryptionMethod Algorithm=\"http://www.idpf.org/2008/embedding\"/></EncryptedData></encryption>"
    check("scrambled fonts are no lock", problem(zip("fonts.epub", epubParts([("META-INF/encryption.xml", fonts)]))) == nil)
    let locked = "<encryption><EncryptedData><EncryptionMethod Algorithm=\"http://www.w3.org/2001/04/xmlenc#aes128-cbc\"/></EncryptedData></encryption>"
    check("encrypted pages", problem(zip("lock1.epub", epubParts([("META-INF/encryption.xml", locked)]))) == .locked)
    check("Adobe rights", problem(zip("lock2.epub", epubParts([("META-INF/rights.xml", "<rights/>")]))) == .locked)
    check("Apple and Readium locks", problem(zip("lock3.epub", epubParts([("META-INF/sinf.xml", "<sinf/>")]))) == .locked
          && problem(zip("lock4.epub", epubParts([("META-INF/license.lcpl", "{}")]))) == .locked)
    // A long chapter cut into files of which only the first is listed.
    var parts = epubParts(chapters: (0..<4).map { "<h1>C\($0)</h1>" + p(filler($0)) })
    if let i = parts.firstIndex(where: { $0.0 == "OEBPS/content.opf" }) {
        parts[i].1 = parts[i].1.replacingOccurrences(of: "<itemref idref=\"c1\"/>", with: "<itemref idref=\"x\"/><itemref idref=\"c1\"/>")
            .replacingOccurrences(of: "</manifest>", with: "<item id=\"x\" href=\"Text/x.xhtml\" media-type=\"application/xhtml+xml\"/></manifest>")
        parts.append(("OEBPS/Text/x.xhtml", "<html><body><p>The rest of the first chapter.</p>\(p(filler(9)))</body></html>"))
    }
    if let b = open(zip("split.epub", parts), as: .epub, "EPUB with split chapters") {
        check("the rest is joined to its chapter", b.sections.count == 4 && b.sections[0].paragraphs.contains { $0.text.hasPrefix("The rest of") }, "\(b.sections.map { $0.title })")
    }
    // A scanned book: every page is a picture.
    let scans = epubParts([("OEBPS/images/1.jpg", "x"), ("OEBPS/images/2.jpg", "x"), ("OEBPS/images/3.jpg", "x"), ("OEBPS/images/4.jpg", "x")],
                          chapters: (1...4).map { "<img src=\"../images/\($0).jpg\"/>" })
    if let b = open(zip("scan.epub", scans), as: .epub, "EPUB of pictures") {
        check("its pictures in order", b.pictures == (1...4).map { PictureSource.entry("OEBPS/images/\($0).jpg") }, "\(b.pictures.count)")
    }
    // Printed page numbers.
    let printed = (0..<3).map { c in "<h1>Chapter \(c + 1)</h1>" + (0..<4).map { "<span epub:type=\"pagebreak\" title=\"\(c * 4 + $0 + 11)\"/>" + p(filler($0, paragraphs: 3)) }.joined() }
    if let b = open(zip("printed.epub", epubParts(chapters: printed)), as: .epub, "EPUB with printed pages") {
        let r = Paginator.pages(b)
        let labels = r.pages.compactMap { $0.label }
        check("cut at the printed pages", !r.counted && labels.contains("11") && labels.contains("22"), "\(labels)")
    }
}

// MARK: Kindle files, built byte by byte

private func be16(_ v: Int) -> [UInt8] { [UInt8((v >> 8) & 255), UInt8(v & 255)] }
private func be32(_ v: Int) -> [UInt8] { be16(v >> 16) + be16(v) }

private func palm(_ name: String, type: String, records: [[UInt8]]) -> [UInt8] {
    var head = Array(name.utf8.prefix(31))
    head += [UInt8](repeating: 0, count: 60 - head.count)
    head += Array(type.utf8)
    head += [UInt8](repeating: 0, count: 8) + be16(records.count)
    var at = head.count + 8 * records.count
    var body: [UInt8] = []
    for r in records {
        head += be32(at) + be32(0)
        at += r.count
        body += r
    }
    return head + body
}

private func mobiFile(_ html: String, packing: Int, locked: Bool = false, extraFlags: Int = 0, huff: ([UInt8], [[UInt8]])? = nil,
                      pictures: [[UInt8]] = []) -> [UInt8] {
    let raw = Array(html.utf8)
    var records: [[UInt8]] = []
    var i = 0
    while i < raw.count {
        let piece = Array(raw[i..<min(raw.count, i + 4096)])
        var packed: [UInt8]
        switch packing {
        case 2: packed = piece.flatMap { b -> [UInt8] in b == 0 || (b >= 9 && b <= 0x7F) ? [b] : [1, b] }
        case 17480: packed = piece.map { 255 - $0 }
        default: packed = piece
        }
        if extraFlags & 1 != 0 { packed += [0x00] }
        if extraFlags & 2 != 0 { packed += [0xAA, 0xBB, 0x83] }
        records.append(packed)
        i += 4096
    }
    let textCount = records.count
    var extra: [[UInt8]] = []
    if let h = huff { extra = [h.0] + h.1 }
    let author = Array("Niccolò M.".utf8)
    let title = Array("The Kindle Test".utf8)
    var exth = Array("EXTH".utf8)
    let cover = be32(0)
    let rows: [(Int, [UInt8])] = [(100, author), (503, title), (201, cover)]
    var list: [UInt8] = []
    for (k, v) in rows { list += be32(k) + be32(v.count + 8) + v }
    exth += be32(12 + list.count) + be32(rows.count) + list
    while exth.count % 4 != 0 { exth.append(0) }
    var h = be16(packing) + be16(0) + be32(raw.count) + be16(textCount) + be16(4096) + be16(locked ? 2 : 0) + be16(0)
    h += Array("MOBI".utf8) + be32(232) + be32(2) + be32(65001)
    h += [UInt8](repeating: 0, count: 248 - h.count)
    func set(_ at: Int, _ v: [UInt8]) { for (k, b) in v.enumerated() { h[at + k] = b } }
    set(36, be32(6))
    set(108, be32(pictures.isEmpty ? 0xFFFF_FFFF : 1 + textCount + extra.count))
    if huff != nil { set(112, be32(1 + textCount)); set(116, be32(extra.count)) }
    set(128, be32(0x40))
    set(192, be32(0xFFFF_FFFF))
    set(242, be16(extraFlags))
    return palm("The_Kindle", type: "BOOKMOBI", records: [h + exth] + records + extra + pictures)
}

/// A code in which every phrase has eight bits; phrase 1 is itself coded and stands for "He".
private func huffman() -> ([UInt8], [[UInt8]]) {
    var h = Array("HUFF".utf8) + be32(0x18) + be32(24) + be32(24 + 1024) + be32(0) + be32(0)
    for _ in 0..<256 { h += be32(0xFF << 8 | 0x80 | 8) }
    for _ in 0..<32 { h += be32(0) + be32(0) }
    var offsets: [UInt8] = []
    var phrases: [UInt8] = []
    for i in 0..<256 {
        offsets += be16(512 + phrases.count)
        if i == 1 { phrases += be16(2) + [UInt8(183), UInt8(154)] } else { phrases += be16(1 | 0x8000) + [UInt8(i)] }
    }
    return (h, [Array("CDIC".utf8) + be32(16) + be32(256) + be32(8) + offsets + phrases])
}

private func mobiTests() {
    check("PalmDoc repeats", PalmDoc.unpack([0x61, 0x62, 0x63, 0x80, 0x18, 0xE1]) == Array("abcabc a".utf8), "\(PalmDoc.unpack([0x61, 0x62, 0x63, 0x80, 0x18, 0xE1]))")
    var html = "<html><head></head><body>"
    for c in 1...4 { html += "<mbp:pagebreak/><h2>Chapter \(c)</h2><p>Known sentence number \(c) — here.</p>" + p(filler(c, paragraphs: 12)) }
    html += "</body></html>"
    let jpeg: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0] + [UInt8](repeating: 7, count: 9000)
    for (label, packing) in [("MOBI, PalmDOC packing", 2), ("MOBI, not packed", 1)] {
        let u = file("m\(packing).mobi", mobiFile(html, packing: packing, extraFlags: packing == 2 ? 3 : 0, pictures: [jpeg]))
        if let b = open(u, as: .mobi, label) {
            check("title, author", b.title == "The Kindle Test" && b.author == "Niccolò M.", "\(b.title as Any)")
            check("four chapters", b.sections.map { $0.title } == ["Chapter 1", "Chapter 2", "Chapter 3", "Chapter 4"], "\(b.sections.map { $0.title })")
            check("known sentence", text(b).contains("Known sentence number 3 — here."))
            check("cover", b.cover?.count == jpeg.count)
        }
    }
    let coded = html.replacingOccurrences(of: "Known", with: "Hello \u{1}re")
    let u = file("huff.mobi", mobiFile(coded, packing: 17480, huff: huffman()))
    // The coded phrase makes the unpacked blocks longer than declared, which the reader must refuse …
    check("HUFF/CDIC with wrong block sizes is refused", { if case .unsupported? = problem(u) { return true } else { return false } }())
    // … and without it the book opens.
    if let b = open(file("huff2.mobi", mobiFile(html, packing: 17480, huff: huffman())), as: .mobi, "MOBI, HUFF/CDIC") {
        check("known sentence", text(b).contains("Known sentence number 4 — here."))
    }
    if let h = try? HuffCdic(huff: huffman().0, dictionaries: huffman().1) {
        let coded: [UInt8] = [254, 222]
        let plain = (try? h.unpack(coded)) ?? []
        check("a phrase made of phrases", plain == Array("He!".utf8), "\(plain)")
    } else { check("HUFF/CDIC tables", false) }
    check("Kindle lock", problem(file("locked.azw", mobiFile(html, packing: 2, locked: true))) == .locked)
    let replica = "%MOP\u{0}\u{0}junk%PDF-1.4 the pdf itself %%EOF\n trailing"
    if let b = open(file("replica.azw4", mobiFile(replica, packing: 1)), as: .mobi, "Print Replica") {
        check("the PDF inside", b.pdf.map { String(decoding: $0, as: UTF8.self) } == "%PDF-1.4 the pdf itself %%EOF")
    }
    let scans = (0..<5).map { _ in jpeg }
    if let b = open(file("comic.mobi", mobiFile("<html><body><img recindex=\"1\"></body></html>", packing: 2, pictures: scans)), as: .mobi, "MOBI of pictures") {
        check("its pictures", b.pictures.count == 5, "\(b.pictures.count)")
    }
    let doc = "CHAPTER I\n\n" + filler(1).joined(separator: "\n\n") + "\n\nCHAPTER II\n\n" + filler(2).joined(separator: "\n\n") + "\n\nCHAPTER III\n\nThe last known line.\n\n" + filler(3).joined(separator: "\n\n")
    let head = be16(1) + be16(0) + be32(doc.utf8.count) + be16(1) + be16(4096) + be32(0)
    if let b = open(file("old.pdb", palm("Old_Book", type: "TEXtREAd", records: [head, Array(doc.utf8)])), as: .palm, "PalmDoc") {
        check("title and chapters", b.title == "Old Book" && b.sections.count == 3, "\(b.title as Any) \(b.sections.count)")
    }
}

private func officeTests() {
    var fb2 = "<?xml version=\"1.0\" encoding=\"windows-1251\"?><FictionBook><description><title-info><author><first-name>Leo</first-name><last-name>Tolstoy</last-name></author><book-title>Мир</book-title><lang>ru</lang><coverpage><image l:href=\"#c.jpg\"/></coverpage></title-info></description><body><title><p>Мир</p></title>"
    for c in 1...3 { fb2 += "<section><title><p>Часть \(c)</p></title><p>Известная фраза \(c).</p>" + p(filler(c)) + "</section>" }
    fb2 += "</body><body name=\"notes\"><section><p>A footnote</p></section></body><binary id=\"c.jpg\" content-type=\"image/jpeg\">\(Data([0xFF, 0xD8, 1, 2]).base64EncodedString())</binary></FictionBook>"
    let cp1251 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.windowsCyrillic.rawValue)))
    if let b = open(file("r.fb2", [UInt8](fb2.data(using: cp1251) ?? Data())), as: .fb2, "FB2 in Windows-1251") {
        check("title, author, cover", b.title == "Мир" && b.author == "Leo Tolstoy" && b.cover?.count == 4, "\(b.title as Any) \(b.author as Any)")
        check("chapters", b.sections.map { $0.title } == ["Часть 1", "Часть 2", "Часть 3"], "\(b.sections.map { $0.title })")
        check("no footnotes", !text(b).contains("footnote") && text(b).contains("Известная фраза 2."))
    }
    check("FB2 in a ZIP", BookReader.detect(url: zip("r.fb2.zip", [("book.fb2", fb2)]), name: "r.fb2.zip") == .fb2)

    func w(_ s: String, _ style: String = "") -> String {
        "<w:p>" + (style.isEmpty ? "" : "<w:pPr><w:pStyle w:val=\"\(style)\"/></w:pPr>") + "<w:r><w:t xml:space=\"preserve\">\(s)</w:t></w:r></w:p>"
    }
    var doc = "<w:document><w:body>" + w("The Word Book", "Titel")
    for c in 1...3 { doc += w("Kapitel \(c)", "berschrift1") + w("Known sentence \(c) &amp; more.") + filler(c).map { w($0) }.joined() }
    doc += "<w:tbl><w:tr><w:tc>\(w("a"))</w:tc><w:tc>\(w("b"))</w:tc></w:tr></w:tbl><mc:AlternateContent><mc:Choice><w:p><w:r><w:t>Once</w:t></w:r></w:p></mc:Choice><mc:Fallback><w:p><w:r><w:t>Twice</w:t></w:r></w:p></mc:Fallback></mc:AlternateContent></w:body></w:document>"
    let styles = "<w:styles><w:style w:styleId=\"berschrift1\"><w:name w:val=\"heading 1\"/></w:style><w:style w:styleId=\"Titel\"><w:name w:val=\"Title\"/></w:style></w:styles>"
    if let b = open(zip("w.docx", [("word/document.xml", doc), ("word/styles.xml", styles), ("docProps/core.xml", "<cp><dc:creator>W. Author</dc:creator></cp>")]), as: .docx, "Word") {
        check("title from its style, author", b.title == "The Word Book" && b.author == "W. Author", "\(b.title as Any)")
        check("German heading styles", b.sections.map { $0.title }.suffix(3) == ["Kapitel 1", "Kapitel 2", "Kapitel 3"], "\(b.sections.map { $0.title })")
        check("table, shape once", text(b).contains("a | b") && text(b).contains("Once") && !text(b).contains("Twice"))
    }
    var odt = "<office:document-content><office:body><office:text><text:tracked-changes><text:p>deleted</text:p></text:tracked-changes>"
    for c in 1...3 { odt += "<text:h text:outline-level=\"1\">Teil \(c)</text:h><text:p>Known<text:s text:c=\"2\"/>sentence \(c)<text:note><text:p>note</text:p></text:note>.</text:p>" + filler(c).map { "<text:p>\($0)</text:p>" }.joined() }
    odt += "<text:list><text:list-item><text:p>an item</text:p></text:list-item></text:list></office:text></office:body></office:document-content>"
    if let b = open(zip("o.odt", [("mimetype", "application/vnd.oasis.opendocument.text"), ("content.xml", odt), ("meta.xml", "<m><dc:title>ODT Title</dc:title><meta:initial-creator>O. Writer</meta:initial-creator></m>")]), as: .odt, "OpenDocument") {
        check("title, author, chapters", b.title == "ODT Title" && b.author == "O. Writer" && b.sections.map { $0.title } == ["Teil 1", "Teil 2", "Teil 3"], "\(b.sections.map { $0.title })")
        check("no notes, no deleted text, list", text(b).contains("Known sentence 2.") && !text(b).contains("deleted") && text(b).contains("• an item"))
    }
    var rtf = "{\\rtf1\\ansi\\ansicpg1252\\deff0{\\fonttbl{\\f0 Times;}{\\f1\\fcharset204 Arial;}}{\\info{\\title RTF Title}{\\author R. Writer}}{\\*\\generator Word;}{\\pict\\pngblip 89504e47}\n"
    for c in 1...3 { rtf += "\\pard Chapter \(c)\\par Caf\\'e9 \\f1\\'cc\\'e8\\'f0\\f0  \\u8220?quoted\\u8221? \\{x\\} \(c)\\emdash end\\par " + filler(c).joined(separator: "\\par ") + "\\par " }
    rtf += "}"
    if let b = open(file("t.rtf", Array(rtf.utf8)), as: .rtf, "RTF") {
        check("title, author, chapters", b.title == "RTF Title" && b.author == "R. Writer" && b.sections.count == 3, "\(b.title as Any) \(b.sections.map { $0.title })")
        check("code pages, Unicode, signs", text(b).contains("Café Мир “quoted” {x} 2—end"), String(text(b).prefix(200)))
        check("no picture data", !text(b).contains("89504e47"))
    }
}

private func webTests() {
    var page = "<html><head><title>Saved page</title><meta name=\"author\" content=\"P. Age\"></head><body>"
    for c in 1...3 { page += "<h2>Part \(c)</h2>" + p(filler(c)) }
    page += "</body></html>"
    if let b = open(file("page.html", Array(page.utf8)), as: .html, "HTML") {
        check("title, author, sections", b.title == "Saved page" && b.author == "P. Age" && b.sections.count == 3, "\(b.sections.map { $0.title })")
    }
    let mht = "From: <Saved by Blink>\r\nMIME-Version: 1.0\r\nContent-Type: multipart/related;\r\n boundary=\"--=_b1\"\r\n\r\n----=_b1\r\nContent-Type: text/html; charset=utf-8\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\n<html><body><h1>Caf=C3=A9</h1><p>A long =\r\nline.</p></body></html>\r\n----=_b1\r\nContent-Type: image/png\r\n\r\nxx\r\n----=_b1--"
    if let b = open(file("s.mht", Array(mht.utf8)), as: .html, "MHT") {
        check("quoted-printable", text(b).contains("Café") && text(b).contains("A long line."), text(b))
    }
    let list: [String: Any] = ["WebMainResource": ["WebResourceData": Data(page.utf8), "WebResourceTextEncodingName": "UTF-8"]]
    if let d = try? PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0),
       let b = open(file("s.webarchive", [UInt8](d)), as: .html, "webarchive") {
        check("the page inside", b.title == "Saved page")
    }
    if let b = open(zip("h.htmlz", [("index.html", page), ("metadata.opf", "<package><metadata><dc:title>From Calibre</dc:title></metadata></package>")]), as: .html, "HTMLZ") {
        check("title from its metadata", b.title == "From Calibre")
    }
    var txt = "The Project Gutenberg eBook\r\nTitle: The Prince\r\nAuthor: Nicolo Machiavelli\r\n\r\n"
    for c in ["I", "II", "III", "IV"] {
        txt += "CHAPTER \(c)\r\n\r\n"
        for f in filler(c.count) {
            var line = ""
            for word in f.split(separator: " ") {
                if line.count + word.count > 70 { txt += line + "\r\n"; line = "" }
                line += line.isEmpty ? String(word) : " " + word
            }
            txt += line + "\r\n\r\n"
        }
    }
    if let b = open(file("prince.txt", Array(txt.utf8)), as: .text, "Text") {
        check("stated title, four chapters", b.title == "The Prince" && b.author == "Nicolo Machiavelli" && b.sections.count == 4, "\(b.sections.map { $0.title })")
        check("wrapped lines joined", b.sections.last?.paragraphs.contains { $0.text.hasPrefix("Paragraph 2") && $0.text.count > 200 } ?? false)
    }
    let md = "# Notes\n\nIntro line.\n\n## One\n\n" + filler(1).joined(separator: "\n\n") + "\n\n- a\n- b\n\n```\n# not a heading\n```\n\n## Two\n\n" + filler(2).joined(separator: "\n\n")
    if let b = open(file("n.md", Array(md.utf8)), as: .text, "Markdown") {
        check("title and headings", b.title == "Notes" && b.sections.contains { $0.title == "Two" } && !b.sections.contains { $0.title.hasPrefix("not") }, "\(b.sections.map { $0.title })")
    }
    let utf16: [UInt8] = [0xFF, 0xFE] + "Hello wide text, a short one.".utf16.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] }
    if let b = open(file("u16.txt", utf16), as: .text, "UTF-16 text") { check("decoded", text(b) == "Hello wide text, a short one.", text(b)) }
    let kinds: [(String, [UInt8], BookFormat)] = [
        ("a.bin", Array("%PDF-1.7 x".utf8), .pdf), ("a.djvu", Array("AT&TFORMxxxxDJVU".utf8), .djvu), ("a.chm", Array("ITSF1234".utf8), .chm),
        ("a.kfx", [0xEA, 0x44, 0x52, 0x4D, 0x49, 0x4F, 0x4E, 0xEE], .kfx), ("a.lit", Array("ITOLITLS".utf8), .lit), ("photo.dat", [0xFF, 0xD8, 0xFF, 0xE0] + [UInt8](repeating: 1, count: 20), .pictures),
        ("a.cbr", Array("Rar!xxxxxxxx".utf8), .comic), ("a.doc", [0xD0, 0xCF, 0x11, 0xE0] + [UInt8](repeating: 0, count: 20), .office), ("IMG_1.HEIC", [0, 0, 0, 24] + Array("ftypheic0000".utf8), .pictures),
    ]
    for (name, bytes, format) in kinds { check("\(name) is \(format.label)", BookReader.detect(url: file(name, bytes), name: name) == format, "\(BookReader.detect(url: file(name, bytes), name: name))") }
    check("a ZIP of pictures is a comic", BookReader.detect(url: zip("c.zip", [("1.jpg", "x"), ("2.jpg", "x"), ("3.png", "x")]), name: "c.zip") == .comic)
    check("KFX is refused in words", { if case .unsupported(let s)? = problem(file("b.kfx", [0xEA, 0x44, 0x52, 0x4D, 0x49, 0x4F, 0x4E, 0xEE])) { return s.contains("EPUB") } else { return false } }())
}

private func pageTests() {
    check("clean text", BookText.clean("  a\u{00A0} b\u{00AD}c \r\n\r\n\r\n d\u{200B}\u{000C}e\u{0301} ") == "a bc\n\nd\n\né", BookText.clean("  a\u{00A0} b\u{00AD}c \r\n\r\n\r\n d\u{200B}\u{000C}e\u{0301} "))
    check("word count", BookText.words("one two\nthree") == 3 && BookText.words("我们学习中文") == 3)
    check("tokens", BookText.tokens(String(repeating: "a", count: 33)) == 10 && BookText.tokens("中文") == 2)
    let long = RawBook(title: "L", author: nil, format: .text, sections: [RawSection(title: "One", paragraphs: [RawParagraph(String(repeating: "This sentence has exactly seven words here. ", count: 200))])])
    let r = Paginator.pages(long)
    let sizes = r.pages.map { BookText.words($0.text) }
    check("a paragraph longer than a page is cut at sentences", r.pages.count >= 4 && sizes.allSatisfy { $0 <= 370 } && r.pages.dropLast().allSatisfy { $0.text.hasSuffix(".") }, "\(sizes)")
    check("no words lost", sizes.reduce(0, +) == 1400, "\(sizes.reduce(0, +))")
    let printed = [[RawParagraph("Cover")], [RawParagraph("Chapter 1", heading: 1), RawParagraph("text")], [], [RawParagraph("more")]]
    let s = Paginator.pages(ofPrinted: printed, labels: ["i", "1", nil, "3"], chapters: [("One", 2), ("Two", 4)], ocr: [nil, 0.9, 0.2, nil])
    check("physical pages keep their numbers", s.pages.count == 4 && s.pages[2].text.isEmpty && s.pages[1].ocr && s.pages[1].sure == 0.9 && !s.pages[0].ocr)
    check("sections of a PDF", s.sections == [BookSection(title: "Beginning", first: 1), BookSection(title: "One", first: 2), BookSection(title: "Two", first: 4)] && s.pages[3].section == 2, "\(s.sections)")
}

private func reflowTests() {
    let body = ["The general who wins a battle makes many calculations in his temple ere the bat-", "tle is fought. The general who loses a battle makes but few calculations before-", "hand. Thus do many calculations lead to victory.", "It is by attention to this point that I can foresee who is likely to win or lose in", "any war that will ever be fought by self-", "confident men of any country at any time in the world and then some more text goes."]
    let made = Reflow.paragraphs(lines: ["CHAPTER 3", "ATTACK BY STRATAGEM"] + body).map { $0.text }
    check("words cut at line ends are whole", made.contains { $0.contains("ere the battle is fought") && $0.contains("beforehand") }, "\(made)")
    check("real hyphens stay", made.contains { $0.contains("self-confident") }, "\(made)")
    check("paragraph after a short last line", made.contains { $0.hasPrefix("It is by attention") }, "\(made)")
    check("chapter heading", Reflow.paragraphs(lines: ["CHAPTER 3"] + body).first == RawParagraph("CHAPTER 3", heading: 1))
    var pages: [[String]] = []
    let letters = ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l"]
    for i in 1...12 {
        let title = i % 2 == 0 ? "\(i) THE ART OF WAR" : "Laying Plans \(i)"
        pages.append([title, "Real first line \(letters[i - 1]) of the page.", "Middle text.", "Last line \(letters[i - 1]) of it.", "\(i)"])
    }
    let bare = Reflow.withoutRunningLines(pages)
    check("running titles and page numbers go", bare.allSatisfy { $0.count == 3 && $0[0].hasPrefix("Real first line") }, "\(bare[4])")
    check("page numbers", Reflow.isPageNumber("- 57 -") && Reflow.isPageNumber("Page 3 of 10") && Reflow.isPageNumber("xii") && !Reflow.isPageNumber("In 1984") && !Reflow.isPageNumber("I"))
    check("good text layer", !Reflow.looksBroken(body.joined(separator: " ")))
    check("bad text layers", Reflow.looksBroken(String(repeating: "\u{F041}\u{F042}\u{F043} ", count: 30)) && Reflow.looksBroken(String(repeating: "xkcdt brtzgh wqxz ", count: 30)) && Reflow.looksBroken(String(repeating: "(%$#@!) ", count: 30)))
    func l(_ t: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double = 0.02) -> Reflow.Line { Reflow.Line(text: t, x: x, y: y, w: w, h: h) }
    var two: [Reflow.Line] = [l("A Title Across Both", 0.2, 0.04, 0.6, 0.04)]
    for i in 0..<10 {
        two.append(l("right \(i) words go on", 0.54, 0.12 + Double(i) * 0.03, 0.38))
        two.append(l("left \(i) words go on", 0.08, 0.12 + Double(i) * 0.03, 0.38))
    }
    two.append(l("57", 0.49, 0.95, 0.02))
    let t = Reflow.paragraphs(scan: two)
    let whole = t.map { $0.text }.joined(separator: " ")
    check("two columns in reading order", (whole.range(of: "left 9")?.lowerBound ?? whole.endIndex) < (whole.range(of: "right 0")?.lowerBound ?? whole.startIndex), whole)
    check("large line is a heading, page number gone", t.first == RawParagraph("A Title Across Both", heading: 1) && !whole.contains("57"), "\(t.first as Any)")
    var one: [Reflow.Line] = []
    for i in 0..<8 { one.append(l(i == 3 ? "ends here." : "line \(i) runs to the margin and", i == 4 ? 0.14 : 0.1, 0.1 + Double(i) * 0.03, i == 3 ? 0.3 : (i == 4 ? 0.76 : 0.8))) }
    check("paragraphs by indent", Reflow.paragraphs(scan: one).count == 2, "\(Reflow.paragraphs(scan: one))")
}

private func brokenTests() {
    let good = (try? Data(contentsOf: zip("whole.epub", epubParts()))).map { [UInt8]($0) } ?? []
    check("cut ZIP", problem(file("cut.epub", Array(good.prefix(good.count / 2))), .epub) == .damaged)
    check("no EPUB at all", problem(file("no.epub", [1, 2, 3]), .epub) == .damaged)
    let html = "<html><body>" + p(filler(1, paragraphs: 40)) + "</body></html>"
    let mobi = mobiFile(html, packing: 2)
    var crashes = 0
    var n = 0
    // Whatever is wrong with a file, the answer is a BookProblem or a book, never a crash.
    for (kind, bytes) in [(BookFormat.mobi, mobi), (.mobi, mobiFile(html, packing: 17480, huff: huffman())), (.epub, good)] {
        var seed: UInt64 = 88_172_645_463_325_252
        for round in 0..<60 {
            var b = bytes
            for _ in 0..<(1 + round % 9) {
                seed ^= seed << 13
                seed ^= seed >> 7
                seed ^= seed << 17
                if b.isEmpty { continue }
                let at = Int(seed % UInt64(round % 2 == 0 ? min(b.count, 400) : b.count))
                b[at] = UInt8(truncatingIfNeeded: seed >> 24)
            }
            if round % 5 == 4 { b = Array(b.prefix(Int(seed % UInt64(max(1, b.count))))) }
            let u = file("noise.bin", b)
            do { _ = try BookReader.read(url: u, name: "noise.bin", format: kind) } catch { if !(error is BookProblem) { crashes += 1 } }
            n += 1
        }
    }
    for name in ["x.fb2", "x.docx", "x.odt", "x.rtf", "x.html", "x.txt", "x.mobi", "x.epub", "x.pdb"] {
        for bytes in [[UInt8](), [0], Array("<".utf8), Array("{\\rtf1{{{\\u".utf8), [UInt8](repeating: 0xFF, count: 5000), Array("PK\u{3}\u{4}".utf8)] {
            let u = file(name, bytes)
            for f in [BookFormat.epub, .mobi, .fb2, .docx, .odt, .rtf, .html, .text] {
                do { _ = try BookReader.read(url: u, name: name, format: f) } catch { if !(error is BookProblem) { crashes += 1 } }
                n += 1
            }
        }
    }
    check("\(n) damaged files, each answered with a book or a plain reason", crashes == 0, "\(crashes)")
}

/// Real files made by other programs: each must give its chapters and one known sentence.
func realBooks(_ path: String) -> Int {
    var bad = 0
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted()
    var seen = 0
    for name in names where !["sh", "py", "json"].contains(Files.ext(name)) {
        let u = URL(fileURLWithPath: path).appendingPathComponent(name)
        let format = BookReader.detect(url: u, name: name)
        seen += 1
        do {
            let start = Date()
            let b = try BookReader.read(url: u, name: name, format: format)
            let r = Paginator.pages(b)
            let all = r.pages.map { $0.text }.joined(separator: " ").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            let known = all.contains("supreme excellence consists in breaking the enemy")
            let chapters = b.sections.filter { $0.title.contains("Chapter") }.count
            let ok = known && chapters == 6
            if !ok { bad += 1 }
            print("  \(ok ? "ok   " : "FAIL ") \(name): \(format.label), \"\(b.title ?? "")\", \(b.author ?? "no author"), \(b.sections.count) sections (\(chapters) chapters), \(r.pages.count) pages, sentence \(known), cover \(b.cover?.count ?? 0), \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
            if !ok { print("        \(b.sections.map { $0.title })") }
        } catch {
            bad += 1
            print("  FAIL  \(name): \(format.label): \(error)")
        }
    }
    if seen == 0 { print("  FAIL  no sample files in \(path)"); bad += 1 }
    return bad
}
