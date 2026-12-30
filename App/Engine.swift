import Foundation
import SwiftUI
import UIKit

/// One run: reading a book, making a plan, a retention section. It is saved after every step, so a run that was
/// interrupted goes on where it stopped and nothing is paid for twice.
struct Job: Codable, Identifiable, Equatable {
    enum Step: String, Codable { case read, report, plan, review, retention, draw }
    enum State: String, Codable { case running, stopped, done }

    var id: String = UUID().uuidString
    var book: String
    var situation: String?
    var steps: [Step]
    var step = 0
    var reader: String
    var writer: String
    var ranges: [PartRange] = []
    var got: [Int: PartNotes] = [:]
    /// What the user reported ("What happened?").
    var outcome: String = ""
    var state: State = .running
    var error: String?
    var spent = 0.0
    var started = Date()

    var current: Step? { steps[safe: step] }
}

/// What a running job shows.
struct JobLive: Equatable {
    var line = ""
    var fraction = 0.0
    var runsOn = false
}

/// How many requests may be under way at once. Starts gently (new keys are limited in how fast they may speed up),
/// opens up as answers come in, and closes again when the servers ask for a break.
actor Gate {
    private var limit = 2
    private var inside = 0
    private var line: [CheckedContinuation<Void, Never>] = []

    func enter() async {
        if inside < limit { inside += 1; return }
        await withCheckedContinuation { line.append($0) }
    }

    func leave(well: Bool) {
        inside -= 1
        if well { limit = min(5, limit + 1) }
        while inside < limit, !line.isEmpty {
            inside += 1
            line.removeFirst().resume()
        }
    }

    func calm() { limit = max(1, limit - 1) }
}

@MainActor
final class Engine: ObservableObject {
    static let shared = Engine()

    @Published private(set) var jobs: [Job] = []
    @Published private(set) var live: [String: JobLive] = [:]
    /// A question being answered, by book: the answer so far and what is being looked at.
    @Published private(set) var asking: [String: (text: String, line: String)] = [:]
    /// Plans that better books are being looked for (by the round's ID), with what Claude is doing.
    @Published private(set) var suggesting: [String: String] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    private var askTasks: [String: Task<Void, Never>] = [:]
    private let gate = Gate()
    private var library: Library { Library.shared }

    // MARK: Saving

    private var folder: URL { library.root.appendingPathComponent("jobs", isDirectory: true) }

    func load() {
        for t in tasks.values { t.cancel() }
        tasks = [:]
        live = [:]
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        jobs = names.compactMap { Library.read(Job.self, from: folder.appendingPathComponent($0)) }.filter { $0.state != .done }
            .sorted { $0.started > $1.started }
        for i in jobs.indices where jobs[i].state == .running {
            // The app was closed while it ran.
            jobs[i].state = .stopped
            jobs[i].error = jobs[i].error ?? "This was interrupted. Everything read so far is kept."
        }
    }

    private func save(_ j: Job) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(j.id + ".json")
        if j.state == .done {
            try? FileManager.default.removeItem(at: url)
        } else {
            let e = JSONEncoder()
            e.dateEncodingStrategy = .secondsSince1970
            try? e.encode(j).write(to: url, options: .atomic)
        }
    }

    private func change(_ id: String, _ f: (inout Job) -> Void) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        f(&jobs[i])
        save(jobs[i])
    }

    func job(book: String) -> Job? { jobs.first { $0.book == book && $0.situation == nil && $0.state != .done } }
    func job(situation: String) -> Job? { jobs.first { $0.situation == situation && $0.state != .done } }
    func anyJob(book: String) -> Job? { jobs.first { $0.book == book && $0.state != .done } }
    var busy: Bool { !tasks.isEmpty || !askTasks.isEmpty || !suggesting.isEmpty }

    /// The screen stays on while something is being read (it may be a long book).
    func awake() { UIApplication.shared.isIdleTimerDisabled = busy || library.isImporting }

    // MARK: Starting and stopping

    @discardableResult
    func start(_ job: Job) -> String {
        var j = job
        j.state = .running
        jobs.insert(j, at: 0)
        save(j)
        run(j.id)
        return j.id
    }

    func resume(_ id: String) {
        guard tasks[id] == nil, jobs.contains(where: { $0.id == id }) else { return }
        change(id) {
            $0.state = .running
            $0.error = nil
        }
        run(id)
    }

    func stop(_ id: String) {
        tasks[id]?.cancel()
        tasks[id] = nil
        change(id) {
            $0.state = .stopped
            $0.error = "Stopped. Everything read so far is kept."
        }
        live[id] = nil
        awake()
    }

    func discard(_ id: String) {
        tasks[id]?.cancel()
        tasks[id] = nil
        live[id] = nil
        jobs.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(id + ".json"))
        awake()
    }

    func drop(book: String) {
        for j in jobs where j.book == book { discard(j.id) }
        askTasks[book]?.cancel()
        askTasks[book] = nil
        asking[book] = nil
    }

    func drop(situation: String) { for j in jobs where j.situation == situation { discard(j.id) } }

    private func run(_ id: String) {
        guard let j = jobs.first(where: { $0.id == id }) else { return }
        live[id] = JobLive(line: "Starting", fraction: fraction(j))
        let shown = BackgroundTime.Shown(title: "Reading your book", subtitle: "Page by page", expected: 60 * minutes(j))
        tasks[id] = Task { [weak self] in
            guard let self else { return }
            let time = BackgroundTime("read", shown: shown, runsOn: { on in self.live[id]?.runsOn = on }, stop: { [weak self] in self?.stop(id) })
            var ok = false
            do {
                while let j = self.jobs.first(where: { $0.id == id }), let step = j.current {
                    try Task.checkCancellation()
                    try await self.perform(step, id, time)
                    self.change(id) { $0.step += 1 }
                }
                ok = true
                self.finished(id)
            } catch is CancellationError {
                // Stopped by the owner: `stop` has said so already.
            } catch {
                if !Task.isCancelled {
                    self.change(id) {
                        $0.state = .stopped
                        $0.error = error.localizedDescription
                    }
                    Diag.log("job failed: \(error)")
                    Reminders.tell("Reading stopped", error.localizedDescription)
                }
            }
            if !Task.isCancelled || self.tasks[id] != nil { self.tasks[id] = nil }
            self.live[id] = nil
            time.end(ok: ok)
            self.awake()
        }
        awake()
    }

    private func finished(_ id: String) {
        guard let j = jobs.first(where: { $0.id == id }) else { return }
        Diag.log("job done steps=\(j.steps.map { $0.rawValue }) parts=\(j.got.count) cost=\(String(format: "%.4f", j.spent)) seconds=\(Int(Date().timeIntervalSince(j.started)))")
        change(id) { $0.state = .done }
        jobs.removeAll { $0.id == id }
        Haptic.success()
        let isPlan = j.steps.contains(.plan) || j.steps.contains(.review)
        library.say(isPlan ? "Your plan is ready" : "Done: \(library.book(j.book)?.title ?? "your book")")
        Reminders.tell(isPlan ? "Your plan is ready" : "Your book has been read", "Open Enforcement to see it.")
    }

    private func say(_ id: String, _ line: String) {
        live[id]?.line = line
    }

    private func units(_ j: Job) -> [Double] {
        j.steps.map { s in
            switch s {
            case .read: return Double(max(1, j.ranges.count))
            case .report, .plan, .review: return 1.3
            case .retention: return 1.0
            case .draw: return 2.2
            }
        }
    }

    private func fraction(_ j: Job, within: Double = 0) -> Double {
        let u = units(j)
        let all = max(0.1, u.reduce(0, +))
        var done = u.prefix(j.step).reduce(0, +)
        if j.current == .read { done += Double(j.got.count) } else { done += within * (u[safe: j.step] ?? 0) }
        return min(1, done / all)
    }

    private func minutes(_ j: Job) -> Double {
        Estimate.minutes(.init(parts: j.ranges.count, report: j.steps.contains(.report), plan: j.steps.contains(.plan) || j.steps.contains(.review),
                               retention: j.steps.contains(.retention), drawings: j.steps.contains(.draw) ? 8 : 0))
    }

    /// Moves the bar on while one long answer is written.
    private func moving(_ id: String, seconds: Double, _ time: BackgroundTime) -> Task<Void, Never> {
        let started = Date()
        return Task { [weak self] in
            while !Task.isCancelled {
                if let self, let j = self.jobs.first(where: { $0.id == id }) {
                    let f = self.fraction(j, within: Estimate.progress(after: Date().timeIntervalSince(started), expected: seconds))
                    self.live[id]?.fraction = max(self.live[id]?.fraction ?? 0, f)
                    time.reached(f)
                }
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
        }
    }

    /// Test hooks: a run on screen without one.
    func pretend(_ book: String, on: Bool) {
        jobs.removeAll { $0.id == "pretend" }
        live["pretend"] = nil
        guard on else { return }
        let parts = (0..<9).map { PartRange(from: $0 * 40 + 1, to: $0 * 40 + 40, tokens: 30_000) }
        var j = Job(id: "pretend", book: book, steps: [.read, .report, .retention, .draw], reader: ClaudeModel.default, writer: ClaudeModel.default, ranges: parts)
        for i in 0..<4 { j.got[i] = PartNotes(from: parts[i].from, to: parts[i].to) }
        j.spent = 0.31
        jobs.insert(j, at: 0)
        live["pretend"] = JobLive(line: "p. 161-200: Weighing how silence works in a negotiation", fraction: 0.32, runsOn: true)
    }

    // MARK: The steps

    private func perform(_ step: Job.Step, _ id: String, _ time: BackgroundTime) async throws {
        switch step {
        case .read: try await read(id, time)
        case .report: try await report(id, time)
        case .plan, .review: try await plan(id, review: step == .review, time)
        case .retention: try await retention(id, time)
        case .draw: try await draw(id, time)
        }
    }

    /// One request, with its cost booked whether or not it helped.
    private func ask(_ id: String?, _ model: String, _ ask: ClaudeAsk, _ onLine: @escaping (String) -> Void) async throws -> ClaudeReply {
        let client = library.client(model)
        let gate = self.gate
        await gate.enter()
        do {
            try Task.checkCancellation()
            let r = try await client.stream(ask) { ev in
                switch ev {
                case .title(let s): DispatchQueue.main.async { onLine(s) }
                case .waiting(let s):
                    Task { await gate.calm() }
                    DispatchQueue.main.async { onLine("Anthropic asks for a short break (\(Int(s)) s)") }
                case .text: break
                }
            }
            await gate.leave(well: true)
            library.spent(r.cost)
            if let id { change(id) { $0.spent += r.cost } }
            return r
        } catch {
            await gate.leave(well: false)
            throw error
        }
    }

    private func read(_ id: String, _ time: BackgroundTime) async throws {
        guard let j = jobs.first(where: { $0.id == id }), let book = library.book(j.book) else { throw CancellationError() }
        let pages = await library.pages(j.book)
        guard !pages.isEmpty else { throw BookProblem.empty }
        if j.ranges.isEmpty { change(id) { $0.ranges = Reading.parts(pages: pages, sections: book.sections) } }
        guard let now = jobs.first(where: { $0.id == id }) else { throw CancellationError() }
        let setting = Setting(now.situation.flatMap { library.situation($0) })
        let dir = library.folder(j.book)
        let open = now.ranges.indices.filter { now.got[$0] == nil }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in open {
                group.addTask { @MainActor in
                    let r = now.ranges[i]
                    try await self.readPart(id, i, r, of: now.ranges.count, book: book, pages: pages, dir: dir, setting: setting, model: now.reader, time)
                }
            }
            try await group.waitForAll()
        }
        guard let end = jobs.first(where: { $0.id == id }) else { throw CancellationError() }
        let parts = end.ranges.indices.compactMap { end.got[$0] }
        library.updateNotes(j.book) { n in
            n.parts = parts.map { p in
                var q = p
                q.hits = []
                return q
            }
        }
        if let s = end.situation.flatMap({ library.situation($0) }) { library.save(hits: parts, for: s) }
    }

    private func readPart(_ id: String, _ i: Int, _ r: PartRange, of count: Int, book: Book, pages: [BookPage], dir: URL,
                          setting: Setting?, model: String, _ time: BackgroundTime) async throws {
        let where_ = "pages \(r.from) to \(r.to)"
        let (text, plain) = await Task.detached(priority: .userInitiated) {
            (Reading.layout(pages, from: r.from, to: r.to), Answers.plain(pages, from: r.from, to: r.to))
        }.value
        var content: [[String: Any]] = []
        // Pages whose picture says more than their text go along as pictures (at most 20 to a part).
        let pictured = (r.from...min(r.to, pages.count)).filter { pages[$0 - 1].picture }.prefix(20)
        for n in pictured {
            let jpeg = await Task.detached(priority: .userInitiated) { PageSource.jpeg(folder: dir, book: book, page: n, longSide: pictured.count > 4 ? 1400 : 2000) }.value
            guard let jpeg else { continue }
            content.append(["type": "text", "text": "Picture of page \(n):"])
            content.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()] as [String: Any]])
        }
        content.append(["type": "text", "text": Prompts.partText(book: book, part: r, number: i + 1, of: count, layout: text, setting: setting)])
        let ask = ClaudeAsk(system: Prompts.reader(situation: setting != nil), messages: [["role": "user", "content": content]],
                            effort: "medium", schema: Prompts.partSchema(situation: setting != nil))
        say(id, "Reading \(where_) of \(pages.count)")
        let reply = try await self.ask(id, model, ask) { [weak self] s in self?.say(id, "p. \(r.from)-\(r.to): \(s)") }
        let notes = try await Task.detached(priority: .userInitiated) { try Answers.part(reply.text, range: r, plain: plain) }.value
        try Task.checkCancellation()
        change(id) { $0.got[i] = notes }
        if let j = jobs.first(where: { $0.id == id }) {
            let f = fraction(j)
            live[id]?.fraction = max(live[id]?.fraction ?? 0, f)
            time.reached(f)
            time.say("\(j.got.count) of \(count) parts read")
        }
        let quotes = notes.concepts.filter { !$0.quote.isEmpty }
        Diag.log("part \(i + 1)/\(count) concepts=\(notes.concepts.count) hits=\(notes.hits.count) quotes=\(quotes.filter { $0.checked }.count)/\(quotes.count)")
    }

    private func report(_ id: String, _ time: BackgroundTime) async throws {
        guard let j = jobs.first(where: { $0.id == id }), let book = library.book(j.book) else { throw CancellationError() }
        let parts = library.notes(j.book).parts
        let pages = await library.pages(j.book)
        say(id, "Bringing the whole book together")
        time.say("Writing the analysis")
        let beat = moving(id, seconds: 100, time)
        defer { beat.cancel() }
        let ask = ClaudeAsk(system: Prompts.report, messages: [["role": "user", "content": Prompts.reportText(book: book, parts: parts)]],
                            effort: "high", schema: Prompts.reportSchema)
        let reply = try await self.ask(id, j.writer, ask) { [weak self] s in self?.say(id, s) }
        let models = names(j)
        let made = try await Task.detached(priority: .userInitiated) {
            try Answers.report(reply.text, parts: parts, plain: Answers.plain(pages, from: 1, to: pages.count), pages: pages.count, models: models)
        }.value
        library.updateNotes(j.book) { $0.report = made.0 }
        // The file's own title stays unless it was only a file name.
        if book.author == nil {
            library.update(j.book) { b in
                if !made.title.isEmpty, b.format == .pictures || b.title.count > 60 || b.title.contains("-") || b.title.contains(".") { b.title = made.title }
                if !made.author.isEmpty { b.author = made.author }
            }
        }
    }

    private func names(_ j: Job) -> String {
        let a = ClaudeModel.named(j.reader).name, b = ClaudeModel.named(j.writer).name
        return a == b || !j.steps.contains(.read) ? b : "\(a) read, \(b) wrote"
    }

    /// The pages that matter most for a plan, in full: those the best hits stand on, or, without hits, the ones a
    /// search for the situation finds and the main ideas come from.
    private nonisolated static func keyPages(_ pages: [BookPage], hits: [Hit], concepts: [Concept], setting: Setting) -> String {
        var want: [Int] = []
        for h in hits.sorted(by: { $0.fit > $1.fit }) { if let p = h.page { want += [p, p + 1] } }
        if hits.isEmpty {
            want += Reading.search(setting.text + " " + setting.goal, pages: pages, limit: 14).map { $0.page }
            for c in concepts.sorted(by: { $0.weight > $1.weight }).prefix(10) { if let p = c.page { want.append(p) } }
        }
        var take = Set<Int>()
        var size = 0
        for p in want where p >= 1 && p <= pages.count && !take.contains(p) {
            size += BookText.tokens(pages[p - 1].text)
            if size > 24_000 { break }
            take.insert(p)
        }
        return take.sorted().map { Reading.layout(pages, from: $0, to: $0) }.joined()
    }

    private func plan(_ id: String, review: Bool, _ time: BackgroundTime) async throws {
        guard let j = jobs.first(where: { $0.id == id }), let sid = j.situation, let s = library.situation(sid),
              let setting = Setting(s), let book = library.book(j.book) else { throw CancellationError() }
        let notes = library.notes(j.book)
        let pages = await library.pages(j.book)
        let read = j.steps.contains(.read) ? library.hits(s) : (review ? library.hits(s) : [])
        let parts = read.isEmpty ? notes.parts : read
        let hits = parts.flatMap { $0.hits }
        let concepts = parts.flatMap { $0.concepts }
        say(id, review ? "Weighing what happened" : "Working out what fits, and when")
        time.say("Writing your plan")
        let beat = moving(id, seconds: 110, time)
        defer { beat.cancel() }
        let key = await Task.detached(priority: .userInitiated) { Self.keyPages(pages, hits: hits, concepts: concepts, setting: setting) }.value
        let text: String
        if review {
            let done = library.reminders.filter { $0.situation == sid && !$0.checks.isEmpty }.map { r in
                (r.title, r.checks.map { $0.answer == .yes ? "done" : $0.answer == .no ? "not done" : "skipped" }.joined(separator: ", "))
            }
            text = Prompts.reviewText(book: book, report: notes.report, parts: parts, pages: key, setting: setting, rounds: s.rounds, done: done, outcome: j.outcome)
        } else {
            // A long book's notes would drown what matters: with enough hits, those are what the plan is made from.
            text = Prompts.planText(book: book, report: notes.report, parts: parts, hitsOnly: hits.count >= 25, pages: key, setting: setting)
        }
        let ask = ClaudeAsk(system: Prompts.plan, messages: [["role": "user", "content": text]], effort: "high", schema: Prompts.planSchema(review: review))
        let reply = try await self.ask(id, j.writer, ask) { [weak self] s in self?.say(id, s) }
        let made = try await Task.detached(priority: .userInitiated) {
            try Answers.plan(reply.text, plain: Answers.plain(pages, from: 1, to: pages.count), pages: pages.count, book: book.title)
        }.value
        library.updateSituation(sid) {
            $0.rounds.append(PlanRound(outcome: j.outcome, plan: made, models: self.names(j), thorough: j.steps.contains(.read)))
        }
        Diag.log("plan moves=\(made.moves.count) checked=\(made.moves.filter { $0.checked }.count) timed=\(made.moves.filter { $0.offset != nil }.count) cue=\(made.cue.lines.count) fit=\(made.fit) others=\(made.others?.count ?? 0)")
    }

    /// Three books that fit a situation better, for a plan that has none: one small request, the book is not read again.
    func suggestBooks(_ sid: String, round rid: String) {
        guard suggesting[rid] == nil, let s = library.situation(sid), let r = s.rounds.first(where: { $0.id == rid }),
              let book = library.book(s.book), let setting = Setting(s) else { return }
        suggesting[rid] = "Looking for books that fit"
        let model = Pref.d.string(forKey: Pref.writer) ?? ClaudeModel.default
        let ask = ClaudeAsk(system: Prompts.others, messages: [["role": "user", "content": Prompts.othersText(book: book, plan: r.plan, setting: setting)]],
                            effort: "medium", schema: Prompts.othersSchema, maxTokens: 16000)
        Task {
            let time = BackgroundTime("books")
            do {
                let reply = try await self.ask(nil, model, ask) { line in if self.suggesting[rid] != nil { self.suggesting[rid] = line } }
                let found = try Answers.books(in: reply.text, besides: book.title)
                library.updateSituation(sid) { x in
                    if let i = x.rounds.firstIndex(where: { $0.id == rid }) { x.rounds[i].plan.others = found }
                }
                Haptic.success()
                Diag.log("books suggested=\(found.count)")
            } catch {
                library.say(error.localizedDescription)
                Diag.log("books failed: \(error)")
            }
            suggesting[rid] = nil
            time.end()
            awake()
        }
        awake()
    }

    private func retention(_ id: String, _ time: BackgroundTime) async throws {
        guard let j = jobs.first(where: { $0.id == id }), let book = library.book(j.book) else { throw CancellationError() }
        let notes = library.notes(j.book)
        say(id, "Turning the crux into pictures you can't forget")
        time.say("Making memory pictures")
        let beat = moving(id, seconds: 90, time)
        defer { beat.cancel() }
        let ask = ClaudeAsk(system: Prompts.retention, messages: [["role": "user", "content": Prompts.retentionText(book: book, report: notes.report, parts: notes.parts, situation: j.situation.flatMap { library.situation($0) })]],
                            effort: "medium", schema: Prompts.retentionSchema)
        let reply = try await self.ask(id, j.writer, ask) { [weak self] s in self?.say(id, s) }
        let made = try Answers.retention(reply.text, pages: book.pages, models: ClaudeModel.named(j.writer).name)
        library.updateNotes(j.book) { $0.retention = made }
    }

    private func draw(_ id: String, _ time: BackgroundTime) async throws {
        guard let j = jobs.first(where: { $0.id == id }) else { throw CancellationError() }
        let open = (library.notes(j.book).retention?.pictures ?? []).filter { $0.svg == nil }
        guard !open.isEmpty else { return }
        time.say("Drawing the pictures")
        var drawn = 0
        var last: Error?
        await withTaskGroup(of: Result<Void, Error>.self) { group in
            for p in open {
                group.addTask { @MainActor in
                    do {
                        let ask = ClaudeAsk(system: Prompts.draw, messages: [["role": "user", "content": Prompts.drawText(p)]], effort: "medium", maxTokens: 24000)
                        let reply = try await self.ask(id, j.writer, ask) { _ in }
                        guard let svg = Answers.svg(reply.text) else { throw ClaudeError.misfit }
                        self.library.updateNotes(j.book) { n in
                            if let i = n.retention?.pictures.firstIndex(where: { $0.id == p.id }) { n.retention?.pictures[i].svg = svg }
                        }
                        return .success(())
                    } catch { return .failure(error) }
                }
            }
            for await r in group {
                switch r {
                case .success: drawn += 1
                case .failure(let e): last = e
                }
                say(id, "Drawing picture \(min(drawn + 1, open.count)) of \(open.count)")
                if let j = jobs.first(where: { $0.id == id }) {
                    let f = fraction(j, within: Double(drawn) / Double(open.count))
                    live[id]?.fraction = max(live[id]?.fraction ?? 0, f)
                    time.reached(f)
                }
            }
        }
        Diag.log("drawn \(drawn)/\(open.count)")
        try Task.checkCancellation()
        // A drawing or two can fail; the rest is worth having. The screen offers the missing ones.
        if drawn == 0, let last { throw last }
    }

    // MARK: Ask the book

    func ask(_ bookID: String, _ question: String) {
        guard askTasks[bookID] == nil, let book = library.book(bookID), !question.trimmed.isEmpty else { return }
        library.updateNotes(bookID) { $0.chat.append(ChatLine(mine: true, text: question.trimmed)) }
        asking[bookID] = ("", "Looking in the book")
        let model = Pref.d.string(forKey: Pref.asker) ?? ClaudeModel.default
        askTasks[bookID] = Task {
            let time = BackgroundTime("ask")
            var looked: [Int] = []
            do {
                let pages = await library.pages(bookID)
                let notes = library.notes(bookID)
                // The talk so far as plain messages, starting with one of the owner's.
                var history = Array(notes.chat.suffix(14))
                while let f = history.first, !f.mine { history.removeFirst() }
                var messages: [[String: Any]] = []
                for l in history {
                    let role = l.mine ? "user" : "assistant"
                    if messages.last?["role"] as? String == role { messages.removeLast() }
                    messages.append(["role": role, "content": l.text])
                }
                let system = Prompts.ask(book: book, sections: Reading.chapters(book.sections, pages: book.pages), report: notes.report)
                var answer = ""
                for round in 0..<14 {
                    let ask = ClaudeAsk(system: system, messages: messages, effort: "medium", tools: Prompts.askTools, maxTokens: 16000, cache: true)
                    let client = library.client(model)
                    asking[bookID]?.text = ""
                    let reply = try await client.stream(ask) { ev in
                        DispatchQueue.main.async {
                            switch ev {
                            case .text(let s): self.asking[bookID]?.text += s
                            case .title(let s): self.asking[bookID]?.line = s
                            case .waiting(let s): self.asking[bookID]?.line = "Anthropic asks for a short break (\(Int(s)) s)"
                            }
                        }
                    }
                    library.spent(reply.cost)
                    answer = reply.text
                    guard reply.stop == "tool_use", !reply.calls.isEmpty, round < 13 else { break }
                    messages.append(["role": "assistant", "content": reply.blocks])
                    var results: [[String: Any]] = []
                    for c in reply.calls {
                        let out = await Task.detached(priority: .userInitiated) { Engine.use(c.name, words: J.str(c.input["words"]), from: J.int(c.input["from"]), to: J.int(c.input["to"]), pages: pages) }.value
                        looked += out.pages
                        asking[bookID]?.line = c.name == "search_book" ? "Searching the book" : "Reading page \(out.pages.first ?? 1)"
                        results.append(["type": "tool_result", "tool_use_id": c.id, "content": out.text])
                    }
                    messages.append(["role": "user", "content": results])
                }
                try Task.checkCancellation()
                let seen = Array(Set(looked)).sorted()
                library.updateNotes(bookID) { $0.chat.append(ChatLine(mine: false, text: answer.trimmed, looked: seen)) }
                Diag.log("asked: characters=\(answer.count) pages looked at=\(seen.count) cited=\(Answers.pages(in: answer, last: pages.count).count)")
            } catch is CancellationError {
            } catch {
                library.say(error.localizedDescription)
                // The question goes back so that it can be sent again.
                library.updateNotes(bookID) { n in if n.chat.last?.mine == true { n.chat.removeLast() } }
                Router.shared.unsent[bookID] = question
                Diag.log("ask failed: \(error)")
            }
            asking[bookID] = nil
            askTasks[bookID] = nil
            time.end()
            awake()
        }
        awake()
    }

    func stopAsking(_ bookID: String) {
        askTasks[bookID]?.cancel()
        askTasks[bookID] = nil
        asking[bookID] = nil
        awake()
    }

    /// The two tools, run on the phone.
    nonisolated static func use(_ name: String, words: String, from: Int?, to: Int?, pages: [BookPage]) -> (text: String, pages: [Int]) {
        switch name {
        case "search_book":
            let found = Reading.search(words, pages: pages)
            if found.isEmpty { return ("Nothing found for these words. Try others.", []) }
            return (found.map { "<passage page=\"\($0.page)\">\($0.snippet)</passage>" }.joined(separator: "\n"), [])
        case "read_pages":
            let a = min(max(from ?? 1, 1), pages.count)
            let b = min(max(to ?? a, a), min(a + 11, pages.count))
            return (Reading.layout(pages, from: a, to: b), Array(a...b))
        default:
            return ("There is no such tool.", [])
        }
    }
}
