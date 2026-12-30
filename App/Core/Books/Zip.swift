import Foundation

/// Reads a ZIP file (EPUB, DOCX, a moved library …). Entries are read one at a time from the file, so the pictures of
/// a large book never enter memory.
final class ZipReader {
    struct Entry: Equatable {
        let name: String
        let size: Int
        let packed: Int
        let method: Int
        let encrypted: Bool
        /// Where the entry's local header stands.
        let offset: Int
    }

    let entries: [Entry]
    private let file: FileHandle
    private let length: Int
    private var exact: [String: Int] = [:]
    private var anyCase: [String: Int] = [:]

    init(url: URL) throws {
        guard let handle = try? FileHandle(forReadingFrom: url) else { throw BookProblem.damaged }
        file = handle
        let end = (try? handle.seekToEnd()) ?? 0
        length = Int(clamping: end)
        entries = try ZipReader.directory(handle, length: length)
        for (i, e) in entries.enumerated() {
            if exact[e.name] == nil { exact[e.name] = i }
            let lower = e.name.lowercased()
            if anyCase[lower] == nil { anyCase[lower] = i }
        }
    }

    deinit { try? file.close() }

    /// The entry of that name; some books refer to their files in a different letter case than the ZIP stores.
    subscript(name: String) -> Entry? {
        if let i = exact[name] { return entries[i] }
        if let i = anyCase[name.lowercased()] { return entries[i] }
        return nil
    }

    func bytes(_ e: Entry, limit: Int = 64 << 20) throws -> [UInt8] {
        if e.encrypted { throw BookProblem.needsPassword }
        guard e.size <= limit else { throw BookProblem.tooLarge }
        let start = try dataStart(e)
        guard start + e.packed <= length else { throw BookProblem.damaged }
        let packed = try ZipReader.read(file, at: start, count: e.packed)
        if e.method == 0 { return packed }
        guard e.method == 8 else { throw BookProblem.unsupported("This file is packed in a way this app can't unpack.") }
        return try Deflate.inflate(packed, expected: e.size, limit: limit)
    }

    /// The first bytes of an entry, for telling what it is.
    func head(_ e: Entry, _ count: Int) -> [UInt8] {
        guard !e.encrypted, let start = try? dataStart(e) else { return [] }
        if e.method == 0 { return (try? ZipReader.read(file, at: start, count: min(count, e.packed))) ?? [] }
        guard e.method == 8, let packed = try? ZipReader.read(file, at: start, count: min(e.packed, count + 65_536)) else { return [] }
        var out: [UInt8] = []
        var given = false
        // The packed bytes stop short on purpose, so the unpacker ends with an error after it has given enough.
        try? Deflate.inflate(next: { () -> [UInt8]? in
            if given { return nil }
            given = true
            return packed
        }, write: { piece in
            out.append(contentsOf: piece)
            if out.count >= count { throw BookProblem.tooLarge }
        })
        return Array(out.prefix(count))
    }

    /// Writes an entry to a file, in pieces.
    func extract(_ e: Entry, to url: URL) throws {
        if e.encrypted { throw BookProblem.needsPassword }
        let start = try dataStart(e)
        guard start + e.packed <= length else { throw BookProblem.damaged }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let out = try? FileHandle(forWritingTo: url) else { throw BookProblem.damaged }
        defer { try? out.close() }
        var at = start
        let end = start + e.packed
        let piece = 1 << 20
        func next() throws -> [UInt8]? {
            if at >= end { return nil }
            let part = try ZipReader.read(file, at: at, count: min(piece, end - at))
            at += part.count
            return part
        }
        if e.method == 0 {
            while let part = try next() { try out.write(contentsOf: Data(part)) }
        } else if e.method == 8 {
            if e.packed == 0 { return }
            try Deflate.inflate(next: next, write: { p in try out.write(contentsOf: Data(p)) })
        } else {
            throw BookProblem.unsupported("This file is packed in a way this app can't unpack.")
        }
    }

    /// A name that stays inside the folder it is unpacked to, or nil ("../../x", "/etc/x").
    static func safe(_ name: String) -> String? {
        let parts = name.replacingOccurrences(of: "\\", with: "/").split(separator: "/", omittingEmptySubsequences: true)
        if name.hasPrefix("/") || parts.isEmpty { return nil }
        for p in parts where p == ".." || p == "." { return nil }
        return parts.joined(separator: "/")
    }

    // MARK: Inside the file

    private static func read(_ file: FileHandle, at: Int, count: Int) throws -> [UInt8] {
        if count == 0 { return [] }
        guard at >= 0, count > 0 else { throw BookProblem.damaged }
        do {
            try file.seek(toOffset: UInt64(at))
            guard let d = try file.read(upToCount: count), d.count == count else { throw BookProblem.damaged }
            return [UInt8](d)
        } catch {
            throw BookProblem.damaged
        }
    }

    private func dataStart(_ e: Entry) throws -> Int {
        let head = try ZipReader.read(file, at: e.offset, count: 30)
        guard head.le32(0) == 0x0403_4B50 else { throw BookProblem.damaged }
        return e.offset + 30 + head.le16(26) + head.le16(28)
    }

    private static func directory(_ file: FileHandle, length: Int) throws -> [Entry] {
        guard length >= 22 else { throw BookProblem.damaged }
        let tailLength = min(length, 65_557 + 20)
        let tailStart = length - tailLength
        let tail = try read(file, at: tailStart, count: tailLength)
        var at = tail.count - 22
        while at >= 0 && tail.le32(at) != 0x0605_4B50 { at -= 1 }
        guard at >= 0 else { throw BookProblem.damaged }
        var count = tail.le16(at + 10)
        var size = tail.le32(at + 12)
        var offset = tail.le32(at + 16)
        let end = tailStart + at
        if count == 0xFFFF || size == 0xFFFF_FFFF || offset == 0xFFFF_FFFF {
            // A large archive keeps the real numbers in a second record, found through a locator before this one.
            if at >= 20, tail.le32(at - 20) == 0x0706_4B50 {
                let big = try read(file, at: tail.le64(at - 20 + 8), count: 56)
                guard big.le32(0) == 0x0606_4B50 else { throw BookProblem.damaged }
                count = big.le64(32)
                size = big.le64(40)
                offset = big.le64(48)
            }
        }
        guard size >= 0, size <= 256 << 20, offset >= 0, offset < Int.max - size, size <= end else { throw BookProblem.damaged }
        // Bytes glued in front of the archive move every offset; the directory always ends where the end record starts.
        var shift = 0
        if offset + size > end || (try? read(file, at: offset, count: 4))?.le32(0) != 0x0201_4B50 {
            shift = end - size - offset
        }
        if count == 0 { return [] }
        let table = try read(file, at: offset + shift, count: size)
        var found: [Entry] = []
        found.reserveCapacity(min(count, 100_000))
        var i = 0
        while table.has(i, 46), table.le32(i) == 0x0201_4B50 {
            let flags = table.le16(i + 8)
            let method = table.le16(i + 10)
            var packed = table.le32(i + 20)
            var full = table.le32(i + 24)
            let nameLength = table.le16(i + 28)
            let extraLength = table.le16(i + 30)
            let commentLength = table.le16(i + 32)
            var local = table.le32(i + 42)
            guard table.has(i + 46, nameLength + extraLength) else { break }
            let raw = table.slice(i + 46, nameLength)
            if packed == 0xFFFF_FFFF || full == 0xFFFF_FFFF || local == 0xFFFF_FFFF {
                var x = i + 46 + nameLength
                let extraEnd = x + extraLength
                while x + 4 <= extraEnd {
                    let kind = table.le16(x)
                    let room = table.le16(x + 2)
                    if kind == 1 {
                        var v = x + 4
                        if full == 0xFFFF_FFFF { full = table.le64(v); v += 8 }
                        if packed == 0xFFFF_FFFF { packed = table.le64(v); v += 8 }
                        if local == 0xFFFF_FFFF { local = table.le64(v) }
                        break
                    }
                    x += 4 + room
                }
            }
            let name = String(bytes: raw, encoding: .utf8) ?? Encodings.windows1252(raw)
            if !name.hasSuffix("/"), packed >= 0, full >= 0, packed < Int.max, full < Int.max, local < Int.max - shift.magnitudeInt {
                found.append(Entry(name: name.replacingOccurrences(of: "\\", with: "/"), size: full, packed: packed,
                                   method: method, encrypted: flags & 1 != 0, offset: local + shift))
            }
            i += 46 + nameLength + extraLength + commentLength
        }
        return found
    }
}

private extension Int {
    var magnitudeInt: Int { self == Int.min ? Int.max : abs(self) }
}

/// Writes a ZIP file. Small texts are packed, files go in as they are (books and pictures are packed already).
final class ZipWriter {
    private struct Done {
        let name: [UInt8]
        let method: Int
        let crc: UInt32
        let packed: Int
        let size: Int
        let offset: Int
        let date: (Int, Int)
    }

    private let file: FileHandle
    private var done: [Done] = []
    private var at = 0
    private var closed = false

    init(url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: url) else { throw BookProblem.damaged }
        file = handle
    }

    deinit { if !closed { try? file.close() } }

    func add(name: String, bytes: [UInt8]) throws {
        var crc = CRC32()
        crc.add(bytes)
        let packed = Deflate.deflate(bytes)
        let body = packed ?? bytes
        let entry = Done(name: Array(name.utf8), method: packed == nil ? 0 : 8, crc: crc.value, packed: body.count,
                         size: bytes.count, offset: at, date: ZipWriter.now())
        try put(header(entry))
        try put(body)
        done.append(entry)
    }

    func add(name: String, file source: URL) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let size = Int(clamping: try input.seekToEnd())
        try input.seek(toOffset: 0)
        let raw = Array(name.utf8)
        let start = at
        let date = ZipWriter.now()
        // The checksum is only known at the end, so the header is written twice: empty first, then the real one.
        try put(header(Done(name: raw, method: 0, crc: 0, packed: size, size: size, offset: start, date: date)))
        var crc = CRC32()
        var written = 0
        while written < size {
            let count = try autoreleasepool { () -> Int in
                guard let piece = try input.read(upToCount: 1 << 20), !piece.isEmpty else { return 0 }
                let b = [UInt8](piece)
                crc.add(b)
                try put(b)
                return b.count
            }
            if count == 0 { break }
            written += count
        }
        guard written == size else { throw BookProblem.damaged }
        let entry = Done(name: raw, method: 0, crc: crc.value, packed: size, size: size, offset: start, date: date)
        try file.seek(toOffset: UInt64(start))
        try file.write(contentsOf: Data(header(entry)))
        try file.seek(toOffset: UInt64(at))
        done.append(entry)
    }

    func close() throws {
        guard !closed else { return }
        let start = at
        for e in done { try put(central(e)) }
        let size = at - start
        let big = done.count >= 0xFFFF || start >= 0xFFFF_FFFF || size >= 0xFFFF_FFFF
        if big {
            let record = at
            var r: [UInt8] = []
            r.put32(0x0606_4B50); r.put64(44); r.put16(45); r.put16(45); r.put32(0); r.put32(0)
            r.put64(done.count); r.put64(done.count); r.put64(size); r.put64(start)
            r.put32(0x0706_4B50); r.put32(0); r.put64(record); r.put32(1)
            try put(r)
        }
        var end: [UInt8] = []
        end.put32(0x0605_4B50); end.put16(0); end.put16(0)
        let count = big ? 0xFFFF : done.count
        end.put16(count); end.put16(count)
        end.put32(big ? 0xFFFF_FFFF : size)
        end.put32(big ? 0xFFFF_FFFF : start)
        end.put16(0)
        try put(end)
        closed = true
        try file.close()
    }

    private func put(_ bytes: [UInt8]) throws {
        if bytes.isEmpty { return }
        try file.write(contentsOf: Data(bytes))
        at += bytes.count
    }

    /// The numbers that don't fit into 32 bits, for the extra field of a header.
    private func header(_ e: Done) -> [UInt8] {
        let big = e.size >= 0xFFFF_FFFF || e.packed >= 0xFFFF_FFFF
        var h: [UInt8] = []
        h.put32(0x0403_4B50); h.put16(big ? 45 : 20); h.put16(0x0800); h.put16(e.method)
        h.put16(e.date.0); h.put16(e.date.1)
        h.put32(Int(e.crc))
        h.put32(big ? 0xFFFF_FFFF : e.packed); h.put32(big ? 0xFFFF_FFFF : e.size)
        h.put16(e.name.count); h.put16(big ? 20 : 0)
        h += e.name
        if big { h.put16(1); h.put16(16); h.put64(e.size); h.put64(e.packed) }
        return h
    }

    private func central(_ e: Done) -> [UInt8] {
        let bigSize = e.size >= 0xFFFF_FFFF || e.packed >= 0xFFFF_FFFF
        let bigPlace = e.offset >= 0xFFFF_FFFF
        var extra: [UInt8] = []
        if bigSize || bigPlace {
            var v: [UInt8] = []
            if bigSize { v.put64(e.size); v.put64(e.packed) }
            if bigPlace { v.put64(e.offset) }
            extra.put16(1); extra.put16(v.count)
            extra += v
        }
        var h: [UInt8] = []
        let version = extra.isEmpty ? 20 : 45
        h.put32(0x0201_4B50); h.put16(version); h.put16(version); h.put16(0x0800); h.put16(e.method)
        h.put16(e.date.0); h.put16(e.date.1)
        h.put32(Int(e.crc))
        h.put32(bigSize ? 0xFFFF_FFFF : e.packed); h.put32(bigSize ? 0xFFFF_FFFF : e.size)
        h.put16(e.name.count); h.put16(extra.count); h.put16(0); h.put16(0); h.put16(0); h.put32(0)
        h.put32(bigPlace ? 0xFFFF_FFFF : e.offset)
        h += e.name
        h += extra
        return h
    }

    /// Time and date as ZIP files write them.
    private static func now() -> (Int, Int) {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
        let time = (c.hour ?? 0) << 11 | (c.minute ?? 0) << 5 | (c.second ?? 0) / 2
        let year = max(0, (c.year ?? 1980) - 1980)
        let date = year << 9 | (c.month ?? 1) << 5 | (c.day ?? 1)
        return (time, date)
    }
}

private extension Array where Element == UInt8 {
    mutating func put16(_ v: Int) {
        append(UInt8(v & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
    }

    mutating func put32(_ v: Int) {
        put16(v & 0xFFFF)
        put16((v >> 16) & 0xFFFF)
    }

    mutating func put64(_ v: Int) {
        put32(v & 0xFFFF_FFFF)
        put32((v >> 32) & 0xFFFF_FFFF)
    }
}
