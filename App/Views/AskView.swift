import SwiftUI

/// "Ask the book": answers from its pages, with the page numbers.
struct AskView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var engine: Engine
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    let id: String
    @State private var text = ""
    @State private var clearing = false
    @AppStorage(Pref.asker) private var asker = ClaudeModel.default
    @FocusState private var focused: Bool

    var body: some View {
        if let b = library.book(id) {
            let chat = library.notes(id).chat
            let live = engine.asking[id]
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if chat.isEmpty, live == nil { empty(b) }
                        ForEach(chat) { l in ChatRow(book: b, line: l).id(l.id) }
                        if let l = live {
                            VStack(alignment: .leading, spacing: 10) {
                                if !l.text.isEmpty { AnswerText(book: b, text: l.text) }
                                HStack(spacing: 10) {
                                    Dots()
                                    Text(l.line).font(Fonts.label(14)).foregroundStyle(t.soft).lineLimit(2)
                                }
                            }
                            .id("live")
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(18)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: chat.count) { _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
                .onChange(of: live?.text.count ?? 0) { n in if n % 6 == 0 { proxy.scrollTo("end", anchor: .bottom) } }
                .task { proxy.scrollTo("end", anchor: .bottom) }
            }
            .screen()
            .navigationTitle("Ask the book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Picker("Who answers", selection: $asker) { ForEach(ClaudeModel.all) { m in Text(m.name).tag(m.id) } }
                        if !chat.isEmpty { Button(role: .destructive) { clearing = true } label: { Label("Clear this talk", systemImage: "trash") } }
                    } label: { Text(ClaudeModel.named(asker).name).font(Fonts.strong(14)) }
                }
            }
            .safeAreaInset(edge: .bottom) { bar(b, live != nil) }
            .confirmationDialog("Clear this talk?", isPresented: $clearing, titleVisibility: .visible) {
                Button("Clear", role: .destructive) { library.updateNotes(id) { $0.chat = [] } }
            }
            .onAppear { if let u = router.unsent.removeValue(forKey: id) { text = u } }
        }
    }

    private func empty(_ b: Book) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            EmptyState(glyph: .ask, title: "Ask \(b.title)", text: "Claude looks things up in your copy and tells you the page. Every page number opens the page.")
            ForEach(["What is the one thing I should do differently tomorrow?", "Where does the author contradict themselves?", "When would this advice backfire?"], id: \.self) { q in
                Button { send(q) } label: {
                    HStack {
                        Text(q).font(Fonts.body(16)).foregroundStyle(t.text).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up").foregroundStyle(t.accent)
                    }
                    .card(padding: 14)
                }
                .buttonStyle(RowButton())
            }
        }
    }

    private func bar(_ b: Book, _ busy: Bool) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Ask about this book", text: $text, axis: .vertical)
                .lineLimit(1...6)
                .font(Fonts.body(16))
                .foregroundStyle(t.text)
                .focused($focused)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(t.raised))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(t.line, lineWidth: 1))
            Button { busy ? engine.stopAsking(id) : send(text) } label: {
                Image(systemName: busy ? "stop.fill" : "arrow.up")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(t.onAccent)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(t.accent))
            }
            .disabled(!busy && text.trimmed.isEmpty)
            .opacity(!busy && text.trimmed.isEmpty ? 0.45 : 1)
            .accessibilityLabel(busy ? "Stop" : "Send")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(t.bg.opacity(0.94).ignoresSafeArea())
    }

    private func send(_ q: String) {
        guard library.hasKey || library.testKey != nil else {
            library.say("Add your Claude key in Me first.")
            return
        }
        Haptic.tap()
        text = ""
        engine.ask(id, q)
    }
}

private struct ChatRow: View {
    @Environment(\.theme) private var t
    let book: Book
    let line: ChatLine

    var body: some View {
        if line.mine {
            Text(line.text).font(Fonts.body(16)).foregroundStyle(t.text)
                .padding(.horizontal, 15).padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(t.raised))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 46)
                .textSelection(.enabled)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                AnswerText(book: book, text: line.text)
                let cited = Answers.pages(in: line.text, last: book.pages)
                if !cited.isEmpty { Flow(spacing: 7) { ForEach(cited, id: \.self) { PageChip(book: book, page: $0) } } }
            }
        }
    }
}

/// An answer with light Markdown; page numbers in it can be tapped.
struct AnswerText: View {
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    let book: Book
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { _, b in
                switch b {
                case .heading(let s): Text(Self.styled(s)).font(Fonts.heading(18)).foregroundStyle(t.title)
                case .item(let mark, let s):
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text(mark).font(Fonts.strong(15)).foregroundStyle(t.accent)
                        Text(Self.styled(s)).font(Fonts.body(16)).foregroundStyle(t.text).lineSpacing(3)
                    }
                case .quote(let s):
                    Text(Self.styled(s)).font(Fonts.quote(16)).foregroundStyle(t.text).lineSpacing(3).padding(.leading, 13)
                        .overlay(alignment: .leading) { Capsule().fill(t.accent.opacity(0.6)).frame(width: 3) }
                case .text(let s): Text(Self.styled(s)).font(Fonts.body(16)).foregroundStyle(t.text).lineSpacing(4)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
        .tint(t.accent)
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "enforcement", url.host == "page", let n = Int(url.lastPathComponent) else { return .discarded }
            router.read(book.id, page: n)
            return .handled
        })
    }

    enum Block: Equatable { case heading(String), item(String, String), quote(String), text(String) }

    static func blocks(_ s: String) -> [Block] {
        var out: [Block] = []
        for raw in s.components(separatedBy: "\n") {
            let l = raw.trimmed
            if l.isEmpty || l == "---" { continue }
            if l.hasPrefix("#") {
                out.append(.heading(l.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)))
            } else if l.hasPrefix("- ") || l.hasPrefix("* ") || l.hasPrefix("• ") {
                out.append(.item("•", String(l.dropFirst(2))))
            } else if let r = l.range(of: "^\\d{1,2}[.)] ", options: .regularExpression) {
                out.append(.item(String(l[r]).trimmed, String(l[r.upperBound...])))
            } else if l.hasPrefix(">") {
                out.append(.quote(l.drop(while: { $0 == ">" || $0 == " " }).description))
            } else {
                out.append(.text(l))
            }
        }
        return out
    }

    static func styled(_ s: String) -> AttributedString {
        let linked = s.replacingOccurrences(of: "\\[(pp?\\.\\s*(\\d+)[^\\]]*)\\](?!\\()", with: "[$1](enforcement://page/$2)", options: .regularExpression)
        let o = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: linked, options: o)) ?? AttributedString(s)
    }
}
