import Foundation
import Compression

/// Numbers out of a byte array. Reading outside the bytes gives 0; the readers check with `has` where it matters.
extension Array where Element == UInt8 {
    func has(_ at: Int, _ length: Int) -> Bool { at >= 0 && length >= 0 && length <= count && at <= count - length }

    /// Big-endian (Palm and Kindle files).
    func u16(_ at: Int) -> Int { has(at, 2) ? Int(self[at]) << 8 | Int(self[at + 1]) : 0 }
    func u32(_ at: Int) -> Int { has(at, 4) ? u16(at) << 16 | u16(at + 2) : 0 }

    /// Little-endian (ZIP files).
    func le16(_ at: Int) -> Int { has(at, 2) ? Int(self[at + 1]) << 8 | Int(self[at]) : 0 }
    func le32(_ at: Int) -> Int { has(at, 4) ? le16(at + 2) << 16 | le16(at) : 0 }
    func le64(_ at: Int) -> Int {
        guard has(at, 8) else { return 0 }
        let high = le32(at + 4)
        return high > 0x7FFF_FFFF ? Int.max : high << 32 | le32(at)
    }

    func hasASCII(_ at: Int, _ text: String) -> Bool {
        let t = Array(text.utf8)
        guard has(at, t.count) else { return false }
        for i in 0..<t.count where self[at + i] != t[i] { return false }
        return true
    }

    func starts(_ text: String) -> Bool { hasASCII(0, text) }

    /// Where `text` first appears at or after `from`, or nil.
    func find(_ text: String, from: Int = 0, to end: Int? = nil) -> Int? {
        let t = Array(text.utf8)
        let last = Swift.min(end ?? count, count) - t.count
        guard let first = t.first, from >= 0, last >= from else { return nil }
        var i = from
        while i <= last {
            if self[i] == first {
                var k = 1
                while k < t.count && self[i + k] == t[k] { k += 1 }
                if k == t.count { return i }
            }
            i += 1
        }
        return nil
    }

    /// Where `text` last appears, or nil.
    func findLast(_ text: String) -> Int? {
        let t = Array(text.utf8)
        guard !t.isEmpty, count >= t.count else { return nil }
        var i = count - t.count
        while i >= 0 {
            var k = 0
            while k < t.count && self[i + k] == t[k] { k += 1 }
            if k == t.count { return i }
            i -= 1
        }
        return nil
    }

    func slice(_ at: Int, _ length: Int) -> [UInt8] {
        guard has(at, length) else { return [] }
        return Array(self[at..<(at + length)])
    }
}

/// Turning bytes into text when the file does not say, or says it wrong.
enum Encodings {
    static let latin = String.Encoding.windowsCP1252

    /// The charset a byte-order mark announces, and how many bytes it takes.
    static func bom(_ b: [UInt8]) -> (String.Encoding, Int)? {
        if b.count >= 3, b[0] == 0xEF, b[1] == 0xBB, b[2] == 0xBF { return (.utf8, 3) }
        if b.count >= 2, b[0] == 0xFF, b[1] == 0xFE { return (.utf16LittleEndian, 2) }
        if b.count >= 2, b[0] == 0xFE, b[1] == 0xFF { return (.utf16BigEndian, 2) }
        return nil
    }

    /// Byte-order mark first, then the declared charset, then UTF-8 if the bytes are valid, then Windows-1252.
    static func decode(_ b: [UInt8], declared: String.Encoding? = nil) -> String {
        if let (encoding, skip) = bom(b) {
            let rest = Array(b[skip...])
            return String(bytes: rest, encoding: encoding) ?? String(decoding: rest, as: UTF8.self)
        }
        if let declared, declared != .utf8, let s = String(bytes: b, encoding: declared) { return s }
        if let s = String(bytes: b, encoding: .utf8) { return s }
        if declared == .utf8 { return String(decoding: b, as: UTF8.self) }
        return windows1252(b)
    }

    /// Windows-1252 with its five unassigned bytes let through, so that it reads any file.
    static func windows1252(_ b: [UInt8]) -> String {
        if let s = String(bytes: b, encoding: latin) { return s }
        var out = String.UnicodeScalarView()
        for c in b { out.append(scalar1252(c)) }
        return String(out)
    }

    static let high1252: [UInt32] = [
        0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
        0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
        0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
        0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
    ]

    static func scalar1252(_ c: UInt8) -> Unicode.Scalar {
        if c >= 0x80 && c < 0xA0 { return Unicode.Scalar(high1252[Int(c) - 0x80]) ?? " " }
        return Unicode.Scalar(c)
    }

    /// The bytes as UTF-8, whatever they were written in: the markup reader works on UTF-8 bytes only.
    static func utf8(_ b: [UInt8], declared: String.Encoding? = nil) -> [UInt8] {
        if let (encoding, skip) = bom(b), encoding == .utf8 { return Array(b[skip...]) }
        if bom(b) == nil, declared == nil || declared == .utf8 {
            if String(bytes: b, encoding: .utf8) != nil { return b }
            // Mostly UTF-8 with a few broken bytes, or an old page that never said it is Windows-1252.
            if declared == .utf8 { return Array(String(decoding: b, as: UTF8.self).utf8) }
        }
        return Array(decode(b, declared: declared).utf8)
    }

    /// The charset an XML declaration or an HTML <meta> names near the top.
    static func declared(in b: [UInt8]) -> String.Encoding? {
        let top = String(decoding: b.prefix(4096), as: UTF8.self).lowercased()
        for key in ["encoding=", "charset="] {
            guard let r = top.range(of: key) else { continue }
            if key == "encoding=", !top[..<r.lowerBound].contains("<?xml") { continue }
            let rest = top[r.upperBound...].drop { $0 == "\"" || $0 == "'" || $0 == " " }
            let name = String(rest.prefix { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == ":" || $0 == "-" })
            if let e = named(name) { return e }
        }
        return nil
    }

    static func named(_ name: String) -> String.Encoding? {
        guard !name.isEmpty else { return nil }
        // An ISO-8859-1 page is read as Windows-1252, as every browser does.
        if ["iso-8859-1", "latin1", "latin-1", "us-ascii", "ascii", "windows-1252"].contains(name.lowercased()) { return latin }
        if ["utf-8", "utf8"].contains(name.lowercased()) { return .utf8 }
        let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        guard cf != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }

    /// A Windows code page number, as RTF and Kindle files write it.
    static func codePage(_ number: Int) -> String.Encoding {
        if number == 65001 { return .utf8 }
        if number == 1252 { return latin }
        if number == 10000 { return .macOSRoman }
        guard number > 0, number < 100_000 else { return latin }
        let cf = CFStringConvertWindowsCodepageToEncoding(UInt32(number))
        guard cf != kCFStringEncodingInvalidId else { return latin }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }

    private static let fontPages: [Int: Int] = [
        77: 10000, 128: 932, 129: 949, 134: 936, 136: 950, 161: 1253, 162: 1254, 163: 1258,
        177: 1255, 178: 1256, 186: 1257, 204: 1251, 222: 874, 238: 1250,
    ]

    /// The code page behind a font's "character set" number in RTF; nil when it just means the document's own.
    static func fontCharset(_ number: Int) -> String.Encoding? { fontPages[number].map(codePage) }

    /// Good enough to call the first bytes of a file text.
    static func looksLikeText(_ head: [UInt8]) -> Bool {
        guard !head.isEmpty else { return false }
        if bom(head) != nil { return true }
        var controls = 0
        for c in head {
            if c == 0 { return false }
            if c < 32 && c != 9 && c != 10 && c != 12 && c != 13 && c != 27 { controls += 1 }
        }
        return controls * 50 <= head.count
    }
}

/// Raw deflate, the packing inside ZIP files.
enum Deflate {
    /// Unpacks `packed`; stops with an error rather than let one entry fill the memory.
    static func inflate(_ packed: [UInt8], expected: Int, limit: Int) throws -> [UInt8] {
        if packed.isEmpty { return [] }
        var out: [UInt8] = []
        out.reserveCapacity(min(max(expected, 1024), limit))
        var given = false
        try inflate(next: { () -> [UInt8]? in
            if given { return nil }
            given = true
            return packed
        }, write: { piece in
            if out.count + piece.count > limit { throw BookProblem.tooLarge }
            out.append(contentsOf: piece)
        })
        return out
    }

    /// Unpacks piece by piece: `next` hands over packed bytes (nil at the end), `write` takes what comes out.
    static func inflate(next: () throws -> [UInt8]?, write: (UnsafeBufferPointer<UInt8>) throws -> Void) throws {
        let size = 1 << 16
        let target = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        defer { target.deallocate() }
        let holder = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { holder.deallocate() }
        guard compression_stream_init(holder, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw BookProblem.damaged
        }
        defer { compression_stream_destroy(holder) }
        holder.pointee.src_size = 0
        holder.pointee.dst_ptr = target
        holder.pointee.dst_size = size
        var source: UnsafeMutablePointer<UInt8>?
        var room = 0
        defer { source?.deallocate() }
        var ended = false
        while true {
            if holder.pointee.src_size == 0 && !ended {
                if let piece = try next(), !piece.isEmpty {
                    if piece.count > room {
                        source?.deallocate()
                        source = UnsafeMutablePointer<UInt8>.allocate(capacity: piece.count)
                        room = piece.count
                    }
                    if let source {
                        piece.withUnsafeBufferPointer { p in
                            if let base = p.baseAddress { source.update(from: base, count: p.count) }
                        }
                        holder.pointee.src_ptr = UnsafePointer(source)
                        holder.pointee.src_size = piece.count
                    }
                } else {
                    ended = true
                }
            }
            let flags = ended ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
            let status = compression_stream_process(holder, flags)
            let made = size - holder.pointee.dst_size
            if made > 0 { try write(UnsafeBufferPointer(start: target, count: made)) }
            holder.pointee.dst_ptr = target
            holder.pointee.dst_size = size
            if status == COMPRESSION_STATUS_END { return }
            if status == COMPRESSION_STATUS_ERROR { throw BookProblem.damaged }
            // Nothing left to read, nothing came out and the stream did not end: the entry is cut short.
            if ended && made == 0 { throw BookProblem.damaged }
        }
    }

    /// Packed bytes, or nil when packing does not make them smaller.
    static func deflate(_ raw: [UInt8]) -> [UInt8]? {
        guard raw.count > 64 else { return nil }
        var out = [UInt8](repeating: 0, count: raw.count)
        let made = compression_encode_buffer(&out, raw.count, raw, raw.count, nil, COMPRESSION_ZLIB)
        guard made > 0, made < raw.count else { return nil }
        out.removeSubrange(made...)
        return out
    }
}

/// The checksum of ZIP entries.
struct CRC32 {
    private static let table: [UInt32] = {
        var t: [UInt32] = []
        for n in 0..<256 {
            var c = UInt32(n)
            for _ in 0..<8 {
                if c & 1 == 1 { c = 0xEDB8_8320 ^ (c >> 1) } else { c = c >> 1 }
            }
            t.append(c)
        }
        return t
    }()

    private var state: UInt32 = 0xFFFF_FFFF
    var value: UInt32 { state ^ 0xFFFF_FFFF }

    mutating func add(_ bytes: [UInt8]) {
        var c = state
        CRC32.table.withUnsafeBufferPointer { t in
            for b in bytes { c = t[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        }
        state = c
    }
}
