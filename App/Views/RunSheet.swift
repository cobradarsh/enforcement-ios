import SwiftUI

/// Before anything is sent: which models, what is made, what it will cost. The situation is optional.
struct RunSheet: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var engine: Engine
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    @Environment(\.dismiss) private var dismiss
    let target: RunTarget

    @AppStorage(Pref.reader) private var reader = ClaudeModel.default
    @AppStorage(Pref.writer) private var writer = ClaudeModel.default
    @AppStorage(Pref.retention) private var retention = true
    @AppStorage(Pref.drawings) private var drawings = true
    @State private var text = ""
    @State private var goal = ""
    @State private var dated = false
    @State private var at = Date().addingTimeInterval(86_400)
    @State private var thorough = true

    init(target: RunTarget) {
        self.target = target
        // A book that has been read already need not be read again for each situation, unless asked for.
        let has = !Library.shared.notes(target.book).parts.isEmpty
        _thorough = State(initialValue: target.kind == .book || (target.kind == .plan && !has))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let b = library.book(target.book) {
                        head(b)
                        if target.kind == .book { situation }
                        if target.kind == .plan, !library.notes(b.id).parts.isEmpty { depth(b) }
                        models
                        if target.kind != .review { extras }
                        if let j = engine.anyJob(book: b.id) {
                            Text(j.state == .running ? "This book is being read right now. A second run can start when that is finished." : "An earlier run of this book is paused. Continue or discard it first.")
                                .font(Fonts.body(15)).foregroundStyle(t.warn).fixedSize(horizontal: false, vertical: true).card()
                        }
                        price(b)
                    }
                }
                .padding(18)
            }
            .scrollDismissesKeyboard(.interactively)
            .screen()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Later") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Button(action: start) {
                    HStack(spacing: 10) {
                        Text(hasKey ? "Start" : "Add your Claude key first")
                        if hasKey, let b = library.book(target.book) { Text("about \(Estimate.dollars(Estimate.cost(run(b))))").opacity(0.75) }
                    }
                }
                .buttonStyle(MainButton())
                .disabled(blocked)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(BottomBar())
            }
        }
    }

    private var title: String {
        switch target.kind {
        case .book: return "Analyse"
        case .plan: return "Make the plan"
        case .review: return "What happened?"
        }
    }

    private var hasKey: Bool { library.hasKey || library.testKey != nil }
    private var blocked: Bool {
        guard let b = library.book(target.book), b.ready else { return true }
        return engine.anyJob(book: b.id) != nil
    }

    private func head(_ b: Book) -> some View {
        HStack(spacing: 14) {
            BookCover(book: b, width: 58)
            VStack(alignment: .leading, spacing: 4) {
                Text(b.title).font(Fonts.heading(18)).foregroundStyle(t.title).lineLimit(3)
                Text("\(b.pages) pages, about \(BookView.short(b.tokens)) tokens").font(Fonts.label(13)).foregroundStyle(t.soft)
                if let s = target.situation.flatMap({ library.situation($0) }) { Text("For: \(s.title)").font(Fonts.strong(14)).foregroundStyle(t.accent).lineLimit(3) }
            }
            Spacer(minLength: 0)
        }
    }

    private var situation: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                GlyphView(.situation, size: 26)
                Text("Where will you use it?").font(Fonts.heading(18)).foregroundStyle(t.title)
                Spacer(minLength: 0)
                Tag("Optional")
            }
            Text("Describe it as you would to a friend: who, what, when, what worries you. The whole book is then read with this in mind.")
                .font(Fonts.body(15)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
            Field("I am about to…", text: $text, lines: 4)
            if !text.trimmed.isEmpty {
                Field("What would be a good result? (optional)", text: $goal, lines: 2)
                WhenRow(dated: $dated, at: $at)
            }
        }
        .card()
    }

    private func depth(_ b: Book) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                GlyphView(.search, size: 26)
                Text("How deep?").font(Fonts.heading(18)).foregroundStyle(t.title)
            }
            choice("Read the whole book again for this situation", "Finds help in places nobody would look. Costs the most.", on: thorough) { thorough = true }
            choice("Use the notes from the first reading", library.notes(b.id).parts.isEmpty ? "This book has no notes yet." : "Quicker and much cheaper; the key pages are read again.", on: !thorough) {
                if !library.notes(b.id).parts.isEmpty { thorough = false }
            }
        }
        .card()
    }

    private func choice(_ a: String, _ b: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: { Haptic.tap(); action() }) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 21)).foregroundStyle(on ? t.accent : t.soft)
                VStack(alignment: .leading, spacing: 2) {
                    Text(a).font(Fonts.strong(16)).foregroundStyle(t.text)
                    Text(b).font(Fonts.body(14)).foregroundStyle(t.soft)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(RowButton())
    }

    private var models: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                GlyphView(.model, size: 26)
                Text("Models").font(Fonts.heading(18)).foregroundStyle(t.title)
            }
            if reads { ModelPicker(label: "Reads every page", choice: $reader) }
            ModelPicker(label: target.kind == .review ? "Writes the next plan" : "Writes the analysis and the plan", choice: $writer)
        }
        .card()
    }

    private var extras: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $retention) {
                HStack(spacing: 10) {
                    GlyphView(.brain, size: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Retention").font(Fonts.heading(18)).foregroundStyle(t.title)
                        Text("Keywords and absurd pictures after Lorayne and Buzan").font(Fonts.body(14)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if retention {
                Toggle(isOn: $drawings) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Draw the pictures too").font(Fonts.strong(16)).foregroundStyle(t.text)
                        Text("Animated cartoons, drawn one by one").font(Fonts.body(14)).foregroundStyle(t.soft)
                    }
                }
            }
        }
        .tint(t.accent)
        .card()
    }

    private func price(_ b: Book) -> some View {
        let r = run(b)
        return HStack(alignment: .top, spacing: 12) {
            GlyphView(.coin, size: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text("About \(Estimate.dollars(Estimate.cost(r))), about \(Estimate.time(Estimate.minutes(r)))").font(Fonts.strong(16)).foregroundStyle(t.text)
                Text("Paid to Anthropic from your own key. An estimate: the real cost shows while it runs. If a request is refused by a safety filter, Anthropic may answer with another Claude model.")
                    .font(Fonts.label(13)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 4)
    }

    private var reads: Bool { target.kind == .book || (target.kind == .plan && thorough) }

    private func run(_ b: Book) -> Estimate.Run {
        let notes = library.notes(b.id)
        var r = Estimate.Run(reader: reader, writer: writer)
        if reads {
            r.pages = b.tokens
            r.parts = max(1, Int((Double(b.tokens) / Double(Reading.partTokens)).rounded(.up)))
        } else {
            r.notes = notes.parts.count * 4_500
        }
        // A book that has not been analysed gets its analysis along with the plan.
        r.report = target.kind == .book || (reads && notes.report == nil)
        r.plan = target.kind != .book || !text.trimmed.isEmpty
        if target.kind != .review {
            r.retention = retention
            r.drawings = retention && drawings ? 8 : 0
        }
        return r
    }

    private func start() {
        guard hasKey else {
            dismiss()
            router.tab = .me
            return
        }
        guard let b = library.book(target.book) else { return }
        hideKeyboard()
        var sid = target.situation
        if target.kind == .book, !text.trimmed.isEmpty {
            let s = Situation(book: b.id, text: text.trimmed, goal: goal.trimmed, at: dated ? at : nil)
            library.add(s)
            sid = s.id
        }
        var steps: [Job.Step] = []
        switch target.kind {
        case .book:
            steps = [.read, .report]
            if sid != nil { steps.append(.plan) }
        case .plan:
            steps = thorough ? [.read, .plan] : [.plan]
            if thorough, library.notes(b.id).report == nil { steps.insert(.report, at: 1) }
        case .review:
            steps = [.review]
        }
        if target.kind != .review, retention {
            steps.append(.retention)
            if drawings { steps.append(.draw) }
        }
        var job = Job(book: b.id, situation: sid, steps: steps, reader: reader, writer: writer)
        job.outcome = target.outcome
        Task { await Reminders.allow() }
        engine.start(job)
        dismiss()
        if let sid { router.show(.situation(sid)) } else { router.show(.book(b.id)) }
    }
}

struct ModelPicker: View {
    @Environment(\.theme) private var t
    let label: String
    @Binding var choice: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(Fonts.label(14)).foregroundStyle(t.soft)
            Menu {
                Picker(label, selection: $choice) {
                    ForEach(ClaudeModel.all) { m in Text("\(m.name): \(m.note)").tag(m.id) }
                }
            } label: {
                let m = ClaudeModel.named(choice)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.name).font(Fonts.strong(17)).foregroundStyle(t.text)
                        Text(m.note).font(Fonts.label(13)).foregroundStyle(t.soft)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down").foregroundStyle(t.soft)
                }
                .padding(13)
                .background(RoundedRectangle(cornerRadius: Corner.control, style: .continuous).fill(t.raised))
                .overlay(RoundedRectangle(cornerRadius: Corner.control, style: .continuous).strokeBorder(t.line, lineWidth: 1))
            }
        }
    }
}

struct WhenRow: View {
    @Environment(\.theme) private var t
    @Binding var dated: Bool
    @Binding var at: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $dated.animation()) { Text("It has a date").font(Fonts.strong(15)).foregroundStyle(t.text) }.tint(t.accent)
            if dated {
                DatePicker("When", selection: $at).font(Fonts.body(15)).foregroundStyle(t.text)
                Text("The plan then says what to do how long before, and can remind you.").font(Fonts.label(13)).foregroundStyle(t.soft)
            }
        }
    }
}
