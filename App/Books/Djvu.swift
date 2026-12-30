import CoreGraphics
import Foundation
import BookNative

/// A DjVu book: scanned pages, most of them with the recognised text hidden behind the picture.
final class DjvuFile {
    let pageCount: Int
    private let file: OpaquePointer
    // The decoder answers one caller at a time.
    private let lock = NSLock()

    init(url: URL) throws {
        let opened = url.withUnsafeFileSystemRepresentation { path in path.flatMap { bn_djvu_open($0) } }
        guard let opened else { throw BookProblem.damaged }
        file = opened
        pageCount = Int(bn_djvu_pages(opened))
    }

    deinit { bn_djvu_close(file) }

    /// The lines of a page's hidden text, with an empty string between blocks; nil when the page has none.
    /// Pages count from 0.
    func text(_ page: Int) -> [String]? {
        lock.lock()
        defer { lock.unlock() }
        guard let c = bn_djvu_text(file, Int32(clamping: page)) else { return nil }
        defer { bn_free(c) }
        var lines: [String] = []
        for raw in String(cString: c).split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
            if line.isEmpty && (lines.last ?? "").isEmpty { continue }
            lines.append(line)
        }
        while lines.last == "" { lines.removeLast() }
        return lines.isEmpty ? nil : lines
    }

    /// The page as a picture whose longer side is at most `longSide` pixels (never larger than the scan itself).
    func image(_ page: Int, longSide: Int) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        var width: Int32 = 0, height: Int32 = 0, channels: Int32 = 0
        guard let pixels = bn_djvu_render(file, Int32(clamping: page), Int32(clamping: longSide), &width, &height, &channels) else { return nil }
        let row = Int(width) * Int(channels)
        let length = row * Int(height)
        guard let provider = CGDataProvider(dataInfo: nil, data: pixels, size: length,
                                            releaseData: { _, data, _ in bn_free(UnsafeMutableRawPointer(mutating: data)) }) else {
            bn_free(pixels)
            return nil
        }
        return CGImage(width: Int(width), height: Int(height), bitsPerComponent: 8, bitsPerPixel: 8 * Int(channels),
                       bytesPerRow: row, space: channels == 1 ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }

    /// The table of contents, when the file has one. Pages count from 0.
    var chapters: [(title: String, page: Int)] {
        lock.lock()
        defer { lock.unlock() }
        guard let c = bn_djvu_outline(file) else { return [] }
        defer { bn_free(c) }
        var out: [(title: String, page: Int)] = []
        for line in String(cString: c).split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2, let page = Int(parts[0]), page < pageCount else { continue }
            let title = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { out.append((title: title, page: page)) }
        }
        return out
    }
}
