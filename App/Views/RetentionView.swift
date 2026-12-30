import SwiftUI
import WebKit

/// The crux of a book as pictures that are hard to forget, in five memory systems, with tests in Buzan's rhythm.
struct RetentionView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var engine: Engine
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    let id: String

    enum Mode: String, CaseIterable {
        case pictures = "Pictures", link = "Story", pegs = "Numbers", walk = "Walk", map = "Mind map", letters = "Letters"
    }

    @State private var mode: Mode = .pictures
    @State private var card = 0
    @AppStorage(Pref.writer) private var writer = ClaudeModel.default
    @AppStorage(Pref.drawings) private var drawings = true

    var body: some View {
        if let b = library.book(id) {
            let notes = library.notes(id)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Retention").font(Fonts.title(30)).foregroundStyle(t.title)
                            Text(b.title).font(Fonts.body(15)).foregroundStyle(t.soft)
                        }
                        .padding(.top, 6)
                        .id("top")
                        if let j = engine.job(book: id) ?? engine.anyJob(book: id) { JobCard(job: j) }
                        if let r = notes.retention {
                            made(b, r)
                        } else if engine.anyJob(book: id) == nil {
                            start(b, notes)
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
                if notes.retention != nil {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Menu {
                            Button { run([.retention, .draw]) } label: { Label("Make new pictures", systemImage: "arrow.clockwise") }.disabled(engine.anyJob(book: id) != nil)
                        } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("More")
                    }
                }
            }
        }
    }

    private func start(_ b: Book, _ n: BookNotes) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HeroGlyph(.brain, size: 96).frame(maxWidth: .infinity)
            Text("Pictures you can't forget").font(Fonts.title(23)).foregroundStyle(t.title).frame(maxWidth: .infinity)
            Text("The 7 to 10 ideas that matter most become keywords, and every keyword becomes an absurd, moving scene after Harry Lorayne and Tony Buzan. Recall the scene and the idea comes with it. Then the app tests you: after 10 minutes, a day, a week, a month and six months.")
                .font(Fonts.body(16)).foregroundStyle(t.text).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            if n.parts.isEmpty {
                Text("The book has to be analysed first.").font(Fonts.body(15)).foregroundStyle(t.warn)
                Button("Analyse this book") { router.sheet = .run(RunTarget(kind: .book, book: id)) }.buttonStyle(MainButton())
            } else {
                ModelPicker(label: "Makes the pictures", choice: $writer)
                Toggle("Draw them too", isOn: $drawings).font(Fonts.strong(16)).foregroundStyle(t.text).tint(t.accent)
                Button("Make them, about \(Estimate.dollars(Estimate.cost(.init(retention: true, drawings: drawings ? 8 : 0, writer: writer))))") { run(drawings ? [.retention, .draw] : [.retention]) }
                    .buttonStyle(MainButton())
            }
        }
        .card(padding: 18)
    }

    private func run(_ steps: [Job.Step]) {
        guard library.hasKey || library.testKey != nil else {
            router.tab = .me
            return
        }
        let s = library.situations(of: id).first { !$0.rounds.isEmpty }
        _ = s
        engine.start(Job(book: id, situation: nil, steps: steps, reader: writer, writer: writer))
    }

    @ViewBuilder
    private func made(_ b: Book, _ r: Retention) -> some View {
        Text(r.crux).font(Fonts.title(20)).foregroundStyle(t.title).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        TestRow(book: b, retention: r)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { ForEach(Mode.allCases, id: \.self) { m in Chip(text: m.rawValue, on: mode == m) { mode = m } } }
        }
        .id("modes")
        switch mode {
        case .pictures: deck(b, r)
        case .link: story(r)
        case .pegs: pegs(r)
        case .walk: walk(r)
        case .map: map(r)
        case .letters: letters(r)
        }
        Text("Made \(Clock.ago(r.made)) · \(r.models)").font(Fonts.label(12)).foregroundStyle(t.soft)
    }

    // MARK: Pictures

    private func deck(_ b: Book, _ r: Retention) -> some View {
        let i = min(card, r.pictures.count - 1)
        let p = r.pictures[i]
        let missing = r.pictures.filter { $0.svg == nil }.count
        return VStack(alignment: .leading, spacing: 16) {
            PictureCard(book: b, picture: p)
                .id(p.id)
                .transition(.opacity)
                .gesture(DragGesture(minimumDistance: 30).onEnded { d in
                    guard abs(d.translation.width) > abs(d.translation.height) else { return }
                    step(d.translation.width < 0 ? 1 : -1, r.pictures.count)
                })
            HStack {
                Button { step(-1, r.pictures.count) } label: { Image(systemName: "chevron.left").frame(width: 24, height: 20) }.buttonStyle(QuietButton()).disabled(i == 0).accessibilityLabel("Previous picture")
                Spacer()
                Text("\(i + 1) of \(r.pictures.count)").font(Fonts.strong(15)).foregroundStyle(t.soft)
                Spacer()
                Button { step(1, r.pictures.count) } label: { Image(systemName: "chevron.right").frame(width: 24, height: 20) }.buttonStyle(QuietButton()).disabled(i == r.pictures.count - 1).accessibilityLabel("Next picture")
            }
            if missing > 0, engine.anyJob(book: id) == nil {
                Button("Draw the \(missing == r.pictures.count ? "pictures" : "\(missing) missing"), about \(Estimate.dollars(Estimate.cost(.init(drawings: missing, writer: writer))))") { run([.draw]) }.buttonStyle(QuietButton())
            }
        }
    }

    private func step(_ by: Int, _ count: Int) {
        Haptic.soft()
        withAnimation(.easeInOut(duration: 0.22)) { card = min(max(card + by, 0), count - 1) }
    }

    // MARK: The other systems

    private func intro(_ g: Glyph, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            GlyphView(g, size: 28)
            Text(text).font(Fonts.body(15)).foregroundStyle(t.soft).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func story(_ r: Retention) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            intro(.chain, "Lorayne's link: every picture crashes into the next one. Run through it with your eyes closed; the first brings back all the others.")
            ForEach(Array(r.pictures.enumerated()), id: \.element.id) { i, p in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Badge(number: p.number, color: p.color)
                        Text(p.keyword).font(Fonts.heading(18)).foregroundStyle(t.title)
                    }
                    Text(p.scene).font(Fonts.body(15)).foregroundStyle(t.text).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    if !p.link.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: i == r.pictures.count - 1 ? "arrow.uturn.up" : "arrow.down").font(.system(size: 13, weight: .bold)).foregroundStyle(Color(hex: p.color)).padding(.top, 3)
                            Text(p.link).font(Fonts.quote(15)).foregroundStyle(t.text).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.top, 2)
                    }
                }
                .card()
            }
        }
    }

    private func pegs(_ r: Retention) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            intro(.peg, "Lorayne's pegs: each number has a fixed picture (1 tie, 2 Noah, 3 Ma …). The idea hangs on it, so you can call up number 6 without going through the first five.")
            ForEach(r.pictures) { p in
                HStack(alignment: .top, spacing: 14) {
                    Badge(number: p.number, color: p.color)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("\(p.peg) → \(p.keyword)").font(Fonts.heading(17)).foregroundStyle(t.title)
                        Text(p.pegScene).font(Fonts.body(15)).foregroundStyle(t.text).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .card(padding: 14)
            }
        }
    }

    private func walk(_ r: Retention) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            intro(.walk, "A walk through a home you know. Go from place to place; the picture is waiting there.").padding(.bottom, 16)
            ForEach(Array(r.pictures.enumerated()), id: \.element.id) { i, p in
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 0) {
                        Badge(number: p.number, color: p.color)
                        if i < r.pictures.count - 1 { Rectangle().fill(t.line).frame(width: 2).frame(maxHeight: .infinity) }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(p.place.capitalizedFirst).font(Fonts.heading(17)).foregroundStyle(t.title)
                        Text(p.placeScene).font(Fonts.body(15)).foregroundStyle(t.text).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                        Text(p.keyword).font(Fonts.strong(14)).foregroundStyle(t.accent)
                    }
                    .padding(.bottom, 20)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func map(_ r: Retention) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            intro(.mindmap, "Buzan's mind map: one image in the middle, one word on each branch, a colour for each. Draw it once by hand from memory; that is worth ten readings.")
            MindMap(center: r.center, branches: r.branches).card(padding: 8)
        }
    }

    private func letters(_ r: Retention) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            intro(.text, "First letters: the order in one line.")
            Text(r.letters).font(Fonts.title(26)).foregroundStyle(t.title).fixedSize(horizontal: false, vertical: true)
            Text(r.lettersMeaning).font(Fonts.body(15)).foregroundStyle(t.text).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            Divider().overlay(t.line)
            ForEach(r.pictures) { p in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(String(p.keyword.prefix(1)).uppercased()).font(.system(size: 26, weight: .bold, design: .serif)).foregroundStyle(t.accent).frame(width: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.keyword).font(Fonts.strong(16)).foregroundStyle(t.text)
                        Text(p.idea).font(Fonts.body(14)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .card(padding: 18)
    }
}

struct Badge: View {
    let number: Int
    let color: String

    var body: some View {
        let c = RGB(hex: color) ?? RGB(r: 0.5, g: 0.5, b: 0.5)
        let dark = RGB(hex: "#14110C")!, light = RGB(hex: "#FFFFFF")!
        Text("\(number)")
            .font(.system(size: 16, weight: .bold, design: .serif))
            .foregroundStyle(Color(c.contrast(with: light) >= c.contrast(with: dark) ? light : dark))
            .frame(width: 34, height: 34)
            .background(Circle().fill(Color(c)))
    }
}

/// How the recall is going, and the button to test it.
struct TestRow: View {
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    let book: Book
    let retention: Retention

    var body: some View {
        HStack(spacing: 14) {
            HeroGlyph(.test, size: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Fonts.heading(17)).foregroundStyle(t.title)
                Text(line).font(Fonts.body(14)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    ForEach(0..<Retention.rhythm.count, id: \.self) { i in Capsule().fill(i < retention.stage ? t.accent : t.text.opacity(0.15)).frame(width: 22, height: 5) }
                }
                .padding(.top, 3)
                .accessibilityLabel("\(retention.stage) of \(Retention.rhythm.count) reviews passed")
            }
            Spacer(minLength: 0)
            Button("Test me") { router.cover = .test(book.id) }.buttonStyle(QuietButton())
        }
        .card(padding: 14)
        .id("test")
    }

    private var title: String {
        guard let r = retention.results.last else { return "Look at them once, then test" }
        return "Last time \(r.right) of \(r.of)"
    }

    private var line: String {
        if retention.stage >= Retention.rhythm.count { return "All five reviews passed. It is yours." }
        guard let d = retention.due else { return "Reviews come after 10 minutes, a day, a week, a month and six months." }
        return d <= Date() ? "The next review is due now." : "Next review \(Self.until(d))."
    }

    static func until(_ d: Date, now: Date = Date()) -> String {
        let s = d.timeIntervalSince(now)
        if s < 3_600 { return "in \(max(1, Int((s / 60).rounded(.up)))) min" }
        if Calendar.current.isDateInToday(d) { return "today at \(Clock.time(d))" }
        return "on " + Clock.format(d, "EEE d MMM, h:mm a")
    }
}

/// One memory picture: the drawing, the keyword, the scene, and what it stands for.
struct PictureCard: View {
    @Environment(\.theme) private var t
    let book: Book
    let picture: MemoryPicture

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Drawing(picture: picture).frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
            HStack(spacing: 12) {
                Badge(number: picture.number, color: picture.color)
                Text(picture.keyword).font(Fonts.title(27)).foregroundStyle(t.title)
                Spacer(minLength: 0)
                if let p = picture.page { PageChip(book: book, page: p) }
            }
            Text(picture.scene).font(Fonts.body(17)).foregroundStyle(t.text).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            Point(.concept, "The idea", picture.idea)
            Point(.key, "What stands for what", picture.decode)
            Point(.text, "The word behind it", picture.sound)
        }
        .card(padding: 16)
    }
}

/// The drawing made for a picture, moving; a coloured tile with the keyword until there is one.
struct Drawing: View {
    @Environment(\.theme) private var t
    let picture: MemoryPicture

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Corner.control, style: .continuous)
        ZStack {
            if let svg = picture.svg {
                SVGView(svg: svg)
            } else {
                let c = RGB(hex: picture.color) ?? RGB(r: 0.5, g: 0.5, b: 0.5)
                LinearGradient(colors: [Color(c), Color(c.mix(RGB(r: 0, g: 0, b: 0), 0.45))], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 14) {
                    Text("\(picture.number)").font(.system(size: 92, weight: .black, design: .serif)).foregroundStyle(.white.opacity(0.28))
                    Text(picture.keyword).font(.system(size: 38, weight: .bold, design: .serif)).foregroundStyle(.white).multilineTextAlignment(.center).minimumScaleFactor(0.6)
                }
                .padding(20)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(t.text.opacity(0.10), lineWidth: 1))
        .accessibilityLabel("Drawing: \(picture.scene)")
    }
}

/// Shows a drawing. No scripts run in it and nothing can be loaded from outside.
struct SVGView: UIViewRepresentable {
    let svg: String

    func makeUIView(context: Context) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.defaultWebpagePreferences.allowsContentJavaScript = false
        c.websiteDataStore = .nonPersistent()
        let w = WKWebView(frame: .zero, configuration: c)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.scrollView.isScrollEnabled = false
        w.scrollView.contentInsetAdjustmentBehavior = .never
        w.isUserInteractionEnabled = false
        return w
    }

    func updateUIView(_ w: WKWebView, context: Context) {
        guard context.coordinator.shown != svg.hashValue else { return }
        context.coordinator.shown = svg.hashValue
        w.loadHTMLString("""
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <style>html,body{margin:0;padding:0;height:100%;overflow:hidden;background:transparent}svg{display:block;width:100vw;height:100vh}</style>
        </head><body>\(svg)</body></html>
        """, baseURL: nil)
    }

    func makeCoordinator() -> Shown { Shown() }
    final class Shown { var shown: Int? }
}

/// A mind map in Buzan's manner, laid out for a phone: the image in the middle, branches to both sides, one word each.
struct MindMap: View {
    @Environment(\.theme) private var t
    let center: String
    let branches: [MindBranch]

    private let row: CGFloat = 27
    private let gap: CGFloat = 20

    private struct Side { var items: [(MindBranch, CGFloat, CGFloat)] = []; var height: CGFloat = 0 }

    /// Each branch with its top and its height, in one column.
    private func column(_ list: [MindBranch]) -> Side {
        var s = Side()
        for b in list {
            let h = max(2, CGFloat(b.twigs.count)) * row
            s.items.append((b, s.height, h))
            s.height += h + gap
        }
        s.height = max(0, s.height - gap)
        return s
    }

    var body: some View {
        let right = column(branches.enumerated().filter { $0.offset % 2 == 0 }.map { $0.element })
        let left = column(branches.enumerated().filter { $0.offset % 2 == 1 }.map { $0.element })
        let height = max(max(right.height, left.height), 220) + 24
        GeometryReader { g in
            let w = g.size.width
            Canvas { c, size in
                let mid = CGPoint(x: w / 2, y: height / 2)
                draw(&c, right, 1, mid, w, height)
                draw(&c, left, -1, mid, w, height)
                let r = min(w * 0.15, 58)
                let disc = CGRect(x: mid.x - r * 1.15, y: mid.y - r, width: r * 2.3, height: r * 2)
                c.fill(Path(ellipseIn: disc), with: .color(t.raised))
                c.stroke(Path(ellipseIn: disc), with: .color(t.accent), lineWidth: 3)
                let words = c.resolve(Text(center).font(.system(size: 13, weight: .bold, design: .serif)).foregroundColor(t.title))
                let fit = words.measure(in: CGSize(width: r * 1.85, height: r * 1.7))
                c.draw(words, in: CGRect(x: mid.x - fit.width / 2, y: mid.y - fit.height / 2, width: fit.width, height: fit.height))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Mind map: \(center). " + branches.map { "\($0.word): \($0.twigs.joined(separator: ", "))" }.joined(separator: ". "))
    }

    private func draw(_ c: inout GraphicsContext, _ side: Side, _ way: CGFloat, _ mid: CGPoint, _ w: CGFloat, _ height: CGFloat) {
        let top = (height - side.height) / 2
        let wordX = mid.x + way * w * 0.245
        let twigX = mid.x + way * w * 0.36
        for (b, y, h) in side.items {
            let color = Color(shown(b.color))
            let at = CGPoint(x: wordX, y: top + y + h / 2)
            var arm = Path()
            arm.move(to: CGPoint(x: mid.x + way * 20, y: mid.y))
            arm.addCurve(to: CGPoint(x: at.x - way * 10, y: at.y + 11), control1: CGPoint(x: mid.x + way * w * 0.13, y: mid.y), control2: CGPoint(x: mid.x + way * w * 0.12, y: at.y + 11))
            arm.addLine(to: CGPoint(x: at.x + way * w * 0.07, y: at.y + 11))
            c.stroke(arm, with: .color(color), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            let word = c.resolve(Text(b.word).font(.system(size: 14, weight: .bold)).foregroundColor(t.title))
            let size = word.measure(in: CGSize(width: w * 0.21, height: 40))
            c.draw(word, in: CGRect(x: at.x - size.width / 2 + way * 4, y: at.y + 6 - size.height, width: size.width, height: size.height))
            for (i, twig) in b.twigs.enumerated() {
                let ty = top + y + (h - CGFloat(b.twigs.count) * row) / 2 + (CGFloat(i) + 0.5) * row
                var p = Path()
                p.move(to: CGPoint(x: at.x + way * w * 0.07, y: at.y + 11))
                p.addCurve(to: CGPoint(x: twigX, y: ty + 9), control1: CGPoint(x: at.x + way * w * 0.1, y: at.y + 11), control2: CGPoint(x: twigX - way * 14, y: ty + 9))
                p.addLine(to: CGPoint(x: mid.x + way * (w / 2 - 6), y: ty + 9))
                c.stroke(p, with: .color(color.opacity(0.75)), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                let label = c.resolve(Text(twig).font(.system(size: 12, weight: .medium)).foregroundColor(t.text))
                let s = label.measure(in: CGSize(width: w * 0.135, height: 30))
                let x = way > 0 ? twigX + 2 : twigX - 2 - s.width
                c.draw(label, in: CGRect(x: x, y: ty + 7 - s.height, width: s.width, height: s.height))
            }
        }
    }

    /// Branch colours are the drawer's; on black and white, and where they would vanish, they follow the theme.
    private func shown(_ hex: String) -> RGB {
        let c = RGB(hex: hex) ?? RGB(r: 0.5, g: 0.5, b: 0.5)
        let bg = RGB(hex: t.palette.surface) ?? RGB(r: 1, g: 1, b: 1)
        if t.palette.id == "oled" || t.palette.id == "kindle" { return RGB(hex: t.palette.text) ?? c }
        return c.contrast(with: bg) >= 2 ? c : c.mix(RGB(hex: t.palette.text) ?? c, 0.45)
    }
}

/// "Test me": number by number, first from memory, then the picture.
struct RecallView: View {
    @EnvironmentObject private var library: Library
    @Environment(\.theme) private var t
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var order: [Int] = []
    @State private var at = 0
    @State private var shown = false
    @State private var hint = false
    @State private var right = 0
    @State private var missed: [Int] = []
    @State private var finished = false

    var body: some View {
        ZStack {
            Backdrop()
            if let b = library.book(id), let r = library.notes(id).retention, !order.isEmpty {
                if finished { result(b, r) } else if let p = r.pictures[safe: order[at]] { question(b, r, p) }
            } else {
                EmptyState(glyph: .brain, title: "No pictures yet", text: "Make the Retention section first.")
            }
        }
        .overlay(alignment: .topTrailing) { CloseButton { dismiss() } }
        .onAppear { if order.isEmpty { order = Array((library.notes(id).retention?.pictures ?? []).indices) } }
    }

    private func question(_ b: Book, _ r: Retention, _ p: MemoryPicture) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 18) {
                    Text("\(at + 1) of \(order.count)").font(Fonts.label(14)).foregroundStyle(t.soft).padding(.top, 26)
                    Bar(value: Double(at) / Double(order.count)).padding(.horizontal, 60)
                    if shown {
                        Drawing(picture: p).aspectRatio(1, contentMode: .fit).frame(maxWidth: 380)
                        Text(p.keyword).font(Fonts.title(32)).foregroundStyle(t.title)
                        Text(p.idea).font(Fonts.body(18)).foregroundStyle(t.text).lineSpacing(4).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        Text(p.decode).font(Fonts.body(15)).foregroundStyle(t.soft).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("\(p.number)").font(.system(size: 150, weight: .black, design: .serif)).foregroundStyle(t.accent).padding(.top, 30)
                        Text(p.peg).font(Fonts.title(30)).foregroundStyle(t.title)
                        Text(at == 0 ? "Close your eyes. What happens in the picture? Which idea is it?" : "What is happening here? Which idea is it?")
                            .font(Fonts.body(17)).foregroundStyle(t.soft).multilineTextAlignment(.center)
                        if hint { Text(p.place.isEmpty ? p.pegScene : "It is waiting at the \(p.place.lowercased()).").font(Fonts.quote(17)).foregroundStyle(t.text).multilineTextAlignment(.center) }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
            }
            HStack(spacing: 12) {
                if shown {
                    Button("Missed it") { next(false, r) }.buttonStyle(QuietButton())
                    Button("I had it") { next(true, r) }.buttonStyle(MainButton())
                } else {
                    Button("Hint") { withAnimation { hint = true } }.buttonStyle(QuietButton()).disabled(hint)
                    Button("Show") {
                        Haptic.soft()
                        withAnimation(.easeOut(duration: 0.25)) { shown = true }
                    }
                    .buttonStyle(MainButton())
                }
            }
            .padding(20)
        }
    }

    private func next(_ had: Bool, _ r: Retention) {
        if had { right += 1; Haptic.tap() } else { missed.append(order[at]); Haptic.warn() }
        if at + 1 < order.count {
            withAnimation(.easeOut(duration: 0.2)) {
                shown = false
                hint = false
                at += 1
            }
        } else {
            library.updateNotes(id) { n in n.retention = n.retention.map { Recall.passed($0, right: right, of: order.count) } }
            Reminders.refresh(library)
            Task { await Reminders.allow() }
            withAnimation { finished = true }
            Haptic.success()
        }
    }

    private func result(_ b: Book, _ r: Retention) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                ScoreRing(value: Double(right) / Double(max(1, order.count)), size: 170, label: "recalled").padding(.top, 60)
                Text(right == order.count ? "All of them" : "\(right) of \(order.count)").font(Fonts.title(30)).foregroundStyle(t.title)
                Text(r.stage >= Retention.rhythm.count ? "All five reviews passed. It is yours." : "The next review comes \(r.due.map { TestRow.until($0) } ?? "later").")
                    .font(Fonts.body(17)).foregroundStyle(t.soft).multilineTextAlignment(.center)
                if !missed.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Look at these again, and make the picture sillier in your head").font(Fonts.strong(15)).foregroundStyle(t.accent)
                        ForEach(missed, id: \.self) { i in
                            if let p = r.pictures[safe: i] {
                                HStack(alignment: .top, spacing: 12) {
                                    Badge(number: p.number, color: p.color)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(p.keyword).font(Fonts.strong(16)).foregroundStyle(t.text)
                                        Text(p.scene).font(Fonts.body(14)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                    }
                    .card()
                }
                Button("Done") { dismiss() }.buttonStyle(MainButton())
            }
            .padding(24)
        }
    }
}
