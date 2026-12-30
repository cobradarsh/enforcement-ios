import SwiftUI

/// The plan for one situation: what to do, how, and when.
struct PlanView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var engine: Engine
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var round: Int?
    @State private var deleting = false
    @State private var editing = false

    var body: some View {
        if let s = library.situation(id), let b = library.book(s.book) {
            let job = engine.job(situation: id)
            let n = min(round ?? s.rounds.count - 1, s.rounds.count - 1)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        situation(s, b).id("top")
                        if let j = job { JobCard(job: j) }
                        if s.rounds.count > 1 { rounds(s, n) }
                        if let r = s.rounds[safe: n] {
                            PlanBody(situation: s, book: b, round: r, latest: n == s.rounds.count - 1)
                        } else if job == nil {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("No plan yet").font(Fonts.heading(19)).foregroundStyle(t.title)
                                if b.ready {
                                    Button("Make the plan") { router.sheet = .run(RunTarget(kind: .plan, book: b.id, situation: id)) }.buttonStyle(MainButton())
                                } else {
                                    Text("The book is not read in yet. The plan can be made as soon as it is.").font(Fonts.body(15)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
                                    Button("Show the book") { router.show(.book(b.id)) }.buttonStyle(QuietButton())
                                }
                            }
                            .card(padding: 18)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 30)
                }
                .modifier(Scrolls(proxy: proxy))
            }
            .screen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button { editing = true } label: { Label("Edit the situation", systemImage: "pencil") }
                        Button { router.sheet = .run(RunTarget(kind: .plan, book: b.id, situation: id)) } label: { Label("New plan", systemImage: "arrow.clockwise") }.disabled(job != nil || !b.ready)
                        Button { router.sheet = .another(id) } label: { Label("Use with another book", systemImage: "books.vertical") }
                        if let r = s.rounds[safe: n] { ShareLink(item: PlanText.plain(s, b, r.plan)) { Label("Share the plan", systemImage: "square.and.arrow.up") } }
                        Button(role: .destructive) { deleting = true } label: { Label("Delete", systemImage: "trash") }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityLabel("More")
                }
            }
            .confirmationDialog("Delete this situation?", isPresented: $deleting, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    dismiss()
                    library.delete(situation: id)
                }
            } message: { Text("Its plans and reminders go with it. The book stays.") }
            .sheet(isPresented: $editing) { Themed { EditSituationSheet(situation: s) } }
        } else {
            EmptyState(glyph: .situation, title: "This situation is gone", text: "It was deleted.").screen()
        }
    }

    private func situation(_ s: Situation, _ b: Book) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(s.title).font(Fonts.title(27)).foregroundStyle(t.title).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button { router.push(.book(b.id)) } label: { Label(b.title, systemImage: "book.closed").font(Fonts.strong(14)).lineLimit(1) }.buttonStyle(RowButton()).foregroundStyle(t.accent)
                if let at = s.at { Tag(Clock.format(at, "EEE d MMM, h:mm a")) }
            }
            Text(s.text).font(Fonts.quote(16)).foregroundStyle(t.soft).lineSpacing(3).lineLimit(s.rounds.isEmpty ? nil : 4).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 8)
    }

    private func rounds(_ s: Situation, _ n: Int) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(s.rounds.enumerated()), id: \.element.id) { i, r in
                    Chip(text: i == 0 ? "First plan" : "After \(Clock.format(r.made, "d MMM"))", on: i == n) { round = i }
                }
            }
            .padding(.horizontal, 18)
        }
        .padding(.horizontal, -18)
    }
}

struct PlanBody: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    let situation: Situation
    let book: Book
    let round: PlanRound
    let latest: Bool

    var body: some View {
        let plan = round.plan
        VStack(alignment: .leading, spacing: 18) {
            if let r = plan.review {
                VStack(alignment: .leading, spacing: 10) {
                    if !round.outcome.isEmpty { Text("You said: \(round.outcome)").font(Fonts.quote(15)).foregroundStyle(t.soft).lineLimit(5) }
                    Point(.outcome, "What it shows", r)
                }
                .card(tint: t.accent2)
            }
            VStack(alignment: .leading, spacing: 12) {
                Text(plan.diagnosis).font(Fonts.body(16)).foregroundStyle(t.text).lineSpacing(4).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Divider().overlay(t.line)
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("How far this book helps").font(Fonts.strong(13)).foregroundStyle(t.accent)
                        Text(plan.verdict).font(Fonts.body(15)).foregroundStyle(t.text).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Weight(value: plan.fit).padding(.top, 5)
                }
            }
            .card(padding: 18)
            if plan.fit <= 3 || plan.others != nil { BetterBooks(situation: situation, round: round).id("books") }

            if !plan.firstStep.isEmpty {
                Point(.play, "In the next ten minutes", plan.firstStep).card(tint: t.accent)
            }
            HStack(spacing: 10) {
                Button { router.cover = .cue(situation.id) } label: { Label("Cue card", systemImage: "rectangle.portrait.on.rectangle.portrait") }.buttonStyle(QuietButton())
                if latest {
                    Button { router.sheet = .enforce(situation.id) } label: { Label(enforced == 0 ? "Enforce it" : "\(enforced) enforced", systemImage: "bell") }.buttonStyle(QuietButton())
                }
            }

            SectionTitle("What to do, and when", glyph: .target).id("moves")
            ForEach(["before", "during", "after"], id: \.self) { phase in
                let moves = plan.moves.filter { $0.phase == phase }.sorted { ($0.offset ?? 0) < ($1.offset ?? 0) }
                if !moves.isEmpty {
                    Text(phase == "before" ? "Before" : phase == "during" ? "When it happens" : "Afterwards")
                        .font(Fonts.strong(14)).foregroundStyle(t.accent).padding(.top, 2)
                    ForEach(moves) { m in MoveCard(book: book, situation: situation, move: m, live: latest).id(m.id) }
                }
            }
            if !plan.avoid.isEmpty {
                SectionTitle("What to avoid", glyph: .avoid).id("avoid")
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(plan.avoid) { a in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(a.what).font(Fonts.strong(16)).foregroundStyle(t.text).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 6)
                                if let p = a.page, p >= 1, p <= book.pages { PageChip(book: book, page: p) }
                            }
                            Text(a.why).font(Fonts.body(15)).foregroundStyle(t.soft).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .card(padding: 18)
            }
            if !plan.missing.isEmpty, latest {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Worth adding to your description").font(Fonts.strong(15)).foregroundStyle(t.accent)
                    Bullets(plan.missing)
                    Text("Edit the situation from the menu above and make a new plan if one of these changes things.").font(Fonts.label(13)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
                }
                .card()
            }
            if latest {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        HeroGlyph(.outcome, size: 58)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("What happened?").font(Fonts.heading(18)).foregroundStyle(t.title)
                            Text("Tell how it went and get the next plan from there.").font(Fonts.body(15)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Button("Tell how it went") { router.sheet = .outcome(situation.id) }.buttonStyle(QuietButton())
                }
                .card()
                .id("outcome")
            }
            Text("Made \(Clock.ago(round.made)) · \(round.models)\(round.thorough ? "" : " · from the notes")").font(Fonts.label(12)).foregroundStyle(t.soft)
        }
    }

    private var enforced: Int { library.reminders.filter { $0.situation == situation.id && $0.on }.count }
}

/// When the book is not the right one: three that fit. A plan without them (made before 1.1, or with a book that fits
/// in part) can still get them with one small request.
struct BetterBooks: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var engine: Engine
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    @AppStorage(Pref.writer) private var writer = ClaudeModel.default
    let situation: Situation
    let round: PlanRound

    var body: some View {
        let books = round.plan.others ?? []
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                HeroGlyph(.library, size: 58)
                VStack(alignment: .leading, spacing: 3) {
                    Text(books.isEmpty || books.count == 3 ? "Three books that fit better" : "Books that fit better").font(Fonts.heading(18)).foregroundStyle(t.title).fixedSize(horizontal: false, vertical: true)
                    Text(books.isEmpty ? "Claude can name them from what you described. This book is not read again." : "Chosen for this situation, the best one first.")
                        .font(Fonts.body(15)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !books.isEmpty {
                ForEach(Array(books.enumerated()), id: \.offset) { i, b in
                    Divider().overlay(t.line)
                    entry(i + 1, b)
                }
                Divider().overlay(t.line)
                Text("From what Claude knows about these books, not from their pages: look one up before you buy it.")
                    .font(Fonts.label(13)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
            } else if let line = engine.suggesting[round.id] {
                HStack(spacing: 12) {
                    Dots()
                    Text(line).font(Fonts.body(15)).foregroundStyle(t.soft).lineLimit(2)
                }
            } else {
                ModelPicker(label: "Who suggests them", choice: $writer)
                Button(hasKey ? "Suggest three books · \(price)" : "Add your Claude key first") {
                    if hasKey { engine.suggestBooks(situation.id, round: round.id) } else { router.tab = .me }
                }
                .buttonStyle(QuietButton())
            }
            // Once one of them is there, or when a better one is in the library anyway.
            Button { router.sheet = .another(situation.id) } label: { Label("Use this situation with another book", systemImage: "books.vertical") }.buttonStyle(QuietButton())
        }
        .card(tint: t.accent2)
    }

    private var hasKey: Bool { library.hasKey || library.testKey != nil }

    private var price: String {
        let v = Estimate.dollars(Estimate.books(writer))
        return v.hasPrefix("under") ? v : "about " + v
    }

    private func entry(_ n: Int, _ b: OtherBook) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline, spacing: 11) {
                Text("\(n)").font(Fonts.heading(19)).foregroundStyle(t.accent).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(b.title).font(Fonts.heading(19)).foregroundStyle(t.title).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    Text(b.author).font(Fonts.label(14)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            Point(.target, "Why it fits", b.why)
            Point(.play, "Where to begin", b.start)
            if let u = b.lookup {
                Link(destination: u) { Label("Look it up", systemImage: "magnifyingglass").font(Fonts.strong(14)) }
                    .foregroundStyle(t.accent).padding(.leading, 33).frame(minHeight: 40)
                    .accessibilityLabel("Look up \(b.title)")
            }
        }
    }
}

struct MoveCard: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    let book: Book
    let situation: Situation
    let move: Move
    let live: Bool
    @State private var open = false

    var body: some View {
        let reminder = library.reminders.first { $0.move == move.id && $0.situation == situation.id }
        VStack(alignment: .leading, spacing: 13) {
            Button { withAnimation(.easeOut(duration: 0.2)) { open.toggle() } } label: {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(move.name).font(Fonts.heading(19)).foregroundStyle(t.title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Weight(value: move.impact)
                        Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(t.soft).rotationEffect(.degrees(open ? 180 : 0))
                    }
                    Flow(spacing: 6) {
                        if !move.timing.isEmpty { Tag(move.timing, tint: t.accent) }
                        if move.repeats != "once" { Tag(move.repeats == "daily" ? "Every day" : "Every week") }
                        if !move.concept.isEmpty { Tag(move.concept) }
                    }
                }
            }
            .buttonStyle(RowButton())
            Point(.moment, "The moment", move.moment)
            if !move.signs.isEmpty { list(.sign, "Signs that it has come", move.signs) }
            if !move.steps.isEmpty { numbered(move.steps) }
            if !move.say.isEmpty {
                HStack(alignment: .top, spacing: 11) {
                    GlyphView(.speak, size: 22).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Say").font(Fonts.strong(13)).foregroundStyle(t.accent)
                        ForEach(move.say, id: \.self) { s in
                            Text("“\(s)”").font(Fonts.quote(16)).foregroundStyle(t.text).lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                    }
                }
            }
            if open {
                Point(.concept, "Why it works", move.why)
                Point(.avoid, "When not", move.notWhen, tint: t.bad)
                Point(.fallback, "If it doesn't work", move.fallback)
                QuoteLine(book: book, quote: move.quote, page: move.page, checked: move.checked)
            }
            if live {
                HStack(spacing: 10) {
                    Button { router.sheet = .remind(situation: situation.id, move: move.id) } label: {
                        Label(reminder.map { $0.on ? "Reminds \(ReminderText.when($0))" : "Reminder done" } ?? "Remind me", systemImage: reminder?.on == true ? "bell.fill" : "bell")
                    }
                    .buttonStyle(QuietButton())
                    if !open { Button("Why, and if it fails") { withAnimation(.easeOut(duration: 0.2)) { open = true } }.font(Fonts.strong(14)).foregroundStyle(t.accent) }
                }
            }
        }
        .card()
    }

    private func list(_ g: Glyph, _ label: String, _ items: [String]) -> some View {
        HStack(alignment: .top, spacing: 11) {
            GlyphView(g, size: 22).padding(.top, 1)
            VStack(alignment: .leading, spacing: 5) {
                Text(label).font(Fonts.strong(13)).foregroundStyle(t.accent)
                ForEach(items, id: \.self) { s in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(t.accent)
                        Text(s).font(Fonts.body(15)).foregroundStyle(t.text).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func numbered(_ items: [String]) -> some View {
        HStack(alignment: .top, spacing: 11) {
            GlyphView(.steps, size: 22).padding(.top, 1)
            VStack(alignment: .leading, spacing: 7) {
                Text("How").font(Fonts.strong(13)).foregroundStyle(t.accent)
                ForEach(Array(items.enumerated()), id: \.offset) { i, s in
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text("\(i + 1)").font(Fonts.strong(14)).foregroundStyle(t.accent).frame(minWidth: 12)
                        Text(s).font(Fonts.body(15)).foregroundStyle(t.text).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct EditSituationSheet: View {
    @EnvironmentObject private var library: Library
    @Environment(\.theme) private var t
    @Environment(\.dismiss) private var dismiss
    let situation: Situation
    @State private var text: String
    @State private var goal: String
    @State private var dated: Bool
    @State private var at: Date

    init(situation: Situation) {
        self.situation = situation
        _text = State(initialValue: situation.text)
        _goal = State(initialValue: situation.goal)
        _dated = State(initialValue: situation.at != nil)
        _at = State(initialValue: situation.at ?? Date().addingTimeInterval(86_400))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Field("The situation", text: $text, lines: 6)
                    Field("What would be a good result? (optional)", text: $goal, lines: 2)
                    WhenRow(dated: $dated, at: $at).card(padding: 14)
                    Text("The plan you have stays as it is until you make a new one.").font(Fonts.label(13)).foregroundStyle(t.soft)
                }
                .padding(18)
            }
            .screen()
            .navigationTitle("Situation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        library.updateSituation(situation.id) {
                            $0.text = text.trimmed.nilIfEmpty ?? $0.text
                            $0.goal = goal.trimmed
                            $0.at = dated ? at : nil
                        }
                        dismiss()
                    }
                }
            }
        }
    }
}

struct OutcomeSheet: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var text = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("How did it go?").font(Fonts.title(26)).foregroundStyle(t.title)
                    Text("What did you do, what did the others do, what surprised you? Failure is worth the most here.").font(Fonts.body(15)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
                    Field("I started with…", text: $text, lines: 8)
                }
                .padding(18)
            }
            .scrollDismissesKeyboard(.interactively)
            .screen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Button("Go on") {
                    guard let s = library.situation(id) else { return }
                    hideKeyboard()
                    let target = RunTarget(kind: .review, book: s.book, situation: id, outcome: text.trimmed)
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { router.sheet = .run(target) }
                }
                .buttonStyle(MainButton())
                .disabled(text.trimmed.isEmpty)
                .padding(.horizontal, 18).padding(.vertical, 10)
                .background(BottomBar())
            }
        }
    }
}

/// The last look before the moment: six lines, large, nothing else.
struct CueCardView: View {
    @EnvironmentObject private var library: Library
    @Environment(\.theme) private var t
    @Environment(\.dismiss) private var dismiss
    let id: String

    var body: some View {
        ZStack {
            t.bg.ignoresSafeArea()
            if let s = library.situation(id), let p = s.rounds.last?.plan {
                GeometryReader { g in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            Text(s.title).font(Fonts.label(14)).foregroundStyle(t.soft)
                            VStack(alignment: .leading, spacing: 18) {
                                ForEach(Array(p.cue.lines.enumerated()), id: \.offset) { i, l in
                                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                                        Text("\(i + 1)").font(.system(size: 20, weight: .semibold, design: .serif)).foregroundStyle(t.accent)
                                        Text(l).font(.system(size: 30, weight: .semibold, design: .serif)).foregroundStyle(t.title).fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            if !p.cue.firstWords.isEmpty { block("Start with", p.cue.firstWords) }
                            if !p.cue.ifStuck.isEmpty { block("If it goes wrong", p.cue.ifStuck) }
                        }
                        .padding(26)
                        .frame(maxWidth: .infinity, minHeight: g.size.height, alignment: .leading)
                    }
                }
            } else {
                EmptyState(glyph: .cue, title: "No cue card yet", text: "Make a plan first.")
            }
        }
        .overlay(alignment: .topTrailing) { CloseButton { dismiss() } }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { Engine.shared.awake() }
    }

    private func block(_ a: String, _ b: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(a).font(Fonts.strong(14)).foregroundStyle(t.accent)
            Text(b).font(.system(size: 22, weight: .regular, design: .serif)).foregroundStyle(t.text).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct CloseButton: View {
    @Environment(\.theme) private var t
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(t.text).frame(width: 40, height: 40).floating(in: Circle())
        }
        .padding(16)
        .accessibilityLabel("Close")
    }
}

/// A plan as plain text, to share.
enum PlanText {
    static func plain(_ s: Situation, _ b: Book, _ p: Plan) -> String {
        var out = "\(s.title)\nWith: \(b.title)\(b.author.map { ", " + $0 } ?? "")\n\n\(p.diagnosis)\n\n"
        if let better = p.others, !better.isEmpty {
            out += "How far this book helps: \(p.verdict)\n\nBOOKS THAT FIT BETTER\n"
            for (i, x) in better.enumerated() { out += "\(i + 1). \(x.title), \(x.author). \(x.why) \(x.start)\n" }
            out += "\n"
        }
        out += "First: \(p.firstStep)\n"
        for m in p.moves {
            out += "\n\(m.name.uppercased())\(m.timing.isEmpty ? "" : " (\(m.timing))")\nWhen: \(m.moment)\n"
            if !m.signs.isEmpty { out += "Signs: \(m.signs.joined(separator: "; "))\n" }
            for (i, x) in m.steps.enumerated() { out += "\(i + 1). \(x)\n" }
            for x in m.say { out += "Say: “\(x)”\n" }
            if !m.notWhen.isEmpty { out += "Not when: \(m.notWhen)\n" }
            if !m.fallback.isEmpty { out += "If it fails: \(m.fallback)\n" }
            if m.checked, let n = m.page { out += "p. \(n): “\(m.quote)”\n" }
        }
        if !p.avoid.isEmpty { out += "\nAVOID\n" + p.avoid.map { "- \($0.what): \($0.why)" }.joined(separator: "\n") + "\n" }
        if !p.cue.lines.isEmpty { out += "\nCUE CARD\n" + p.cue.lines.map { "- " + $0 }.joined(separator: "\n") + "\n" }
        return out
    }
}
