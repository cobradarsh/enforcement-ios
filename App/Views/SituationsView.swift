import SwiftUI

struct SituationsView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    TabHeading(title: "Situations", line: "Describe where you want to use a book. You get what to do, how, and above all when.").id("top")
                    if library.situations.isEmpty {
                        EmptyState(glyph: .situation, title: "Nothing described yet",
                                   text: library.books.isEmpty ? "Add a book first. Then say what is coming up: a negotiation, a hard talk, a habit you want."
                                       : "What is coming up? A negotiation, a hard talk, a habit you want. Say it in your own words.",
                                   button: library.books.isEmpty ? "Add a book" : "Describe a situation") {
                            if library.books.isEmpty { router.tab = .library } else { router.sheet = .newSituation(book: nil, text: "") }
                        }
                    } else {
                        Button { router.sheet = .newSituation(book: nil, text: "") } label: { Label("Describe a situation", systemImage: "plus") }.buttonStyle(MainButton())
                        ForEach(library.situations) { s in
                            Button { router.push(.situation(s.id)) } label: { SituationRow(situation: s) }.buttonStyle(RowButton())
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
            .modifier(Scrolls(proxy: proxy))
        }
        .screen()
        .toolbar(.hidden, for: .navigationBar)
    }
}

struct SituationRow: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var engine: Engine
    @Environment(\.theme) private var t
    let situation: Situation

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if let b = library.book(situation.book) { BookCover(book: b, width: 46) }
            VStack(alignment: .leading, spacing: 6) {
                Text(situation.title).font(Fonts.heading(17)).foregroundStyle(t.title).lineLimit(2)
                Text(line).font(Fonts.body(14)).foregroundStyle(t.soft).lineLimit(2)
                HStack(spacing: 6) {
                    if let j = engine.job(situation: situation.id) {
                        Tag(j.state == .running ? "Being worked on" : "Paused", tint: j.state == .running ? t.accent : t.warn)
                    } else if situation.rounds.isEmpty {
                        Tag("No plan yet", tint: t.warn)
                    } else {
                        Tag("\(situation.rounds.last?.plan.moves.count ?? 0) moves", tint: t.good)
                    }
                    if let at = situation.at { Tag(Clock.day(at)) }
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(t.soft).padding(.top, 4)
        }
        .card(padding: 14)
    }

    private var line: String {
        let book = library.book(situation.book)?.title ?? ""
        return situation.rounds.isEmpty ? situation.text : "With \(book)"
    }
}

/// One book of a list to choose from.
struct BookChoice: View {
    @EnvironmentObject private var library: Library
    @Environment(\.theme) private var t
    let book: Book
    let on: Bool
    /// Instead of whether it is analysed.
    var line: String?
    let action: () -> Void

    var body: some View {
        Button { Haptic.tap(); action() } label: {
            HStack(spacing: 12) {
                BookCover(book: book, width: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(book.title).font(Fonts.strong(15)).foregroundStyle(t.text).lineLimit(2).multilineTextAlignment(.leading)
                    Text(line ?? (library.notes(book.id).report == nil ? "\(book.pages) pages, not analysed yet" : "Analysed")).font(Fonts.label(13)).foregroundStyle(t.soft)
                }
                Spacer(minLength: 0)
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 21)).foregroundStyle(on ? t.accent : t.soft)
            }
            .card(padding: 12)
        }
        .buttonStyle(RowButton())
    }
}

/// A situation that is described already, with another book: one from the library, or one that is uploaded now.
struct AnotherBookSheet: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var book = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                if let s = library.situation(id) {
                    let others = library.books.filter { $0.ready && $0.id != s.book }
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(s.title).font(Fonts.title(26)).foregroundStyle(t.title).fixedSize(horizontal: false, vertical: true)
                            Text(s.text).font(Fonts.quote(16)).foregroundStyle(t.soft).lineSpacing(3).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                            Text(s.rounds.isEmpty ? "Your description goes along as it is." : "Your description goes along as it is. The plan you have stays where it is.").font(Fonts.body(15)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
                        }
                        Text("A new book").font(Fonts.heading(18)).foregroundStyle(t.title)
                        UploadCard(situation: s)
                        if !others.isEmpty {
                            Text("Or one you have").font(Fonts.heading(18)).foregroundStyle(t.title)
                            ForEach(others) { b in BookChoice(book: b, on: book == b.id, line: there(s, b.id) == nil ? nil : "Has this situation already") { book = b.id } }
                        }
                    }
                    .padding(18)
                }
            }
            .screen()
            .navigationTitle("Another book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                if !book.isEmpty {
                    Button("Go on") { go() }
                        .buttonStyle(MainButton())
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .background(BottomBar())
                }
            }
        }
    }

    /// The same words with that book, when they are there already.
    private func there(_ s: Situation, _ book: String) -> Situation? { library.situations(of: book).first { $0.text == s.text } }

    private func go() {
        guard let s = library.situation(id), library.book(book) != nil else { return }
        if let old = there(s, book) {
            dismiss()
            router.show(.situation(old.id))
            return
        }
        let new = s.with(book: book)
        library.add(new)
        dismiss()
        router.show(.situation(new.id))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
            router.sheet = .run(RunTarget(kind: .plan, book: new.book, situation: new.id))
        }
    }
}

/// A situation for a book that is already here.
struct NewSituationSheet: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    @Environment(\.dismiss) private var dismiss
    @State private var book: String
    @State private var text: String
    @State private var goal = ""
    @State private var dated = false
    @State private var at = Date().addingTimeInterval(86_400)

    init(book: String?, text: String) {
        let ready = Library.shared.books.filter { $0.ready }
        _book = State(initialValue: book ?? ready.first?.id ?? "")
        _text = State(initialValue: text)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("What is coming up?").font(Fonts.title(26)).foregroundStyle(t.title)
                    Text("Say it as you would to a friend: who, what, when, what you are afraid of. The more real it is, the sharper the plan.")
                        .font(Fonts.body(15)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
                    Field("I am about to…", text: $text, lines: 6)
                    Field("What would be a good result? (optional)", text: $goal, lines: 2)
                    WhenRow(dated: $dated, at: $at).card(padding: 14)
                    Text("Which book?").font(Fonts.heading(18)).foregroundStyle(t.title)
                    ForEach(library.books.filter { $0.ready }) { b in BookChoice(book: b, on: book == b.id) { book = b.id } }
                }
                .padding(18)
            }
            .scrollDismissesKeyboard(.interactively)
            .screen()
            .navigationTitle("Situation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Button("Go on") { go() }
                    .buttonStyle(MainButton())
                    .disabled(text.trimmed.isEmpty || library.book(book) == nil)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(BottomBar())
            }
        }
    }

    private func go() {
        hideKeyboard()
        let s = Situation(book: book, text: text.trimmed, goal: goal.trimmed, at: dated ? at : nil)
        library.add(s)
        dismiss()
        router.show(.situation(s.id))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
            router.sheet = .run(RunTarget(kind: .plan, book: s.book, situation: s.id))
        }
    }
}
