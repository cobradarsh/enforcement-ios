import CoreImage
import Foundation
import ImageIO
import UIKit
import Vision

/// What was read off one picture, kept on the disk page by page so that a long scan never starts over.
struct ScanPage: Codable {
    struct Line: Codable { var t: String; var x: Double; var y: Double; var w: Double; var h: Double; var s: Double }
    var lines: [Line] = []
    /// Nothing on it at all.
    var blank = false

    var sure: Double { lines.isEmpty ? 0 : lines.reduce(0) { $0 + $1.s } / Double(lines.count) }
    var characters: Int { lines.reduce(0) { $0 + $1.t.count } }

    /// Its picture says more than the text that came out: handwriting, a diagram, a bad scan.
    var picture: Bool { !blank && (characters < 60 || sure < 0.42) }

    var paragraphs: [RawParagraph] {
        Reflow.paragraphs(scan: lines.map { Reflow.Line(text: $0.t, x: $0.x, y: $0.y, w: $0.w, h: $0.h, sure: $0.s) })
    }
}

/// Text recognition with Apple's Vision, on the phone.
enum Ocr {
    /// The long side pages are rendered at: small print stays readable, a page takes under a second.
    static let longSide = 2_400

    static func read(_ image: CGImage) throws -> ScanPage {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        request.minimumTextHeight = 0.006
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        var page = ScanPage()
        for o in request.results ?? [] {
            guard let best = o.topCandidates(1).first else { continue }
            let b = o.boundingBox
            page.lines.append(.init(t: best.string, x: b.minX, y: 1 - b.maxY, w: b.width, h: b.height, s: Double(best.confidence)))
        }
        if page.lines.isEmpty { page.blank = isBlank(image) }
        return page
    }

    /// Whether a page is empty paper: nearly one tone all over.
    static func isBlank(_ image: CGImage) -> Bool {
        let side = 48
        var gray = [UInt8](repeating: 0, count: side * side)
        let ok = gray.withUnsafeMutableBytes { p -> Bool in
            guard let c = CGContext(data: p.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.setFillColor(gray: 1, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: side, height: side))
            c.interpolationQuality = .medium
            c.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard ok else { return false }
        let mean = gray.reduce(0.0) { $0 + Double($1) } / Double(gray.count)
        let spread = gray.reduce(0.0) { $0 + abs(Double($1) - mean) } / Double(gray.count)
        return spread < 3.5
    }
}

/// Pictures from files: upright, and never larger than asked for.
enum Pictures {
    static func image(_ url: URL, longSide: Int) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return image(s, longSide: longSide)
    }

    static func image(_ data: Data, longSide: Int) -> CGImage? {
        guard let s = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return image(s, longSide: longSide)
    }

    private static func image(_ s: CGImageSource, longSide: Int) -> CGImage? {
        let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                  kCGImageSourceThumbnailMaxPixelSize: longSide, kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(s, 0, o as CFDictionary)
    }

    static func jpeg(_ image: CGImage, quality: CGFloat = 0.8) -> Data? { UIImage(cgImage: image).jpegData(compressionQuality: quality) }

    static func scaled(_ image: CGImage, longSide: Int) -> CGImage {
        let long = max(image.width, image.height)
        guard long > longSide else { return image }
        let k = Double(longSide) / Double(long)
        let w = max(1, Int(Double(image.width) * k)), h = max(1, Int(Double(image.height) * k))
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        c.interpolationQuality = .high
        c.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage() ?? image
    }
}
