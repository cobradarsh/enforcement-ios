import SwiftUI

/// One book: read it, analyse it, use it, keep it.
struct BookView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var engine: Engine
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var deleting = false
    @State private var renaming = false

    var body: some View {
        if let b = library.book(id) {
            let notes = library.notes(id)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        head(b).id("top")
                        if let i = library.imports[id] { importing(b, i) }
                        if let j = engine.job(book: id) { JobCard(job: j) }
                        if b.ready { actions(b, notes) }
                        if let r = notes.report {
                            ReportView(book: b, report: r)
                        } else if b.ready, engine.job(book: id) == nil {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Not analysed yet").font(Fonts.heading(19)).foregroundStyle(t.title)
                                Text("Claude reads every page and brings back the ideas that can be acted on, how to do them, and when. Describe a situation as well and you get a plan for it.")
                                    .font(Fonts.body(16)).foregroundStyle(t.text).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                                Button("Analyse this book") { router.sheet = .run(RunTarget(kind: .book, book: id)) }.buttonStyle(MainButton())
                            }
                            .card(padding: 18)
                        }
                        if !b.warnings.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("About this file").font(Fonts.strong(15)).foregroundStyle(t.soft)
                                Bullets(b.warnings)
                            }
                            .card()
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
                        if b.ready {
                            Button { router.sheet = .run(RunTarget(kind: .book, book: id)) } label: { Label(notes.report == nil ? "Analyse" : "Analyse again", systemImage: "text.magnifyingglass") }
                        }
                        Button { renaming = true } label: { Label("Title and author", systemImage: "pencil") }
                        Button(role: .destructive) { deleting = true } label: { Label("Delete", systemImage: "trash") }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityLabel("More")
                }
            }
            .confirmationDialog("Delete this book?", isPresented: $deleting, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    dismiss()
                    library.delete(book: id)
                }
            } message: { Text("It goes with its analysis, situations, reminders and Retention section. This can't be undone.") }
            .sheet(isPresented: $renaming) { Themed { RenameSheet(book: b) } }
        } else {
            EmptyState(glyph: .book, title: "This book is gone", text: "It was deleted.").screen()
        }
    }

    private func head(_ b: Book) -> some View {
        HStack(alignment: .top, spacing: 18) {
            BookCover(book: b, width: 112)
            VStack(alignment: .leading, spacing: 8) {
                Text(b.title).font(Fonts.title(24)).foregroundStyle(t.title).lineLimit(5).minimumScaleFactor(0.8)
                if let a = b.author { Text(a).font(Fonts.body(16)).foregroundStyle(t.soft).lineLimit(2) }
                Flow(spacing: 6) {
                    Tag(b.format.label)
                    if b.pages > 0 { Tag("\(b.pages) pages") }
                    if b.words > 0 { Tag("\(Self.short(b.words)) words") }
                    if b.ocrPages > 0 { Tag("\(b.ocrPages) read from pictures") }
                }
                if b.countedPages { Text("This file has no page numbers of its own; pages are counted at about 300 words.").font(Fonts.label(12)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
    }

    static func short(_ n: Int) -> String { n < 1_000 ? "\(n)" : n < 100_000 ? String(format: "%.1fk", Double(n) / 1_000) : "\(n / 1_000)k" }

    @ViewBuilder
    private func importing(_ b: Book, _ i: ImportState) -> some View {
        if let e = i.error {
            if i.needsPassword {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        GlyphView(.lock, size: 28)
                        Text(e).font(Fonts.body(16)).foregroundStyle(t.text)
                    }
                    Button("Enter the password") { router.sheet = .password(id) }.buttonStyle(MainButton())
                }
                .card()
            } else {
                ErrorCard(text: e) { library.runImport(id, password: nil) }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Dots()
                    Text(i.line).font(Fonts.strong(15)).foregroundStyle(t.text).fixedSize(horizontal: false, vertical: true)
                }
                Bar(value: i.fraction ?? 0.02)
                Text("This happens on the phone and costs nothing. Every finished page is kept.").font(Fonts.label(13)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
            }
            .card()
        }
    }

    private func actions(_ b: Book, _ n: BookNotes) -> some View {
        let open = library.situations(of: id)
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                tile(.page, "Read", b.lastPage > 1 ? "Page \(b.lastPage)" : "All \(b.pages) pages") { router.read(id, page: b.lastPage) }
                tile(.ask, "Ask the book", n.chat.isEmpty ? "With page numbers" : "\(n.chat.filter { $0.mine }.count) asked") { router.push(.ask(id)) }
            }
            HStack(spacing: 10) {
                tile(.situation, "Situations", open.isEmpty ? "Where will you use it?" : "\(open.count) so far") {
                    if open.isEmpty { router.sheet = .newSituation(book: id, text: "") } else { router.push(.situation(open[0].id)) }
                }
                tile(.brain, "Retention", n.retention.map { "\($0.pictures.count) pictures" } ?? "Not made yet") { router.push(.retention(id)) }
            }
            ForEach(open.count > 1 ? Array(open) : []) { s in
                Button { router.push(.situation(s.id)) } label: { SituationRow(situation: s) }.buttonStyle(RowButton())
            }
            if !open.isEmpty {
                Button { router.sheet = .newSituation(book: id, text: "") } label: { Label("Another situation", systemImage: "plus") }.buttonStyle(QuietButton())
            }
        }
    }

    private func tile(_ g: Glyph, _ title: String, _ line: String, _ action: @escaping () -> Void) -> some View {
        Button(action: { Haptic.tap(); action() }) {
            VStack(alignment: .leading, spacing: 9) {
                HeroGlyph(g, size: 52)
                Text(title).font(Fonts.strong(16)).foregroundStyle(t.text)
                Text(line).font(Fonts.label(13)).foregroundStyle(t.soft).lineLimit(1).minimumScaleFactor(0.8)
            }
            .card(padding: 14)
        }
        .buttonStyle(RowButton())
    }
}

/// A run in progress, or one that was interrupted.
struct JobCard: View {
    @EnvironmentObject private var engine: Engine
    @Environment(\.theme) private var t
    let job: Job

    var body: some View {
        let live = engine.live[job.id]
        VStack(alignment: .leading, spacing: 12) {
            if job.state == .running {
                HStack(spacing: 12) {
                    HeroGlyph(job.current == .retention || job.current == .draw ? .brain : .report, size: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(Fonts.heading(18)).foregroundStyle(t.title)
                        Text(live?.line ?? "").font(Fonts.body(14)).foregroundStyle(t.soft).lineLimit(2).frame(minHeight: 18, alignment: .top)
                    }
                    Spacer(minLength: 0)
                    Dots()
                }
                Bar(value: live?.fraction ?? 0)
                HStack {
                    Text(facts).font(Fonts.label(13)).foregroundStyle(t.soft)
                    Spacer()
                    Button("Stop") { engine.stop(job.id) }.font(Fonts.strong(14)).foregroundStyle(t.soft)
                }
                Text(BackgroundTime.leaving(live?.runsOn ?? false)).font(Fonts.label(13)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    GlyphView(.pause, size: 28, tint: t.warn)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Paused").font(Fonts.heading(17)).foregroundStyle(t.title)
                        Text(job.error ?? "").font(Fonts.body(15)).foregroundStyle(t.text).fixedSize(horizontal: false, vertical: true)
                        Text(facts).font(Fonts.label(13)).foregroundStyle(t.soft)
                    }
                }
                HStack(spacing: 10) {
                    Button("Continue") { engine.resume(job.id) }.buttonStyle(MainButton())
                    Button("Discard") { engine.discard(job.id) }.buttonStyle(QuietButton())
                }
            }
        }
        .card(tint: job.state == .running ? t.accent : t.warn)
    }

    private var title: String {
        switch job.current {
        case .read: return "Reading every page"
        case .report: return "Writing the analysis"
        case .plan: return "Writing your plan"
        case .review: return "Learning from what happened"
        case .retention: return "Making it unforgettable"
        case .draw: return "Drawing the pictures"
        case nil: return "Finishing"
        }
    }

    private var facts: String {
        var s: [String] = []
        if !job.ranges.isEmpty { s.append("\(job.got.count) of \(job.ranges.count) parts") }
        s.append(job.spent > 0 ? Estimate.dollars(job.spent) + " so far" : ClaudeModel.named(job.current == .read ? job.reader : job.writer).name)
        return s.joined(separator: " · ")
    }
}

struct ReportView: View {
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    let book: Book
    let report: BookReport
    @State private var allChapters = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 12) {
                Text(report.line).font(Fonts.title(21)).foregroundStyle(t.title).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                Text(report.thesis).font(Fonts.body(16)).foregroundStyle(t.text).lineSpacing(4).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if !report.readers.isEmpty { labelled("Who it helps", report.readers) }
            }
            .card(padding: 18)

            SectionTitle("Ideas you can act on", glyph: .concept).id("ideas")
            ForEach(report.concepts) { c in ConceptCard(book: book, concept: c) }

            if !report.together.isEmpty {
                SectionTitle("How they work together", glyph: .chain).id("together")
                Text(report.together).font(Fonts.body(16)).foregroundStyle(t.text).lineSpacing(4).fixedSize(horizontal: false, vertical: true).card(padding: 18)
            }
            if !report.uses.isEmpty {
                SectionTitle("Where it helps most", glyph: .target).id("uses")
                Text("Tap one that is yours and make it your own.").font(Fonts.body(15)).foregroundStyle(t.soft)
                ForEach(report.uses) { u in
                    Button { router.sheet = .newSituation(book: book.id, text: u.situation) } label: {
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(u.situation).font(Fonts.strong(16)).foregroundStyle(t.text)
                                Text(u.why).font(Fonts.body(14)).foregroundStyle(t.soft)
                            }
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right").foregroundStyle(t.accent)
                        }
                        .card(padding: 14)
                    }
                    .buttonStyle(RowButton())
                }
            }
            if !report.limits.isEmpty {
                SectionTitle("Where the book is weak", glyph: .avoid).id("limits")
                Bullets(report.limits).card(padding: 18)
            }
            if !report.chapters.isEmpty {
                SectionTitle("Chapter by chapter", glyph: .steps).id("chapters")
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(allChapters ? report.chapters : Array(report.chapters.prefix(6))) { c in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(c.title).font(Fonts.strong(16)).foregroundStyle(t.text)
                                Spacer(minLength: 8)
                                PageChip(book: book, page: c.from)
                            }
                            Text(c.gist).font(Fonts.body(15)).foregroundStyle(t.soft).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if report.chapters.count > 6, !allChapters {
                        Button("All \(report.chapters.count) chapters") { withAnimation { allChapters = true } }.buttonStyle(QuietButton())
                    }
                }
                .card(padding: 18)
            }
            Text("Analysed \(Clock.ago(report.made)) · \(report.models)").font(Fonts.label(12)).foregroundStyle(t.soft)
        }
    }

    private func labelled(_ a: String, _ b: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(a).font(Fonts.strong(13)).foregroundStyle(t.accent)
            Text(b).font(Fonts.body(15)).foregroundStyle(t.text).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// An idea with its how and when; the rest unfolds.
struct ConceptCard: View {
    @Environment(\.theme) private var t
    let book: Book
    let concept: Concept
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation(.easeOut(duration: 0.2)) { open.toggle() } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(concept.name).font(Fonts.heading(18)).foregroundStyle(t.title).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Weight(value: concept.weight)
                    Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(t.soft).rotationEffect(.degrees(open ? 180 : 0))
                }
            }
            .buttonStyle(RowButton())
            Text(concept.idea).font(Fonts.body(16)).foregroundStyle(t.text).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            Point(.moment, "When", concept.when)
            if open {
                Point(.steps, "How", concept.how)
                Point(.avoid, "When not", concept.whenNot)
                QuoteLine(book: book, quote: concept.quote, page: concept.page, checked: concept.checked)
            }
        }
        .card()
    }
}

/// One to five dots.
struct Weight: View {
    @Environment(\.theme) private var t
    let value: Int

    var body: some View {
        HStack(spacing: 3) {
            ForEach(1..<6, id: \.self) { i in Circle().fill(i <= value ? t.accent : t.text.opacity(0.15)).frame(width: 6, height: 6) }
        }
        .accessibilityLabel("\(value) of 5")
    }
}

/// A labelled piece of text with its icon; nothing when the text is empty.
struct Point: View {
    @Environment(\.theme) private var t
    private let glyph: Glyph
    private let label: String
    private let text: String
    private let tint: Color?

    init(_ glyph: Glyph, _ label: String, _ text: String, tint: Color? = nil) {
        self.glyph = glyph
        self.label = label
        self.text = text
        self.tint = tint
    }

    var body: some View {
        if !text.isEmpty {
            HStack(alignment: .top, spacing: 11) {
                GlyphView(glyph, size: 22, tint: tint).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(Fonts.strong(13)).foregroundStyle(tint ?? t.accent)
                    Text(text).font(Fonts.body(15)).foregroundStyle(t.text).lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

/// The passage behind an idea. Only words that really stand in the book are shown as a quote.
struct QuoteLine: View {
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    let book: Book
    let quote: String
    let page: Int?
    let checked: Bool

    var body: some View {
        if checked, !quote.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("“\(quote)”").font(Fonts.quote(16)).foregroundStyle(t.text).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                if let p = page { PageChip(book: book, page: p, quote: quote) }
            }
            .padding(.leading, 14)
            .overlay(alignment: .leading) { Capsule().fill(t.accent.opacity(0.6)).frame(width: 3) }
        } else if let p = page {
            HStack(spacing: 8) {
                Text("From the book:").font(Fonts.label(13)).foregroundStyle(t.soft)
                PageChip(book: book, page: p)
            }
        }
    }
}

/// "p. 57": opens the page.
struct PageChip: View {
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    let book: Book
    let page: Int
    var quote = ""

    var body: some View {
        Button { router.read(book.id, page: page, quote: quote) } label: {
            HStack(spacing: 4) {
                Image(systemName: "book").font(.system(size: 11, weight: .semibold))
                Text("p. \(page)").font(Fonts.strong(13))
            }
            .foregroundStyle(t.accent)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule().fill(t.accent.opacity(0.12)))
        }
        .buttonStyle(RowButton())
        .accessibilityLabel("Page \(page)")
    }
}

struct RenameSheet: View {
    @EnvironmentObject private var library: Library
    @Environment(\.theme) private var t
    @Environment(\.dismiss) private var dismiss
    let book: Book
    @State private var title = ""
    @State private var author = ""

    init(book: Book) {
        self.book = book
        _title = State(initialValue: book.title)
        _author = State(initialValue: book.author ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Title and author").font(Fonts.title(24)).foregroundStyle(t.title)
            Field("Title", text: $title)
            Field("Author", text: $author)
            Button("Save") {
                library.update(book.id) {
                    $0.title = title.trimmed.nilIfEmpty ?? $0.title
                    $0.author = author.trimmed.nilIfEmpty
                }
                dismiss()
            }
            .buttonStyle(MainButton())
            Spacer(minLength: 0)
        }
        .padding(20)
        .screen()
        .presentationDetents([.medium])
    }
}

/// A text field in the app's look. `lines` above 1 makes it grow.
struct Field: View {
    @Environment(\.theme) private var t
    private let hint: String
    @Binding private var text: String
    private let lines: Int

    init(_ hint: String, text: Binding<String>, lines: Int = 1) {
        self.hint = hint
        _text = text
        self.lines = lines
    }

    var body: some View {
        TextField(hint, text: $text, axis: lines > 1 ? .vertical : .horizontal)
            .lineLimit(lines > 1 ? lines...max(lines, 14) : 1...1)
            .font(Fonts.body(16))
            .foregroundStyle(t.text)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: Corner.control, style: .continuous).fill(t.raised))
            .overlay(RoundedRectangle(cornerRadius: Corner.control, style: .continuous).strokeBorder(t.line, lineWidth: 1))
    }
}

struct PasswordSheet: View {
    @EnvironmentObject private var library: Library
    @Environment(\.theme) private var t
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var word = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                HeroGlyph(.lock, size: 64)
                Text("This file asks for a password").font(Fonts.title(22)).foregroundStyle(t.title)
            }
            SecureField("Password of the file", text: $word)
                .textContentType(.oneTimeCode)
                .font(Fonts.body(17))
                .padding(14)
                .background(RoundedRectangle(cornerRadius: Corner.control, style: .continuous).fill(t.raised))
            Text("It is kept in this phone's keychain, so that the pages can be shown later.").font(Fonts.label(13)).foregroundStyle(t.soft)
            Button("Open") {
                library.runImport(id, password: word)
                dismiss()
            }
            .buttonStyle(MainButton())
            .disabled(word.isEmpty)
            Spacer(minLength: 0)
        }
        .padding(20)
        .screen()
        .presentationDetents([.medium])
    }
}
