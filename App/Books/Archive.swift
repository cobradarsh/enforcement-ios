import Foundation
import BookNative

/// RAR, 7z, TAR and ZIP files: comics (CBR, CB7, CBT, CBZ), and books that come packed.
enum ArchiveReader {
    /// Everything taken out of one archive together; a small file can claim to hold far more.
    private static let sizeLimit = 2 << 30

    /// The files inside, in the order they are stored.
    static func names(_ url: URL) throws -> [String] {
        var out: [String] = []
        try walk(url) { name, _, _ in
            out.append(name)
        }
        return out
    }

    /// Unpacks the files that `wanted` picks. Each gets a name of our own in `folder` (a number and its extension),
    /// so nothing in the archive can choose where it is written.
    static func extract(_ url: URL, to folder: URL, where wanted: (String) -> Bool) throws -> [(name: String, file: URL)] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var out: [(name: String, file: URL)] = []
        var total = 0
        let size = 1 << 18
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        defer { buffer.deallocate() }
        try walk(url) { name, locked, archive in
            guard wanted(name) else { return }
            if locked { throw BookProblem.needsPassword }
            let ending = (name as NSString).pathExtension.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
            let file = folder.appendingPathComponent(String(format: "%05d", out.count + 1) + (ending.isEmpty ? "" : "." + ending.prefix(8)))
            guard FileManager.default.createFile(atPath: file.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            while true {
                let got = bn_archive_read(archive, buffer, size)
                if got == 0 { break }
                guard got > 0 else { throw problem(got) }
                total += got
                guard total <= sizeLimit else { throw BookProblem.tooLarge }
                try handle.write(contentsOf: Data(bytesNoCopy: buffer, count: got, deallocator: .none))
            }
            out.append((name: name, file: file))
        }
        return out
    }

    /// The order a reader expects: page2 before page10, and the pages of one folder together.
    static func inReadingOrder(_ names: [String]) -> [String] {
        names.sorted { a, b in
            let order = a.compare(b, options: [.numeric, .caseInsensitive, .diacriticInsensitive])
            return order == .orderedSame ? a < b : order == .orderedAscending
        }
    }

    private static func problem(_ code: Int) -> BookProblem {
        switch code {
        case -2: return .needsPassword
        case -3: return .unsupported("This archive is packed in a way that cannot be unpacked here. Unpack it on a computer and send it as a ZIP.")
        default: return .damaged
        }
    }

    private static func walk(_ url: URL, _ visit: (String, Bool, OpaquePointer) throws -> Void) throws {
        guard bn_archive_version()[0] != 0 else { throw BookProblem.unsupported("This device cannot unpack \(url.pathExtension.uppercased()) files.") }
        let opened = url.withUnsafeFileSystemRepresentation { path in path.flatMap { bn_archive_open($0) } }
        guard let archive = opened else { throw BookProblem.damaged }
        defer { bn_archive_close(archive) }
        while true {
            var name: UnsafePointer<CChar>?
            var isFile: Int32 = 0, locked: Int32 = 0
            switch bn_archive_next(archive, &name, &isFile, &locked) {
            case 1:
                guard isFile != 0, let name else { continue }
                let path = String(cString: name).replacingOccurrences(of: "\\", with: "/")
                // What a Mac adds to a ZIP is not part of the book.
                if path.hasPrefix("__MACOSX/") || (path as NSString).lastPathComponent.hasPrefix("._") { continue }
                try visit(path, locked != 0, archive)
            case 0: return
            case let code: throw problem(Int(code))
            }
        }
    }
}
