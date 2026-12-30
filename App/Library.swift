import Foundation
import SwiftUI
import UIKit

struct Toast: Equatable, Identifiable {
    var id = UUID()
    var text: String
}

/// How far the import of a book is.
struct ImportState: Equatable {
    var line: String
    var fraction: Double?
    var error: String?
    var needsPassword = false
}

/// The stored books with everything taken from them, the situations and the reminders. All of it is files in one
/// folder: each book has its own, with the original, the text by page, the cover and the notes.
@MainActor
final class Library: ObservableObject {
    static let shared = Library()

    @Published private(set) var books: [Book] = []
    @Published private(set) var situations: [Situation] = []
    @Published private(set) var reminders: [Reminder] = []
    @Published var imports: [String: ImportState] = [:]
    @Published var toast: Toast?
    @Published var hasKey = false
    @Published private(set) var spentThisMonth = 0.0
    @Published var themeID: String = Pref.d.string(forKey: Pref.theme) ?? Palette.defaultID {
        didSet {
            Pref.d.set(themeID, forKey: Pref.theme)
            Theme.current = Theme(palette)
        }
    }

    /// Where the data is: the owner's library, or the invented one of the test hooks.
    private(set) var root = Paths.library
    var demo: Bool { root != Paths.library }
    private var noteCache: [String: BookNotes] = [:]
    private var pageCache: [(id: String, pages: [BookPage])] = []
    private var importing: [String: Task<Void, Never>] = [:]
    private nonisolated static let disk = DispatchQueue(label: "enforcement.disk", qos: .utility)

    /// Test hooks only.
    var testKey: String?
    var apiBase: String?

    var palette: Palette { Palette.named(themeID) }

    init() {
        load()
        hasKey = (Secrets.get(Keychain.claudeKey) ?? "").isEmpty == false
        spentThisMonth = Self.spend()[Self.month()] ?? 0
        ClaudeClient.useKeyHeader = Pref.d.bool(forKey: Pref.keyHeader)
    }

    // MARK: Files

    func folder(_ id: String) -> URL { root.appendingPathComponent("books/" + id, isDirectory: true) }
    func original(_ b: Book) -> URL { folder(b.id).appendingPathComponent(b.file) }
    func coverURL(_ id: String) -> URL { folder(id).appendingPathComponent("cover.jpg") }

    private nonisolated static func write<T: Encodable>(_ value: T, to url: URL) {
        disk.async {
            let e = JSONEncoder()
            e.dateEncodingStrategy = .secondsSince1970
            guard let d = try? e.encode(value) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: url, options: .atomic)
        }
    }

    nonisolated static func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        let e = JSONDecoder()
        e.dateDecodingStrategy = .secondsSince1970
        return try? e.decode(type, from: d)
    }

    /// Waits until everything handed over is on the disk.
    func flush() { Self.disk.sync {} }

    private func load() {
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("books"), withIntermediateDirectories: true)
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("books").path)) ?? []
        books = ids.compactMap { Self.read(Book.self, from: root.appendingPathComponent("books/\($0)/book.json")) }
            .sorted { $0.added > $1.added }
        situations = (Self.read([Situation].self, from: root.appendingPathComponent("situations.json")) ?? []).sorted { $0.created > $1.created }
        reminders = Self.read([Reminder].self, from: root.appendingPathComponent("reminders.json")) ?? []
        noteCache = [:]
        pageCache = []
    }

    /// Switches to another library folder (the test hooks' invented one) and back.
    func use(root new: URL) {
        flush()
        for t in importing.values { t.cancel() }
        importing = [:]
        imports = [:]
        root = new
        load()
    }

    /// After a library file was brought in.
    func reload() {
        flush()
        load()
    }

    // MARK: Books

    func book(_ id: String) -> Book? { books.first { $0.id == id } }

    func update(_ id: String, _ change: (inout Book) -> Void) {
        guard let i = books.firstIndex(where: { $0.id == id }) else { return }
        change(&books[i])
        Self.write(books[i], to: folder(id).appendingPathComponent("book.json"))
    }

    func delete(book id: String) {
        importing[id]?.cancel()
        importing[id] = nil
        imports[id] = nil
        Engine.shared.drop(book: id)
        let dead = situations.filter { $0.book == id }.map { $0.id }
        situations.removeAll { $0.book == id }
        reminders.removeAll { $0.book == id }
        books.removeAll { $0.id == id }
        noteCache[id] = nil
        pageCache.removeAll { $0.id == id }
        saveSituations()
        saveReminders()
        let f = folder(id)
        Self.disk.async { try? FileManager.default.removeItem(at: f) }
        Secrets.set(nil, for: PdfReader.account(id))
        if !dead.isEmpty { Reminders.refresh(self) }
    }

    func notes(_ id: String) -> BookNotes {
        if let n = noteCache[id] { return n }
        let n = Self.read(BookNotes.self, from: folder(id).appendingPathComponent("notes.json")) ?? BookNotes()
        noteCache[id] = n
        return n
    }

    func updateNotes(_ id: String, _ change: (inout BookNotes) -> Void) {
        var n = notes(id)
        change(&n)
        objectWillChange.send()
        noteCache[id] = n
        Self.write(n, to: folder(id).appendingPathComponent("notes.json"))
    }

    /// The text by page. Read off the main thread; the last books used stay in memory.
    func pages(_ id: String) async -> [BookPage] {
        if let hit = pageCache.first(where: { $0.id == id }) { return hit.pages }
        let url = folder(id).appendingPathComponent("pages.json")
        let pages = await Task.detached(priority: .userInitiated) { Library.read([BookPage].self, from: url) ?? [] }.value
        keep(pages, id)
        return pages
    }

    private func keep(_ pages: [BookPage], _ id: String) {
        pageCache.removeAll { $0.id == id }
        pageCache.insert((id, pages), at: 0)
        if pageCache.count > 2 { pageCache.removeLast() }
    }

    func forgetPages() { pageCache = [] }

    // MARK: Import

    /// Takes files from the picker, from another app or from the test hooks.
    func add(files: [URL]) -> [String] {
        var ids: [String] = []
        let pictures = files.filter { BookReader.detect(url: $0, name: $0.lastPathComponent) == .pictures }
        if !pictures.isEmpty {
            // Pictures chosen together are the pages of one thing.
            if let id = add(pictureFiles: pictures) { ids.append(id) } else { say("The picture could not be read.") }
        }
        for u in files where !pictures.contains(u) {
            let open = u.startAccessingSecurityScopedResource()
            defer { if open { u.stopAccessingSecurityScopedResource() } }
            let name = u.lastPathComponent
            let format = BookReader.detect(url: u, name: name)
            let ext = u.pathExtension.isEmpty ? "bin" : u.pathExtension.lowercased()
            let b = Book(title: Self.titleFrom(name), format: format, file: "original." + ext)
            do {
                try FileManager.default.createDirectory(at: folder(b.id), withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: u, to: folder(b.id).appendingPathComponent(b.file))
            } catch {
                say("The file could not be copied: \(error.localizedDescription)")
                try? FileManager.default.removeItem(at: folder(b.id))
                continue
            }
            Paths.dropCopy(u)
            begin(b)
            ids.append(b.id)
        }
        return ids
    }

    /// Photos or scanned pages, in order.
    func add(pictures: [Data]) -> String? {
        guard !pictures.isEmpty else { return nil }
        let b = Book(title: Self.pictureTitle(pictures.count), format: .pictures, file: "pictures/0001.jpg")
        let dir = folder(b.id).appendingPathComponent("pictures", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (i, d) in pictures.enumerated() {
            try? d.write(to: dir.appendingPathComponent(String(format: "%04d.jpg", i + 1)))
        }
        begin(b)
        return b.id
    }

    /// Pictures in files, by their names. They are copied one by one: hundreds of photos would not fit in memory.
    func add(pictureFiles: [URL]) -> String? {
        let sorted = pictureFiles.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var b = Book(title: "", format: .pictures, file: "pictures/0001.jpg")
        let dir = folder(b.id).appendingPathComponent("pictures", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var n = 0
        for u in sorted {
            let open = u.startAccessingSecurityScopedResource()
            defer { if open { u.stopAccessingSecurityScopedResource() } }
            if (try? FileManager.default.copyItem(at: u, to: dir.appendingPathComponent(String(format: "%04d.jpg", n + 1)))) != nil { n += 1 }
            Paths.dropCopy(u)
        }
        guard n > 0 else {
            try? FileManager.default.removeItem(at: folder(b.id))
            return nil
        }
        b.title = Self.pictureTitle(n)
        begin(b)
        return b.id
    }

    nonisolated static func pictureTitle(_ n: Int) -> String {
        (n == 1 ? "Picture" : "\(n) pictures") + " of " + Clock.format(Date(), "d MMM, h:mm a")
    }

    nonisolated static func titleFrom(_ name: String) -> String {
        let base = (name as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ")
        let t = base.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmed
        return t.isEmpty ? "Untitled" : t
    }

    private func begin(_ b: Book) {
        books.insert(b, at: 0)
        Self.write(b, to: folder(b.id).appendingPathComponent("book.json"))
        runImport(b.id, password: nil)
    }

    func runImport(_ id: String, password: String?) {
        guard importing[id] == nil, let b = book(id) else { return }
        imports[id] = ImportState(line: "Opening the file", fraction: nil)
        let dir = folder(id)
        importing[id] = Task {
            let time = BackgroundTime("import", shown: .init(title: "Reading your book in", subtitle: "Turning pages into text", expected: 60))
            Engine.shared.awake()
            do {
                let (done, pages) = try await Importer.run(book: b, folder: dir, password: password) { line, fraction in
                    Task { @MainActor in
                        guard self.imports[id] != nil else { return }
                        self.imports[id] = ImportState(line: line, fraction: fraction)
                        if let f = fraction { time.reached(f) }
                    }
                }
                try Task.checkCancellation()
                let url = dir.appendingPathComponent("pages.json")
                Self.write(pages, to: url)
                keep(pages, id)
                update(id) {
                    $0 = done
                    $0.ready = true
                }
                imports[id] = nil
                time.end()
                Diag.log("import done format=\(done.format.rawValue) pages=\(done.pages) words=\(done.words) sections=\(done.sections.count) ocr=\(done.ocrPages) counted=\(done.countedPages) cover=\(done.cover)")
                Router.shared.imported(id)
            } catch is CancellationError {
                time.end(ok: false)
            } catch {
                let problem = error as? BookProblem
                imports[id] = ImportState(line: "", fraction: nil, error: error.localizedDescription, needsPassword: problem == .needsPassword)
                time.end(ok: false)
                Diag.log("import failed: \(error)")
            }
            importing[id] = nil
            Engine.shared.awake()
        }
    }

    /// Imports that were cut short (the app was closed) go on where they stopped.
    func resumeImports() {
        for b in books where !b.ready && importing[b.id] == nil && imports[b.id]?.error == nil { runImport(b.id, password: nil) }
    }

    var isImporting: Bool { !importing.isEmpty }

    // MARK: Situations

    func situation(_ id: String) -> Situation? { situations.first { $0.id == id } }
    func situations(of book: String) -> [Situation] { situations.filter { $0.book == book } }

    func add(_ s: Situation) {
        situations.insert(s, at: 0)
        saveSituations()
    }

    func updateSituation(_ id: String, _ change: (inout Situation) -> Void) {
        guard let i = situations.firstIndex(where: { $0.id == id }) else { return }
        change(&situations[i])
        saveSituations()
    }

    func delete(situation id: String) {
        guard let s = situation(id) else { return }
        Engine.shared.drop(situation: id)
        situations.removeAll { $0.id == id }
        reminders.removeAll { $0.situation == id }
        saveSituations()
        saveReminders()
        Reminders.refresh(self)
        let f = hitsURL(s.book, id)
        Self.disk.async { try? FileManager.default.removeItem(at: f) }
    }

    private func saveSituations() { Self.write(situations, to: root.appendingPathComponent("situations.json")) }

    private func hitsURL(_ book: String, _ situation: String) -> URL { folder(book).appendingPathComponent("hits-\(situation).json") }

    /// What the thorough reading found for a situation, kept for the next round.
    func hits(_ s: Situation) -> [PartNotes] { Self.read([PartNotes].self, from: hitsURL(s.book, s.id)) ?? [] }
    func save(hits: [PartNotes], for s: Situation) { Self.write(hits, to: hitsURL(s.book, s.id)) }

    // MARK: Reminders

    func set(_ r: Reminder) {
        if let i = reminders.firstIndex(where: { $0.id == r.id }) { reminders[i] = r } else { reminders.append(r) }
        saveReminders()
        Reminders.refresh(self)
    }

    func remove(reminder id: String) {
        reminders.removeAll { $0.id == id }
        saveReminders()
        Reminders.refresh(self)
    }

    func answer(_ id: String, _ a: Reminder.Answer, at: Date = Date()) {
        guard let i = reminders.firstIndex(where: { $0.id == id }) else { return }
        reminders[i].checks.append(.init(at: at, answer: a))
        if reminders[i].repeats == "once" { reminders[i].on = false }
        saveReminders()
        Reminders.refresh(self)
    }

    private func saveReminders() { Self.write(reminders, to: root.appendingPathComponent("reminders.json")) }

    // MARK: Key and spending

    var key: String { testKey ?? (demo ? "" : Secrets.get(Keychain.claudeKey) ?? "") }

    func setKey(_ pasted: String) -> String? {
        guard let k = ClaudeKey.clean(pasted) else { return nil }
        guard Secrets.set(k, for: Keychain.claudeKey) else { return nil }
        hasKey = true
        return ClaudeKey.kind(k)
    }

    func removeKey() {
        Secrets.set(nil, for: Keychain.claudeKey)
        hasKey = false
    }

    func client(_ model: String) -> ClaudeClient {
        var c = ClaudeConfig(key: key, workspace: Pref.d.string(forKey: Pref.workspace) ?? "", model: model)
        if let b = apiBase { c.base = b }
        return ClaudeClient(config: c, session: Self.session)
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.waitsForConnectivity = true
        c.timeoutIntervalForRequest = 180
        c.timeoutIntervalForResource = 3600
        c.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: c)
    }()

    func checkKey() async -> String {
        let r = await client(ClaudeModel.default).check()
        if !demo { Pref.d.set(ClaudeClient.useKeyHeader, forKey: Pref.keyHeader) }
        switch r {
        case .success(let s): return s
        case .failure(let e): return e.localizedDescription
        }
    }

    private static func month() -> String { Clock.format(Date(), "yyyy-MM") }
    private static func spend() -> [String: Double] { (Pref.d.dictionary(forKey: Pref.spend) as? [String: Double]) ?? [:] }

    func spent(_ v: Double) {
        guard v > 0, !demo else { return }
        var all = Self.spend()
        all[Self.month(), default: 0] += v
        Pref.d.set(all, forKey: Pref.spend)
        spentThisMonth = all[Self.month()] ?? 0
    }

    func say(_ text: String) { toast = Toast(text: text) }
}
