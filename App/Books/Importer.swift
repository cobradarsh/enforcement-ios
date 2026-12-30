import Foundation
import PDFKit
import UIKit

/// From a file to a stored book: its text by page, chapters, cover. Everything happens on the phone.
enum Importer {
    typealias Say = @Sendable (String, Double?) -> Void

    static func run(book: Book, folder: URL, password: String?, say: @escaping Say) async throws -> (Book, [BookPage]) {
        var b = book
        if b.format == .unknown { b = try unpacked(b, folder) ?? b }
        let url = folder.appendingPathComponent(b.file)
        switch b.format {
        case .pdf:
            return try await pdf(b, url, folder, password, say)
        case .pictures:
            return try await scan(b, folder, say)
        case .djvu:
            return try await djvu(b, url, folder, say)
        case .comic:
            try unpackComic(b, url, folder, say)
            return try await scan(b, folder, say)
        case .chm:
            say("Reading the text", nil)
            return try await raw(b, try ChmReader.read(url: url, name: name(b)), folder, say)
        case .office:
            say("Reading the document", nil)
            var r = RawBook(format: .office)
            r.sections = Chapters.split(try await OfficeWeb.text(url))
            return try await raw(b, r, folder, say)
        case .kfx:
            throw BookProblem.unsupported("This is Amazon's KFX format, which only Kindle apps can read. The same book as EPUB, PDF, AZW3 or MOBI works.")
        case .lit, .lrf:
            throw BookProblem.unsupported("This old \(b.format.label) format can't be read. Convert the book to EPUB (Calibre does that) and add it again.")
        case .unknown:
            throw BookProblem.unsupported("This file is not a book or a picture that Enforcement can read. Supported: PDF, EPUB, MOBI, AZW3, FB2, DjVu, CBZ, CBR, CHM, Word, ODT, RTF, web pages, text and pictures.")
        default:
            say("Reading the text", nil)
            return try await raw(b, try BookReader.read(url: url, name: name(b), format: b.format), folder, say)
        }
    }

    /// The file's name as it was chosen: a book that doesn't state its title is called after it.
    private static func name(_ b: Book) -> String { b.title + "." + (b.file as NSString).pathExtension }

    // MARK: Flowing books

    private static func raw(_ book: Book, _ r: RawBook, _ folder: URL, _ say: @escaping Say) async throws -> (Book, [BookPage]) {
        var b = book
        b.format = r.format
        if let t = r.title?.trimmed.nilIfEmpty { b.title = t }
        if let a = r.author?.trimmed.nilIfEmpty { b.author = a }
        b.warnings = r.warnings
        if let c = r.cover { b.cover = cover(c, folder) }
        if let inner = r.pdf {
            // A Kindle Print Replica is a PDF in a wrapper; from here on it is that PDF.
            let wrapper = folder.appendingPathComponent(b.file)
            let u = folder.appendingPathComponent("inner.pdf")
            try inner.write(to: u)
            b.file = "inner.pdf"
            b.format = .pdf
            let done = try await pdf(b, u, folder, nil, say)
            try? FileManager.default.removeItem(at: wrapper)
            return done
        }
        if !r.pictures.isEmpty {
            try unpack(r.pictures, from: folder.appendingPathComponent(b.file), to: folder)
            return try await scan(b, folder, say, chapters: r.sections.map { $0.title })
        }
        let (pages, sections, counted) = Paginator.pages(r)
        guard pages.contains(where: { $0.text.count > 20 }) else { throw BookProblem.empty }
        b.sections = sections
        b.countedPages = counted
        return (counts(b, pages), pages)
    }

    private static func counts(_ book: Book, _ pages: [BookPage]) -> Book {
        var b = book
        b.pages = pages.count
        b.words = pages.reduce(0) { $0 + BookText.words($1.text) }
        b.tokens = pages.reduce(0) { $0 + BookText.tokens($1.text) }
        b.ocrPages = pages.filter { $0.ocr }.count
        return b
    }

    private static func cover(_ data: Data, _ folder: URL) -> Bool {
        guard let i = Pictures.image(data, longSide: 1_000) else { return false }
        return cover(i, folder)
    }

    private static func cover(_ image: CGImage, _ folder: URL) -> Bool {
        guard let j = Pictures.jpeg(Pictures.scaled(image, longSide: 1_000), quality: 0.85) else { return false }
        return (try? j.write(to: folder.appendingPathComponent("cover.jpg"), options: .atomic)) != nil
    }

    // MARK: PDF

    private static func pdf(_ book: Book, _ url: URL, _ folder: URL, _ password: String?, _ say: @escaping Say) async throws -> (Book, [BookPage]) {
        var b = book
        let doc = try PdfReader.open(url, password: password ?? Secrets.get(PdfReader.account(b.id)))
        if let password { Secrets.set(password, for: PdfReader.account(b.id)) }
        let meta = PdfReader.meta(doc)
        if let t = meta.title { b.title = t }
        if b.author == nil { b.author = meta.author }
        if !b.cover, let first = PdfReader.image(doc, 0, longSide: 1_000) { b.cover = cover(first, folder) }
        let count = doc.pageCount
        // The text layer, page by page.
        var lines: [[String]] = []
        lines.reserveCapacity(count)
        var labels: [String?] = []
        for i in 0..<count {
            if i % 20 == 0 {
                try Task.checkCancellation()
                say("Reading page \(i + 1) of \(count)", Double(i) / Double(count) * 0.9)
            }
            autoreleasepool {
                let page = doc.page(at: i)
                lines.append((page?.string ?? "").components(separatedBy: .newlines).map { $0.trimmed })
                let l = page?.label?.trimmed
                labels.append(l == String(i + 1) ? nil : l?.nilIfEmpty)
            }
        }
        // Pages without usable text are scans: those are read from their picture.
        var need: [Int] = []
        for i in 0..<count {
            let text = lines[i].joined(separator: " ")
            let letters = text.unicodeScalars.reduce(0) { $0 + (CharacterSet.alphanumerics.contains($1) ? 1 : 0) }
            if letters < 24 || Reflow.looksBroken(text) { need.append(i) }
        }
        let clean = Reflow.withoutRunningLines(lines)
        var printed = clean.map { Reflow.paragraphs(lines: $0) }
        var sure = [Double?](repeating: nil, count: count)
        var picture = Set<Int>()
        if !need.isEmpty {
            // Mostly good text with a few bare pages: those are title pages and pictures, quick to look at too.
            let read = try await scans(need, of: b, folder, say)
            for i in need {
                guard let s = read[i] else { continue }
                if s.characters > lines[i].joined().count || !printed[i].isEmpty && Reflow.looksBroken(lines[i].joined(separator: " ")) {
                    printed[i] = s.paragraphs
                    sure[i] = s.sure
                }
                if s.picture { picture.insert(i) }
            }
        }
        var (pages, sections) = Paginator.pages(ofPrinted: printed, labels: labels, chapters: PdfReader.chapters(doc), ocr: sure)
        for i in picture where i < pages.count { pages[i].picture = true }
        guard pages.contains(where: { $0.text.count > 20 || $0.picture }) else { throw BookProblem.empty }
        b.sections = sections
        return (counts(b, pages), pages)
    }

    // MARK: DjVu

    private static func djvu(_ book: Book, _ url: URL, _ folder: URL, _ say: @escaping Say) async throws -> (Book, [BookPage]) {
        var b = book
        let doc = try DjvuFile(url: url)
        let count = doc.pageCount
        guard count > 0 else { throw BookProblem.empty }
        if let first = doc.image(0, longSide: 1_000) { b.cover = cover(first, folder) }
        var lines: [[String]] = []
        var need: [Int] = []
        for i in 0..<count {
            if i % 20 == 0 {
                try Task.checkCancellation()
                say("Reading page \(i + 1) of \(count)", Double(i) / Double(count) * 0.9)
            }
            let l = doc.text(i) ?? []
            lines.append(l)
            if l.joined().count < 24 || Reflow.looksBroken(l.joined(separator: " ")) { need.append(i) }
        }
        var printed = Reflow.withoutRunningLines(lines).map { Reflow.paragraphs(lines: $0) }
        var sure = [Double?](repeating: nil, count: count)
        var picture = Set<Int>()
        let read = need.isEmpty ? [:] : try await scans(need, of: b, folder, say)
        for (i, s) in read where s.characters > 0 {
            printed[i] = s.paragraphs
            sure[i] = s.sure
        }
        for (i, s) in read where s.picture { picture.insert(i) }
        var (pages, sections) = Paginator.pages(ofPrinted: printed, labels: [], chapters: doc.chapters.map { (title: $0.title, page: $0.page + 1) }, ocr: sure)
        for i in picture where i < pages.count { pages[i].picture = true }
        guard pages.contains(where: { $0.text.count > 20 || $0.picture }) else { throw BookProblem.empty }
        b.sections = sections
        return (counts(b, pages), pages)
    }

    // MARK: Pictures and comics

    private static func scan(_ book: Book, _ folder: URL, _ say: @escaping Say, chapters: [String] = []) async throws -> (Book, [BookPage]) {
        var b = book
        guard let source = PageSource(folder: folder, book: b) else { throw BookProblem.empty }
        if !b.cover, let first = source.image(1, longSide: 1_000) { b.cover = cover(first, folder) }
        let read = try await scans(Array(0..<source.count), of: b, folder, say)
        let printed = (0..<source.count).map { read[$0]?.paragraphs ?? [] }
        var (pages, sections) = Paginator.pages(ofPrinted: printed, labels: [], chapters: [], ocr: (0..<source.count).map { read[$0]?.sure ?? 0 })
        // A few pictures are looked at as pictures too: a photographed page can hold a diagram or a note in the margin.
        let few = b.format == .pictures && source.count <= 12
        for i in pages.indices { pages[i].picture = read[i].map { few && !$0.blank || $0.picture } ?? true }
        b.sections = sections
        return (counts(b, pages), pages)
    }

    /// Reads the given pages from their pictures, two at a time, and keeps each on the disk as it comes.
    private static func scans(_ pages: [Int], of book: Book, _ folder: URL, _ say: @escaping Say) async throws -> [Int: ScanPage] {
        let store = folder.appendingPathComponent("scan", isDirectory: true)
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        func file(_ i: Int) -> URL { store.appendingPathComponent("\(i).json") }
        var out: [Int: ScanPage] = [:]
        for i in pages {
            if let d = try? Data(contentsOf: file(i)), let p = try? JSONDecoder().decode(ScanPage.self, from: d) { out[i] = p }
        }
        let open = pages.filter { out[$0] == nil }
        let started = Date()
        var finished = 0
        func tell() {
            let done = out.count
            var line = "Reading page \(min(done + 1, pages.count)) of \(pages.count) from its picture"
            if finished >= 6, done < pages.count {
                let left = Date().timeIntervalSince(started) / Double(finished) * Double(pages.count - done)
                line += left > 75 ? ", about \(Int((left / 60).rounded(.up))) min left" : ", about a minute left"
            }
            say(line, Double(done) / Double(max(1, pages.count)))
        }
        tell()
        try await withThrowingTaskGroup(of: (Int, ScanPage).self) { group in
            var next = 0
            func add() {
                guard next < open.count else { return }
                let i = open[next]
                next += 1
                group.addTask(priority: .userInitiated) { (i, try await one(i, book, folder)) }
            }
            for _ in 0..<2 { add() }
            while let (i, p) = try await group.next() {
                out[i] = p
                finished += 1
                if let d = try? JSONEncoder().encode(p) { try? d.write(to: file(i), options: .atomic) }
                tell()
                try Task.checkCancellation()
                add()
            }
        }
        return out
    }

    /// One page. When the phone won't do it in the background, it waits until the app is in front again.
    private static func one(_ i: Int, _ book: Book, _ folder: URL) async throws -> ScanPage {
        var failures = 0
        while true {
            try Task.checkCancellation()
            do {
                return try autoreleasepool {
                    guard let source = PageSource(folder: folder, book: book), let image = source.image(i + 1, longSide: Ocr.longSide) else { return ScanPage(blank: true) }
                    return try Ocr.read(image)
                }
            } catch {
                failures += 1
                Diag.log("ocr failed on page \(i + 1) (\(failures)): \(error)")
                let active = await MainActor.run { UIApplication.shared.applicationState == .active }
                if active, failures >= 3 { return ScanPage() }
                try await Task.sleep(nanoseconds: active ? 400_000_000 : 3_000_000_000)
                if !active { failures -= 1 }
            }
        }
    }

    // MARK: Unpacking

    private static func unpack(_ pictures: [PictureSource], from file: URL, to folder: URL) throws {
        let dir = folder.appendingPathComponent("pictures", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var zip: ZipReader?
        for (i, p) in pictures.enumerated() {
            let to = dir.appendingPathComponent(String(format: "%05d.jpg", i + 1))
            switch p {
            case .bytes(let d): try d.write(to: to)
            case .entry(let name):
                if zip == nil { zip = try ZipReader(url: file) }
                if let e = zip?[name] { try zip?.extract(e, to: to) }
            }
        }
    }

    private static let pictureEndings: Set<String> = ["jpg", "jpeg", "png", "gif", "webp", "bmp", "tif", "tiff", "heic", "jp2", "avif"]

    private static func unpackComic(_ b: Book, _ url: URL, _ folder: URL, _ say: Say) throws {
        let dir = folder.appendingPathComponent("pictures", isDirectory: true)
        if let there = try? FileManager.default.contentsOfDirectory(atPath: dir.path), !there.isEmpty { return }
        say("Unpacking the pages", nil)
        let tmp = folder.appendingPathComponent("unpacked", isDirectory: true)
        try? FileManager.default.removeItem(at: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let got = try ArchiveReader.extract(url, to: tmp) { pictureEndings.contains(($0 as NSString).pathExtension.lowercased()) }
        guard !got.isEmpty else { throw BookProblem.empty }
        let files = Dictionary(got.map { ($0.name, $0.file) }, uniquingKeysWith: { a, _ in a })
        let ready = folder.appendingPathComponent("pictures.tmp", isDirectory: true)
        try? FileManager.default.removeItem(at: ready)
        try FileManager.default.createDirectory(at: ready, withIntermediateDirectories: true)
        for (i, name) in ArchiveReader.inReadingOrder(Array(files.keys)).enumerated() {
            if let f = files[name] { try FileManager.default.moveItem(at: f, to: ready.appendingPathComponent(String(format: "%05d.jpg", i + 1))) }
        }
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.moveItem(at: ready, to: dir)
    }

    /// A packed book (a ZIP, RAR or 7z with one ebook in it) becomes that book.
    private static func unpacked(_ book: Book, _ folder: URL) throws -> Book? {
        let url = folder.appendingPathComponent(book.file)
        guard let names = try? ArchiveReader.names(url), !names.isEmpty else { return nil }
        let endings = ["epub", "azw3", "mobi", "azw", "pdf", "fb2", "djvu", "djv", "docx", "odt", "rtf", "chm", "doc", "cbz", "cbr", "txt", "html", "htm", "prc", "pdb"]
        // The best format first, and of that the first file.
        let found = endings.lazy.compactMap { e in names.first { ($0 as NSString).pathExtension.lowercased() == e } }.first
        guard let found else {
            if names.contains(where: { pictureEndings.contains(($0 as NSString).pathExtension.lowercased()) }) {
                var b = book
                b.format = .comic
                return b
            }
            return nil
        }
        let tmp = folder.appendingPathComponent("unpacked", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard let got = try ArchiveReader.extract(url, to: tmp, where: { $0 == found }).first else { return nil }
        var b = book
        b.file = "original." + (found as NSString).pathExtension.lowercased()
        let to = folder.appendingPathComponent(b.file)
        try? FileManager.default.removeItem(at: to)
        try FileManager.default.moveItem(at: got.file, to: to)
        if to != url { try? FileManager.default.removeItem(at: url) }
        b.title = Library.titleFrom((found as NSString).lastPathComponent)
        b.format = BookReader.detect(url: to, name: (found as NSString).lastPathComponent)
        return b
    }
}
