import CoreGraphics
import Foundation
import Vision
import BookNative

// Checks the DjVu, CHM and archive readers against the books that tests/fixtures_native.sh makes.
@main
struct NativeTest {
    static var failures = 0
    static var checks = 0

    static func check(_ ok: Bool, _ what: String) {
        checks += 1
        if !ok { failures += 1 }
        print((ok ? "  ok    " : "  FAIL  ") + what)
    }

    static func recognised(_ image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
    }

    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        func at(_ name: String) -> URL { folder.appendingPathComponent(name) }
        func there(_ name: String) -> Bool { FileManager.default.fileExists(atPath: at(name).path) }

        print("DjVu")
        let book = try DjvuFile(url: at("book.djvu"))
        check(book.pageCount == 2, "two pages in the bundle")
        let lines = book.text(0) ?? []
        check(lines.first == "Strike while the iron is hot.", "first line of the hidden text: \(lines)")
        check(lines.contains("Never answer"), "words of a line joined with a space")
        check(lines.contains(""), "a gap between the paragraphs")
        check(lines.last == "A second paragraph with é.", "letters beyond ASCII")
        check(book.text(1) == nil, "no text layer on the second page")
        check(book.text(7) == nil && book.image(7, longSide: 500) == nil, "a page that does not exist")
        check(book.chapters.map { "\($0.title)@\($0.page)" } == ["Of Timing@0", "Of Patience@1", "Supplies@1"], "contents: \(book.chapters)")
        let first = book.image(0, longSide: 1600)
        check(first != nil && first!.width == 1131 && first!.height == 1600 && first!.bitsPerPixel == 8, "black-and-white page, grey, 1131 x 1600: \(first.map { "\($0.width) x \($0.height), \($0.bitsPerPixel) bits" } ?? "none")")
        if let first {
            let text = recognised(first)
            check(text.contains("Strike while the iron is hot"), "the picture reads the right way up: \(text)")
        }
        let second = book.image(1, longSide: 9000)
        check(second != nil && second!.width == 1240 && second!.bitsPerPixel == 24, "colour page in RGB, not blown up")
        if let second {
            let text = recognised(second)
            check(text.contains("patience wins"), "the colour page reads: \(text)")
            let data = second.dataProvider!.data! as Data
            let p = 1300 * second.bytesPerRow + 400 * 3
            check(data[p] > 150 && data[p + 1] < 90 && data[p + 2] < 90, "its red box is red (\(data[p]), \(data[p + 1]), \(data[p + 2]))")
        }
        check((try? DjvuFile(url: at("bitonal.djvu")))?.pageCount == 1, "a single-page file")
        DispatchQueue.concurrentPerform(iterations: 12) { n in
            _ = book.text(n % 2)
            _ = book.image(n % 2, longSide: 300)
        }
        check(true, "asked from twelve threads at once")
        do { _ = try DjvuFile(url: at("comic.cbz")); check(false, "a ZIP is not a DjVu") } catch { check(error as? BookProblem == .damaged, "a ZIP is not a DjVu") }
        for name in ["cut.djvu"] + (0..<12).map({ "noise\($0).djvu" }) {
            if let d = try? DjvuFile(url: at(name)) {
                for n in 0..<min(d.pageCount, 4) { _ = d.text(n); _ = d.image(n, longSide: 800) }
                _ = d.chapters
            }
        }
        check(true, "thirteen damaged files opened without a crash")

        let entries = ChmReader.contents(of: "<OBJECT><param name=\"Name\" value=\"6\" screws\">\n<param name=\"Local\" value=\"a.htm\"></OBJECT>\n<OBJECT><param name=\"Name\" value=\"Nails\">\n<param name=\"Local\" value=\"b.htm\"></OBJECT>")
        print("CHM")
        check(entries.contains { $0.title == "Nails" && $0.path == "b.htm" }, "a stray quotation mark in the contents spoils one entry only: \(entries)")
        if there("book.chm") {
            let chm = try ChmReader.read(url: at("book.chm"), name: "book.chm")
            check(chm.title == "The Small Book of Ground", "title: \(chm.title ?? "none")")
            check(chm.sections.map(\.title) == ["1. Knowing the ground", "2. Choosing the hour", "Loose"], "pages in the order of the contents: \(chm.sections.map(\.title))")
            let all = chm.sections.flatMap(\.paragraphs).map(\.text).joined(separator: "\n")
            check(all.contains("Walk the field before you fight on it."), "text of a page")
            for name in ["cut.chm"] + (0..<12).map({ "noise\($0).chm" }) { _ = try? ChmReader.read(url: at(name), name: name) }
            check(true, "thirteen damaged files opened without a crash")
            let circle = try ChmReader.read(url: at("circle.chm"), name: "circle.chm")
            check(circle.sections.count == 3, "a directory that runs in a circle comes to an end")
        } else {
            print("  --    no CHM could be made on the fixture machine")
        }
        do { _ = try ChmReader.read(url: at("comic.cbz"), name: "x.chm"); check(false, "a ZIP is not a CHM") } catch { check(error as? BookProblem == .damaged, "a ZIP is not a CHM") }

        print("Archives (\(String(cString: bn_archive_version())))")
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("native-\(ProcessInfo.processInfo.processIdentifier)")
        for name in ["comic.cbt", "comic.7z", "comic.cbz", "comic5.rar", "comic4.rar", "solid5.rar"] {
            guard there(name) else { print("  --    \(name) could not be made on the fixture machine"); continue }
            do {
                let pages = ArchiveReader.inReadingOrder(try ArchiveReader.names(at(name)).filter { $0.hasSuffix(".png") })
                check(pages.map { ($0 as NSString).lastPathComponent } == ["page1.png", "page2.png", "page10.png"], "\(name): \(pages)")
                let got = try ArchiveReader.extract(at(name), to: temporary.appendingPathComponent(name)) { $0.hasSuffix(".png") }
                let whole = got.allSatisfy { f in CGDataProvider(url: f.file as CFURL).flatMap { CGImage(pngDataProviderSource: $0, decode: nil, shouldInterpolate: false, intent: .defaultIntent) }?.width == 200 }
                check(got.count == 3 && whole, "\(name): three whole pictures unpacked")
                let other = try ArchiveReader.names(at(name)).filter { $0.contains("Übung Глава 第1話") }
                check(other.count == 1, "\(name): a name beyond ASCII survives")
            } catch { check(false, "\(name): \(error)") }
        }
        if there("solid4.rar") {
            do {
                let got = try ArchiveReader.extract(at("solid4.rar"), to: temporary.appendingPathComponent("solid4")) { $0.hasSuffix(".png") }
                check(got.count == 3, "solid4.rar: unpacked")
            } catch {
                // An old RAR packed "solid" is beyond the system's libarchive; the reader has to say that, not "damaged".
                if case .unsupported(let why)? = error as? BookProblem { check(true, "solid4.rar is refused with the true reason: \(why)") } else { check(false, "solid4.rar: \(error)") }
            }
        }
        let evil = try ArchiveReader.extract(at("evil.tar"), to: temporary.appendingPathComponent("evil")) { _ in true }
        check(evil.count == 1 && evil[0].file.path.hasPrefix(temporary.path) && evil[0].name.contains(".."), "a name with ../ stays in the folder: \(evil.map(\.name))")
        for name in ["locked.rar", "hidden.rar", "locked4.rar"] where there(name) {
            do { _ = try ArchiveReader.extract(at(name), to: temporary.appendingPathComponent(name)) { _ in true }; check(false, "\(name): the password is noticed") }
            catch { check(error as? BookProblem == .needsPassword, "\(name): the password is noticed (\(error))") }
        }
        do { _ = try ArchiveReader.names(at("cut.7z")); check(false, "a cut 7z is refused") } catch { check(error as? BookProblem == .damaged, "a cut 7z is refused") }
        try? FileManager.default.removeItem(at: temporary)

        print("\(checks) checks, \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
