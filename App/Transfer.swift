import Foundation

/// "Move between phones": the whole library as one file, to send with AirDrop or to keep in Files, and back. It holds
/// the books, their notes, the situations and the reminders, never the API key.
enum Transfer {
    struct Manifest: Codable {
        var app = "Enforcement"
        var form = 1
        var made = Date()
        var books = 0
        var situations = 0
    }

    struct Outcome { var books = 0; var updated = 0; var situations = 0 }

    static let ending = "enforcement"

    /// Packs the library. Runs off the main thread; `progress` counts files.
    static func pack(root: URL, books: Int, situations: Int, progress: @escaping @Sendable (Double) -> Void) throws -> URL {
        let out = Paths.scratch("library").appendingPathComponent("Enforcement \(Clock.format(Date(), "d MMM yyyy")).\(ending)")
        let zip = try ZipWriter(url: out)
        try zip.add(name: "manifest.json", bytes: Array(JSONEncoder().encode(Manifest(books: books, situations: situations))))
        let fm = FileManager.default
        let base = root.standardizedFileURL.path + "/"
        var files: [URL] = []
        if let walk = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let u as URL in walk {
                let path = u.standardizedFileURL.path
                // Runs in progress and half-read scans belong to this phone.
                if path.contains("/jobs/") || path.contains("/scan/") || path.contains("/unpacked/") { continue }
                if (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { files.append(u) }
            }
        }
        for (i, f) in files.enumerated() {
            try Task.checkCancellation()
            let path = f.standardizedFileURL.path
            guard path.hasPrefix(base) else { continue }
            try zip.add(name: "library/" + path.dropFirst(base.count), file: f)
            progress(Double(i + 1) / Double(max(1, files.count)))
        }
        try zip.close()
        return out
    }

    /// Whether a file is such a library.
    static func isLibrary(_ url: URL) -> Bool {
        if url.pathExtension.lowercased() == ending { return true }
        guard url.pathExtension.lowercased() == "zip", let z = try? ZipReader(url: url), let e = z["manifest.json"], let d = try? z.bytes(e) else { return false }
        return (try? JSONDecoder().decode(Manifest.self, from: Data(d)))?.app == "Enforcement"
    }

    /// Brings a library in. Books that are here already keep their file; whatever is missing here (an analysis, a
    /// Retention section, plans, answers) is added. Nothing here is thrown away.
    static func unpack(_ url: URL, into root: URL, progress: @escaping @Sendable (Double) -> Void) throws -> Outcome {
        let zip = try ZipReader(url: url)
        guard let m = zip["manifest.json"], let manifest = try? JSONDecoder().decode(Manifest.self, from: Data(try zip.bytes(m))), manifest.app == "Enforcement" else {
            throw BookProblem.unsupported("This is not a library from Enforcement.")
        }
        guard manifest.form == 1 else { throw BookProblem.unsupported("This library comes from a newer version of Enforcement. Update this copy first.") }
        let tmp = Paths.scratch("incoming")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let fm = FileManager.default
        let entries = zip.entries.filter { $0.name.hasPrefix("library/") && !$0.name.hasSuffix("/") }
        for (i, e) in entries.enumerated() {
            try Task.checkCancellation()
            guard let safe = ZipReader.safe(e.name) else { continue }
            let to = tmp.appendingPathComponent(safe)
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try zip.extract(e, to: to)
            progress(Double(i + 1) / Double(max(1, entries.count)) * 0.9)
        }
        var out = Outcome()
        let from = tmp.appendingPathComponent("library")
        try fm.createDirectory(at: root.appendingPathComponent("books"), withIntermediateDirectories: true)
        for id in (try? fm.contentsOfDirectory(atPath: from.appendingPathComponent("books").path)) ?? [] {
            let there = from.appendingPathComponent("books/" + id), here = root.appendingPathComponent("books/" + id)
            guard Library.read(Book.self, from: there.appendingPathComponent("book.json")) != nil else { continue }
            if !fm.fileExists(atPath: here.appendingPathComponent("book.json").path) {
                try? fm.removeItem(at: here)
                try fm.moveItem(at: there, to: here)
                out.books += 1
            } else {
                let a = Library.read(BookNotes.self, from: here.appendingPathComponent("notes.json")) ?? BookNotes()
                let b = Library.read(BookNotes.self, from: there.appendingPathComponent("notes.json")) ?? BookNotes()
                let both = merged(a, b)
                if both != a {
                    try write(both, here.appendingPathComponent("notes.json"))
                    out.updated += 1
                }
                for f in (try? fm.contentsOfDirectory(atPath: there.path)) ?? [] where f.hasPrefix("hits-") {
                    let to = here.appendingPathComponent(f)
                    if !fm.fileExists(atPath: to.path) { try? fm.moveItem(at: there.appendingPathComponent(f), to: to) }
                }
            }
        }
        let mine = Library.read([Situation].self, from: root.appendingPathComponent("situations.json")) ?? []
        let theirs = Library.read([Situation].self, from: from.appendingPathComponent("situations.json")) ?? []
        let situations = merged(mine, theirs)
        out.situations = situations.count - mine.count
        try write(situations, root.appendingPathComponent("situations.json"))
        let r = merged(Library.read([Reminder].self, from: root.appendingPathComponent("reminders.json")) ?? [],
                       Library.read([Reminder].self, from: from.appendingPathComponent("reminders.json")) ?? [])
        try write(r, root.appendingPathComponent("reminders.json"))
        progress(1)
        return out
    }

    private static func write<T: Encodable>(_ v: T, _ url: URL) throws {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        try e.encode(v).write(to: url, options: .atomic)
    }

    // MARK: Merging

    static func merged(_ a: BookNotes, _ b: BookNotes) -> BookNotes {
        var out = a
        if a.parts.isEmpty { out.parts = b.parts }
        if a.report == nil { out.report = b.report }
        if let x = a.retention, let y = b.retention {
            // The one that was made or practised last.
            let px = x.results.last?.at ?? x.made, py = y.results.last?.at ?? y.made
            if py > px { out.retention = y }
        } else if a.retention == nil {
            out.retention = b.retention
        }
        let known = Set(a.chat.map { $0.id })
        out.chat = (a.chat + b.chat.filter { !known.contains($0.id) }).sorted { $0.at < $1.at }
        return out
    }

    static func merged(_ a: [Situation], _ b: [Situation]) -> [Situation] {
        var out = a
        for s in b {
            if let i = out.firstIndex(where: { $0.id == s.id }) {
                let known = Set(out[i].rounds.map { $0.id })
                let new = s.rounds.filter { !known.contains($0.id) }
                if !new.isEmpty { out[i].rounds = (out[i].rounds + new).sorted { $0.made < $1.made } }
            } else {
                out.append(s)
            }
        }
        return out
    }

    static func merged(_ a: [Reminder], _ b: [Reminder]) -> [Reminder] {
        var out = a
        for r in b {
            if let i = out.firstIndex(where: { $0.id == r.id }) {
                for c in r.checks where !out[i].checks.contains(c) { out[i].checks.append(c) }
                out[i].checks.sort { $0.at < $1.at }
            } else {
                out.append(r)
            }
        }
        return out
    }
}
