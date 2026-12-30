import Foundation
import os
import SwiftUI
import UIKit

/// Test hooks, off unless Library/Caches/en-diag exists in the app's container when the app starts.
/// enforcement://_diag/<command>?<args> (or lines in Library/Caches/en-diag-cmd); results in Library/Caches/en-diag.log.
/// Where that folder is out of reach (a phone without a jailbreak), a developer launch with ENFORCEMENT_DIAG=1 turns
/// them on too: the hooks are then given in ENFORCEMENT_DIAG_STEPS ("demo?tab=library|wait?s=2|open?kind=book"), and the
/// log also goes to the app's output and the system log.
/// `demo` shows an invented library in a folder of its own; nothing here logs the owner's books, situations or key
/// (counts and kinds only).
enum Diag {
    static var enabled = false
    private static let logURL = Paths.caches.appendingPathComponent("en-diag.log")
    private static let cmdURL = Paths.caches.appendingPathComponent("en-diag-cmd")
    private static let q = DispatchQueue(label: "en.diag")
    private static var aloud = false
    private static let system = Logger(subsystem: "com.cobradarsh.enforcement", category: "diag")
    private static var timer: Timer?

    static func setup() {
        let env = ProcessInfo.processInfo.environment
        aloud = env["ENFORCEMENT_DIAG"] == "1"
        enabled = aloud || FileManager.default.fileExists(atPath: Paths.caches.appendingPathComponent("en-diag").path)
        guard enabled else { return }
        // The output may be a pipe whose reader has gone.
        if aloud { signal(SIGPIPE, SIG_IGN) }
        log("launch \(Bundle.main.version) (\(Bundle.main.build)) ios=\(UIDevice.current.systemVersion) home=\(NSHomeDirectory())")
        let nc = NotificationCenter.default
        _ = nc.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            log("memory warning footprint=\(footprintMB()) MB")
        }
        _ = nc.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { _ in log("will terminate") }
        installCrashLog()
        // Command file: the app takes the file (deletes it) and runs each line, so the sender can see it was read.
        DispatchQueue.main.async {
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
                guard let s = try? String(contentsOf: cmdURL, encoding: .utf8) else { return }
                try? FileManager.default.removeItem(at: cmdURL)
                for line in s.split(separator: "\n").map({ String($0).trimmed }) where !line.isEmpty {
                    if let u = URL(string: "enforcement://_diag/" + line) { Task { @MainActor in handle(u) } }
                }
            }
        }
        if aloud, let steps = env["ENFORCEMENT_DIAG_STEPS"] { Task { @MainActor in await run(steps) } }
    }

    /// Hooks handed over at launch, one after the other; "wait?s=2" waits.
    @MainActor
    private static func run(_ steps: String) async {
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        for s in steps.split(separator: "|").map({ String($0).trimmed }) where !s.isEmpty {
            guard let u = URL(string: "enforcement://_diag/" + s) else { log("not a step: \(s)"); continue }
            if u.path == "/wait" {
                let given = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "s" }?.value
                try? await Task.sleep(nanoseconds: UInt64((Double(given ?? "") ?? 1) * 1_000_000_000))
            } else {
                handle(u)
            }
        }
        log("steps done")
    }

    /// The app's memory footprint (what the system's memory limit counts), in MB.
    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
    }

    // A crash signal writes one line to the log (with nothing but `write`, the one thing safe to do there) and
    // then ends the app as it would have.
    private static var crashFD: Int32 = -1
    private static var crashLine: UnsafeMutablePointer<UInt8>?
    private static var crashLength = 0

    private static func installCrashLog() {
        let text = Array("---------------------- CRASH signal 00\n".utf8)
        crashFD = open(logURL.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard crashFD >= 0 else { return }
        let line = UnsafeMutablePointer<UInt8>.allocate(capacity: text.count)
        line.initialize(from: text, count: text.count)
        crashLine = line
        crashLength = text.count
        for sig in [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE] {
            signal(sig) { s in
                if let b = Diag.crashLine, Diag.crashFD >= 0 {
                    b[Diag.crashLength - 3] = UInt8(48 + (s / 10) % 10)
                    b[Diag.crashLength - 2] = UInt8(48 + s % 10)
                    _ = write(Diag.crashFD, b, Diag.crashLength)
                }
                signal(s, SIG_DFL)
                raise(s)
            }
        }
    }

    static func log(_ s: String) {
        guard enabled else { return }
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
        if aloud {
            fputs(line, stdout)
            fflush(stdout)
            system.notice("\(s, privacy: .public)")
        }
        q.async {
            if let h = try? FileHandle(forWritingTo: logURL) {
                h.seekToEndOfFile()
                h.write(line.data(using: .utf8)!)
                try? h.close()
            } else {
                try? line.data(using: .utf8)!.write(to: logURL)
            }
        }
    }

    @MainActor
    static func handle(_ url: URL) {
        guard enabled else { return }
        let c = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let cmd = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var a: [String: String] = [:]
        for i in c?.queryItems ?? [] { a[i.name] = i.value ?? "" }
        let library = Library.shared
        let engine = Engine.shared
        let router = Router.shared
        let i = Int(a["index"] ?? "0") ?? 0
        /// The book a hook is about: by its place in the library.
        let book = library.books[safe: i]
        switch cmd {
        case "state":
            // Counts only.
            let notes = library.books.map { library.notes($0.id) }
            log("state demo=\(library.demo) books=\(library.books.count) ready=\(library.books.filter { $0.ready }.count) pages=\(library.books.map { $0.pages }) formats=\(library.books.map { $0.format.rawValue }) reports=\(notes.filter { $0.report != nil }.count) concepts=\(notes.map { $0.report?.concepts.count ?? 0 }) retention=\(notes.map { $0.retention?.pictures.count ?? 0 }) drawn=\(notes.map { $0.retention?.pictures.filter { $0.svg != nil }.count ?? 0 }) situations=\(library.situations.count) rounds=\(library.situations.map { $0.rounds.count }) reminders=\(library.reminders.count) on=\(library.reminders.filter { $0.on }.count) jobs=\(engine.jobs.map { "\($0.state.rawValue):\($0.current?.rawValue ?? "-"):\($0.got.count)/\($0.ranges.count)" }) importing=\(library.imports.count) key=\(library.hasKey) theme=\(library.themeID) tab=\(router.tab.rawValue) spend=\(String(format: "%.4f", library.spentThisMonth))")
        case "book":
            guard let b = book else { log("book: none at \(i)"); return }
            let n = library.notes(b.id)
            let quotes = (n.report?.concepts ?? []).filter { !$0.quote.isEmpty }
            log("book \(i) format=\(b.format.rawValue) ready=\(b.ready) pages=\(b.pages) words=\(b.words) tokens=\(b.tokens) sections=\(b.sections.count) ocr=\(b.ocrPages) counted=\(b.countedPages) cover=\(b.cover) parts=\(n.parts.count) chapters=\(n.report?.chapters.count ?? 0) concepts=\(n.report?.concepts.count ?? 0) quotes=\(quotes.filter { $0.checked }.count)/\(quotes.count) pictures=\(n.retention?.pictures.count ?? 0) drawn=\(n.retention?.pictures.filter { $0.svg != nil }.count ?? 0) chat=\(n.chat.count)")
            if library.demo { log("book title: \(b.title) / \(b.author ?? "-") / \(b.sections.prefix(4).map { "\($0.first) \($0.title)" })") }
        case "plan":
            guard let s = library.situations[safe: i], let p = s.rounds.last?.plan else { log("plan: none at \(i)"); return }
            log("plan \(i) rounds=\(s.rounds.count) moves=\(p.moves.count) checked=\(p.moves.filter { $0.checked }.count) timed=\(p.moves.filter { $0.offset != nil }.count) avoid=\(p.avoid.count) cue=\(p.cue.lines.count) fit=\(p.fit) review=\(p.review != nil) missing=\(p.missing.count) others=\(p.others?.count ?? 0)")
        case "keystate":
            let key = library.testKey ?? Secrets.get(Keychain.claudeKey) ?? ""
            log("key test=\(library.testKey != nil) kind=\(key.isEmpty ? "none" : ClaudeKey.kind(key)) length=\(key.count) place=\(Secrets.place(Keychain.claudeKey)) header=\(Pref.d.bool(forKey: Pref.keyHeader))")
        case "secretcheck":
            // Both places a key can be kept, tried with a made-up value under another name (the real key is not touched).
            let account = "diag-check"
            Keychain.set("probe-1", for: account)
            let keychain = Keychain.get(account) == "probe-1"
            Keychain.set(nil, for: account)
            let stored = Secrets.set("probe-2", for: account)
            let back = Secrets.get(account) == "probe-2"
            let place = Secrets.place(account)
            Secrets.set(nil, for: account)
            log("secretcheck keychain=\(keychain) stored=\(stored) readback=\(back) place=\(place) cleared=\(Secrets.place(account) == "none")")
        case "checkkey":
            Task { log("checkkey: " + (await library.checkKey())) }
        case "demo":
            let started = Date()
            if a["on"] == "0" {
                library.use(root: Paths.library)
            } else {
                Demo.write(to: Paths.demo, empty: a["empty"] == "1")
                library.use(root: Paths.demo)
            }
            engine.load()
            router.home()
            router.tab = MainTab(rawValue: a["tab"] ?? "library") ?? .library
            log("demo \(library.demo) books=\(library.books.count) in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
        case "tab":
            router.tab = MainTab(rawValue: a["name"] ?? "library") ?? .library
            log("tab \(router.tab.rawValue)")
        case "open":
            switch a["kind"] ?? "book" {
            case "situation":
                guard let s = library.situations[safe: i] else { log("open: no situation at \(i)"); return }
                router.show(.situation(s.id))
            case "retention":
                guard let b = book else { return }
                router.show(.retention(b.id))
            case "ask":
                guard let b = book else { return }
                router.show(.ask(b.id))
            case "reader":
                guard let b = book else { return }
                router.cover = .reader(book: b.id, page: Int(a["page"] ?? "1") ?? 1, quote: a["quote"] ?? "")
            case "cue":
                guard let s = library.situations[safe: i] else { return }
                router.cover = .cue(s.id)
            case "test":
                guard let b = book else { return }
                router.cover = .test(b.id)
            default:
                guard let b = book else { log("open: no book at \(i)"); return }
                router.show(.book(b.id))
            }
            log("open \(a["kind"] ?? "book") \(i)")
        case "sheet":
            guard let b = book else { return }
            let s = library.situations.first
            switch a["name"] ?? "run" {
            case "situation": router.sheet = .newSituation(book: nil, text: a["text"] ?? "")
            case "plan": if let s { router.sheet = .run(RunTarget(kind: .plan, book: s.book, situation: s.id)) }
            case "outcome": if let s { router.sheet = .outcome(s.id) }
            case "another": if let s = library.situations[safe: Int(a["s"] ?? "0") ?? 0] { router.sheet = .another(s.id) }
            case "enforce": if let s { router.sheet = .enforce(s.id) }
            case "remind": if let s, let m = s.rounds.last?.plan.moves.first { router.sheet = .remind(situation: s.id, move: m.id) }
            case "looks": router.sheet = .looks
            default: router.sheet = .run(RunTarget(kind: .book, book: b.id))
            }
            log("sheet \(a["name"] ?? "run")")
        case "dismiss":
            router.sheet = nil
            router.cover = nil
            log("dismiss")
        case "scroll":
            router.scroll(to: a["to"] ?? "top")
            log("scroll \(a["to"] ?? "top")")
        case "theme":
            let id = a["id"] ?? Palette.defaultID
            if Palette.all.contains(where: { $0.id == id }) { library.themeID = id }
            log("theme \(library.themeID)")
        case "turn":
            Pref.d.set(a["how"] ?? "", forKey: Pref.turn)
            log("turn \(a["how"] ?? "")")
        case "import":
            // A made-up file (tests only): from the app's Caches folder, by name.
            let u = Paths.caches.appendingPathComponent(a["file"] ?? "")
            guard library.demo, FileManager.default.fileExists(atPath: u.path) else { log("import: demo data and a file in Caches are needed"); return }
            let ids = library.add(files: [u])
            log("import started \(ids.count) format=\(ids.first.flatMap { library.book($0)?.format.rawValue } ?? "-")")
        case "scan":
            // A page drawn here and read back with the phone's own text recognition.
            guard library.demo else { log("scan: demo data is needed"); return }
            let n = Int(a["n"] ?? "2") ?? 2
            let id = library.add(pictures: (0..<n).compactMap { Demo.photographedPage($0)?.jpegData(compressionQuality: 0.85) })
            log("scan started \(id != nil)")
        case "analyse":
            guard library.demo, let b = book else { log("analyse: demo data is needed"); return }
            var sid: String?
            if let text = a["situation"] {
                let s = Situation(book: b.id, text: text, goal: "", at: Date().addingTimeInterval(2 * 86_400))
                library.add(s)
                sid = s.id
            }
            var steps: [Job.Step] = [.read, .report]
            if sid != nil { steps.append(.plan) }
            if a["retention"] != "0" { steps += [.retention, .draw] }
            engine.start(Job(book: b.id, situation: sid, steps: steps, reader: a["reader"] ?? ClaudeModel.default, writer: a["writer"] ?? ClaudeModel.default))
            log("analyse started steps=\(steps.map { $0.rawValue })")
        case "review":
            guard library.demo, let s = library.situations[safe: i] else { return }
            var j = Job(book: s.book, situation: s.id, steps: [.review], reader: ClaudeModel.default, writer: ClaudeModel.default)
            j.outcome = a["text"] ?? "I waited too long and then talked too much."
            engine.start(j)
            log("review started")
        case "books":
            guard library.demo, let s = library.situations[safe: i], let r = s.rounds.last else { log("books: demo data is needed"); return }
            engine.suggestBooks(s.id, round: r.id)
            log("books asked for, fit=\(r.plan.fit) others=\(r.plan.others?.count ?? 0)")
        case "stop":
            if let j = engine.jobs.first { engine.stop(j.id) }
            log("stop")
        case "resume":
            if let j = engine.jobs.first { engine.resume(j.id) }
            log("resume")
        case "ask":
            guard library.demo, let b = book else { log("ask: demo data is needed"); return }
            engine.ask(b.id, a["text"] ?? "When should I stay silent?")
            log("ask started")
        case "enforceall":
            guard library.demo, let s = library.situations[safe: i], let p = s.rounds.last?.plan else { return }
            for m in p.moves { library.set(Times.reminder(m, s, at: Times.of(m, event: s.at ?? Date().addingTimeInterval(86_400)), old: nil)) }
            log("enforced \(library.reminders.count)")
        case "pack":
            guard library.demo else { log("pack: demo data is needed"); return }
            library.flush()
            let root = library.root
            let (books, situations) = (library.books.count, library.situations.count)
            Task {
                do {
                    let u = try await Task.detached { try Transfer.pack(root: root, books: books, situations: situations) { _ in } }.value
                    let size = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0
                    let other = Paths.scratch("other")
                    let o = try await Task.detached { try Transfer.unpack(u, into: other) { _ in } }.value
                    log("pack \(size / 1024) KB, unpacked books=\(o.books) situations=\(o.situations)")
                } catch { log("pack failed: \(error)") }
            }
        case "progress":
            // A run on screen without one (demo data only), for pictures of it.
            guard library.demo, let b = book else { return }
            engine.pretend(b.id, on: a["on"] != "0")
            log("progress \(a["on"] != "0")")
        case "setkey":
            library.testKey = (a["value"] ?? "").isEmpty ? nil : a["value"]
            library.objectWillChange.send()
            log("setkey test=\(library.testKey != nil)")
        case "base":
            library.apiBase = (a["url"] ?? "").isEmpty ? nil : a["url"]
            log("base \(library.apiBase ?? "default")")
        case "estimate":
            guard let b = book else { return }
            let parts = max(1, Int((Double(b.tokens) / Double(Reading.partTokens)).rounded(.up)))
            for m in ClaudeModel.all.prefix(3) {
                let r = Estimate.Run(pages: b.tokens, parts: parts, report: true, plan: true, retention: true, drawings: 8, reader: m.id, writer: m.id)
                log("estimate \(m.name) parts=\(parts) \(Estimate.dollars(Estimate.cost(r))) \(Estimate.time(Estimate.minutes(r)))")
            }
        case "icons":
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }.first { $0.isKeyWindow }?
                .rootViewController?.present(UIHostingController(rootView: Themed { IconGallery() }), animated: false)
            log("icons")
        case "close":
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
                .first { $0.isKeyWindow }?.rootViewController?.dismiss(animated: false)
            log("close")
        case "toast":
            library.say(a["text"] ?? "Saved")
            log("toast")
        case "machine":
            log("machine cores=\(ProcessInfo.processInfo.activeProcessorCount) memory=\(ProcessInfo.processInfo.physicalMemory / 1_048_576) MB screen=\(Int(UIScreen.main.nativeBounds.width))x\(Int(UIScreen.main.nativeBounds.height)) @\(Int(UIScreen.main.scale))x footprint=\(footprintMB()) MB")
        case "snapshot":
            snapshot(a["name"] ?? "snap")
        default:
            log("unknown command \(cmd)")
        }
    }

    /// A picture of the app's windows, for checking the layout on the real screen.
    @MainActor
    static func snapshot(_ name: String) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }.filter { !$0.isHidden }.sorted { $0.windowLevel.rawValue < $1.windowLevel.rawValue }
        guard let key = windows.first(where: { $0.isKeyWindow }) ?? windows.first else { log("snapshot: no window"); return }
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = true
        var drew = false
        let img = UIGraphicsImageRenderer(bounds: key.bounds, format: format).image { ctx in
            UIColor.black.setFill()
            ctx.fill(key.bounds)
            for w in windows { drew = w.drawHierarchy(in: w.frame, afterScreenUpdates: true) || drew }
        }
        let u = Paths.caches.appendingPathComponent("en-snap-\(name).png")
        try? img.pngData()?.write(to: u)
        log("snapshot \(u.lastPathComponent) \(Int(key.bounds.width))x\(Int(key.bounds.height)) drew=\(drew)")
    }
}
