// swift tests/make_pdfs.swift <folder>: made-up PDFs for the simulator check: one with text, one that is only pictures
// of pages (a scan), one that needs a password, and a comic archive of two drawn pages.
import AppKit
import CoreText
import Foundation

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let lines = [
    "The harbour master counted the boats before he counted the storm.",
    "A question asked in the morning costs less than an answer given at night.",
    "Whoever keeps the rope dry keeps the choice.",
    "She wrote down what the wind had done, not what she wished it had done.",
    "Three lamps were enough, because everybody knew which one to watch.",
]

func text(_ n: Int) -> NSAttributedString {
    let body = (0..<7).map { k in (0..<4).map { lines[(n + k + $0) % lines.count] }.joined(separator: " ") }.joined(separator: "\n")
    let s = NSMutableAttributedString(string: n % 4 == 0 ? "Chapter \(n / 4 + 1)\n" : "", attributes: [.font: NSFont.boldSystemFont(ofSize: 22)])
    let p = NSMutableParagraphStyle()
    p.paragraphSpacing = 9
    p.lineSpacing = 3
    s.append(NSAttributedString(string: body, attributes: [.font: NSFont(name: "Georgia", size: 13)!, .paragraphStyle: p]))
    return s
}

func draw(_ n: Int, in c: CGContext, _ box: CGRect) {
    let f = CTFramesetterCreateWithAttributedString(text(n))
    let path = CGPath(rect: box.insetBy(dx: 60, dy: 70), transform: nil)
    CTFrameDraw(CTFramesetterCreateFrame(f, CFRange(), path, nil), c)
    let head = CTLineCreateWithAttributedString(NSAttributedString(string: "THE HARBOUR MASTER", attributes: [.font: NSFont.systemFont(ofSize: 9)]))
    c.textPosition = CGPoint(x: 60, y: box.height - 40)
    CTLineDraw(head, c)
    let foot = CTLineCreateWithAttributedString(NSAttributedString(string: "\(n + 1)", attributes: [.font: NSFont.systemFont(ofSize: 10)]))
    c.textPosition = CGPoint(x: box.width / 2, y: 36)
    CTLineDraw(foot, c)
}

func picture(_ n: Int, _ box: CGRect, _ scale: CGFloat) -> CGImage {
    let c = CGContext(data: nil, width: Int(box.width * scale), height: Int(box.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.setFillColor(CGColor(red: 0.96, green: 0.94, blue: 0.88, alpha: 1))
    c.fill(CGRect(x: 0, y: 0, width: box.width * scale, height: box.height * scale))
    c.scaleBy(x: scale, y: scale)
    c.rotate(by: 0.006)
    draw(n, in: c, box)
    return c.makeImage()!
}

func pdf(_ name: String, pages: Int, scanned: Bool, password: String? = nil) {
    var box = CGRect(x: 0, y: 0, width: 420, height: 595)
    var info: [CFString: Any] = [kCGPDFContextTitle: scanned ? "A Scan" : "The Harbour Master", kCGPDFContextAuthor: "Ida Lund"]
    if let password {
        info[kCGPDFContextUserPassword] = password
        info[kCGPDFContextOwnerPassword] = password + "-owner"
    }
    let c = CGContext(folder.appendingPathComponent(name) as CFURL, mediaBox: &box, info as CFDictionary)!
    for n in 0..<pages {
        c.beginPDFPage(nil)
        if scanned { c.draw(picture(n, box, 2.6), in: box) } else { draw(n, in: c, box) }
        c.endPDFPage()
    }
    c.closePDF()
}

pdf("text.pdf", pages: 16, scanned: false)
pdf("scanned.pdf", pages: 3, scanned: true)
pdf("locked.pdf", pages: 3, scanned: false, password: "harbour")

let box = CGRect(x: 0, y: 0, width: 420, height: 595)
let comic = folder.appendingPathComponent("comic")
try! FileManager.default.createDirectory(at: comic, withIntermediateDirectories: true)
for n in 0..<2 {
    let rep = NSBitmapImageRep(cgImage: picture(n + 5, box, 2.6))
    let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])!
    try! jpeg.write(to: comic.appendingPathComponent("p\(n + 1).jpg"))
    if n == 0 { try! jpeg.write(to: folder.appendingPathComponent("page.jpg")) }
}
let zip = Process()
zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
zip.arguments = ["-qr", "../comic.cbz", "."]
zip.currentDirectoryURL = comic
try! zip.run()
zip.waitUntilExit()
try! FileManager.default.removeItem(at: comic)
