import SwiftUI
import UIKit

/// Typefaces for reading.
enum ReadingFont: String, CaseIterable {
    case serif = "New York", georgia = "Georgia", palatino = "Palatino", charter = "Charter", sans = "San Francisco", avenir = "Avenir Next"

    var id: String {
        switch self {
        case .serif: return "serif"
        case .georgia: return "georgia"
        case .palatino: return "palatino"
        case .charter: return "charter"
        case .sans: return "sans"
        case .avenir: return "avenir"
        }
    }

    static func named(_ id: String) -> ReadingFont { allCases.first { $0.id == id } ?? .serif }

    func ui(_ size: CGFloat, bold: Bool = false) -> UIFont {
        let weight: UIFont.Weight = bold ? .semibold : .regular
        switch self {
        case .serif:
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            return base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? base
        case .sans: return .systemFont(ofSize: size, weight: weight)
        case .georgia: return UIFont(name: bold ? "Georgia-Bold" : "Georgia", size: size) ?? .systemFont(ofSize: size)
        case .palatino: return UIFont(name: bold ? "Palatino-Bold" : "Palatino-Roman", size: size) ?? .systemFont(ofSize: size)
        case .charter: return UIFont(name: bold ? "Charter-Bold" : "Charter-Roman", size: size) ?? .systemFont(ofSize: size)
        case .avenir: return UIFont(name: bold ? "AvenirNext-DemiBold" : "AvenirNext-Regular", size: size) ?? .systemFont(ofSize: size)
        }
    }
}

/// How a page's text is set, for both ways of reading.
struct PageStyle: Equatable {
    var font: String
    var size: Double
    var spacing: Double
    var theme: String

    /// One stored page: headings, paragraphs, list items, and the passage that was asked for in a light colour.
    /// `follows`: other text stands above it on the same screen.
    func set(_ page: BookPage, quote: String, follows: Bool = false) -> NSAttributedString {
        let t = Palette.named(theme)
        let face = ReadingFont.named(font)
        let ink = UIColor(hex: t.text)
        let out = NSMutableAttributedString()
        let paragraphs = page.text.components(separatedBy: "\n\n")
        for (i, raw) in paragraphs.enumerated() {
            var text = raw
            var level = 0
            while text.hasPrefix("#") { text.removeFirst(); level += 1 }
            text = level > 0 ? text.trimmed : text
            let p = NSMutableParagraphStyle()
            p.lineHeightMultiple = CGFloat(level > 0 ? 1.1 : spacing * 0.86)
            p.paragraphSpacing = CGFloat(size * (level > 0 ? 0.7 : 0.62))
            p.paragraphSpacingBefore = level > 0 && (i > 0 || follows) ? CGFloat(size * 0.7) : 0
            p.hyphenationFactor = level > 0 ? 0 : 0.9
            p.alignment = level > 0 ? .natural : .justified
            if text.hasPrefix("• ") { p.headIndent = CGFloat(size * 0.95); p.alignment = .natural }
            let f = level == 1 ? face.ui(CGFloat(size * 1.45), bold: true) : level > 1 ? face.ui(CGFloat(size * 1.16), bold: true) : face.ui(CGFloat(size))
            let ink = level > 0 ? UIColor(hex: t.title) : ink
            var look: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: ink, .paragraphStyle: p]
            if level > 0 { look[.heading] = true }
            out.append(NSAttributedString(string: text + (i == paragraphs.count - 1 ? "" : "\n"), attributes: look))
        }
        if !quote.isEmpty, let r = Marking.range(of: quote, in: out.string) {
            out.addAttribute(.backgroundColor, value: UIColor(hex: t.accent).withAlphaComponent(t.isDark ? 0.30 : 0.20), range: r)
        }
        return out
    }
}

private extension NSAttributedString.Key {
    static let heading = NSAttributedString.Key("enforcement.heading")
}

enum Marking {
    /// Where a quote stands in a text, no matter the line breaks, hyphens and quotation marks.
    static func range(of quote: String, in text: String) -> NSRange? {
        var flat = ""
        var at: [Int] = []
        var offset = 0
        for c in text {
            let n = String(c).utf16.count
            let p = Reading.plain(String(c))
            if !p.isEmpty {
                flat += p
                for _ in p { at.append(offset) }
            }
            offset += n
        }
        let longest = quote.replacingOccurrences(of: "…", with: "...").components(separatedBy: "...").map(Reading.plain).max { $0.count < $1.count } ?? ""
        guard longest.count >= 8 else { return nil }
        var want = longest
        // The passage may run on to the next page: then its beginning is marked.
        while want.count >= 24 || want == longest {
            if let r = flat.range(of: want) {
                let a = flat.distance(from: flat.startIndex, to: r.lowerBound), b = flat.distance(from: flat.startIndex, to: r.upperBound) - 1
                guard at.indices.contains(a), at.indices.contains(b) else { return nil }
                return NSRange(location: at[a], length: at[b] - at[a] + 1)
            }
            let shorter = String(want.prefix(want.count * 2 / 3))
            if shorter.count == want.count { break }
            want = shorter
            if want.count < 24 { break }
        }
        return nil
    }
}

struct ReaderView: View {
    @EnvironmentObject private var library: Library
    @Environment(\.theme) private var t
    @Environment(\.dismiss) private var dismiss
    let id: String
    let quote: String
    /// The page it was opened on: the quote stands there.
    private let first: Int
    @State private var page: Int
    @State private var pages: [BookPage] = []
    @State private var bars = true
    /// The bars were used, so they do not slide away by themselves.
    @State private var touched = false
    @State private var picture = false
    @State private var looks = false
    @State private var contents = false
    /// The page to jump to, and a count so that the same page can be asked for twice.
    @State private var jump: (page: Int, turn: Int)
    @AppStorage(Pref.font) private var font = "serif"
    @AppStorage(Pref.size) private var size = 19.0
    @AppStorage(Pref.spacing) private var spacing = 1.35
    /// "scroll", "turn" or empty: the Kindle theme turns pages, the others scroll.
    @AppStorage(Pref.turn) private var turn = ""

    init(id: String, page: Int, quote: String) {
        self.id = id
        self.quote = quote
        first = page
        _page = State(initialValue: page)
        _jump = State(initialValue: (page, 0))
    }

    private var turns: Bool { turn.isEmpty ? library.themeID == "kindle" : turn == "turn" }

    var body: some View {
        let style = PageStyle(font: font, size: size, spacing: spacing, theme: library.themeID)
        ZStack {
            t.bg.ignoresSafeArea()
            if let b = library.book(id), !pages.isEmpty {
                if picture {
                    OriginalPages(book: b, folder: library.folder(id), page: $page, count: pages.count) { toggle() }
                } else if turns {
                    TurningPages(pages: pages, flows: !PageSource.has(b), style: style, quote: quote, quotePage: first, jump: jump, covered: bars, page: $page) { toggle() }
                        .padding(.top, 46)
                        .padding(.bottom, 26)
                } else {
                    ScrollingPages(pages: pages, style: style, quote: quote, quotePage: first, jump: jump, page: $page) { toggle() }
                        .ignoresSafeArea(edges: .bottom)
                }
            } else {
                ProgressView()
            }
        }
        .overlay(alignment: .top) { if bars { top } }
        .overlay(alignment: .bottom) { bars ? AnyView(bottom) : AnyView(foot) }
        .statusBarHidden(!bars)
        .persistentSystemOverlays(bars ? .automatic : .hidden)
        .task {
            pages = await library.pages(id)
            if page > pages.count { page = max(1, pages.count) }
            // As on a Kindle: a moment to see where the buttons are, then only the page.
            guard turns, !UIAccessibility.isVoiceOverRunning else { return }
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if !Task.isCancelled, turns, bars, !touched, !picture { toggle() }
        }
        .onChange(of: page) { p in library.update(id) { $0.lastPage = p } }
        .sheet(isPresented: $looks) { Themed { LooksSheet() } }
        .sheet(isPresented: $contents) {
            Themed { ContentsSheet(id: id, pages: pages, page: page) { p in go(p) } }
        }
    }

    private func toggle() { withAnimation(.easeOut(duration: 0.18)) { bars.toggle() } }

    private func go(_ p: Int) {
        page = min(max(1, p), max(1, pages.count))
        jump = (page, jump.turn + 1)
    }

    private var top: some View {
        HStack(spacing: 4) {
            icon("xmark", "Close") { dismiss() }
            Spacer(minLength: 4)
            Text(library.book(id)?.title ?? "").font(Fonts.strong(14)).foregroundStyle(t.soft).lineLimit(1)
            Spacer(minLength: 4)
            if let b = library.book(id), PageSource.has(b) {
                icon(picture ? "text.alignleft" : "doc.richtext", picture ? "Text" : "Original page") {
                    picture.toggle()
                    if !picture { go(page) }
                }
            }
            icon("list.bullet", "Contents and search") { contents = true }
            icon("textformat.size", "Look") { looks = true }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(t.bg.ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) { Rectangle().fill(t.line).frame(height: 0.5) }
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button { touched = true; action() } label: { Image(systemName: name).font(.system(size: 17, weight: .medium)).foregroundStyle(t.text).frame(width: 42, height: 42) }
            .accessibilityLabel(label)
    }

    private var bottom: some View {
        VStack(spacing: 6) {
            Slider(value: Binding(get: { Double(page) }, set: { page = Int($0.rounded()) }), in: 1...Double(max(2, pages.count))) { editing in
                touched = true
                if !editing { go(page) }
            }
            .tint(t.accent)
            .disabled(pages.count < 2)
            HStack {
                Text(chapter).lineLimit(1)
                Spacer(minLength: 10)
                Text(where_)
            }
            .font(Fonts.label(13))
            .foregroundStyle(t.soft)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(t.bg.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(t.line).frame(height: 0.5) }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// While reading: just the page and how far, small, as on a Kindle.
    private var foot: some View {
        HStack {
            Text("Page \(page)")
            Spacer()
            Text("\(Int((Double(page) / Double(max(1, pages.count)) * 100).rounded()))%")
        }
        .font(.system(size: 11, weight: .medium, design: .serif))
        .foregroundStyle(t.soft)
        .padding(.horizontal, 24)
        .opacity(turns || picture ? 1 : 0)
        .allowsHitTesting(false)
    }

    private var chapter: String {
        guard let b = library.book(id), let p = pages[safe: page - 1] else { return "" }
        return b.sections[safe: p.section]?.title ?? ""
    }

    private var where_: String {
        let printed = pages[safe: page - 1]?.label.map { " (printed \($0))" } ?? ""
        return "Page \(page)\(printed) of \(pages.count)"
    }
}

// MARK: Scrolling

private struct ScrollingPages: View {
    @Environment(\.theme) private var t
    let pages: [BookPage]
    let style: PageStyle
    let quote: String
    let quotePage: Int
    let jump: (page: Int, turn: Int)
    @Binding var page: Int
    let tap: () -> Void
    @State private var ends = Ends()
    /// Where the top bar ends, on the screen.
    @State private var line: CGFloat = 0

    /// The ends of the pages now laid out, and whether each has gone under the top bar.
    private final class Ends { var gone: [Int: Bool] = [:] }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    // The page number is the row's only identity: with a second one of its own, iOS 27 jumps to the page after.
                    ForEach(1..<(pages.count + 1), id: \.self) { n in
                        VStack(alignment: .leading, spacing: 0) {
                            PageText(page: pages[n - 1], style: style, quote: n == quotePage ? quote : "", tap: tap)
                            HStack(spacing: 10) {
                                Rectangle().fill(t.line).frame(height: 0.5)
                                Text("\(n)").font(.system(size: 12, weight: .medium, design: .serif)).foregroundStyle(t.soft)
                                Rectangle().fill(t.line).frame(height: 0.5)
                            }
                            .padding(.vertical, 16)
                            .background(EndMark(line: line) { gone in note(n, gone) })
                            .contentShape(Rectangle())
                            .onTapGesture(perform: tap)
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 110)
            }
            // The bars lie over the text; a page that is jumped to starts below them.
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 54) }
            .background(GeometryReader { g in
                let top = g.frame(in: .global).minY + 54
                Color.clear.onAppear { line = top }.onChange(of: top) { line = $0 }
            })
            .onAppear { if jump.page > 1 { reach(jump.page, proxy) } }
            .onChange(of: jump.turn) { _ in reach(jump.page, proxy) }
        }
    }

    /// Rows that were never on screen have no height yet, so the first jump can land beside the page; the second one is exact.
    private func reach(_ page: Int, _ proxy: ScrollViewProxy) {
        DispatchQueue.main.async { proxy.scrollTo(page, anchor: .top) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { proxy.scrollTo(page, anchor: .top) }
    }

    /// The page on screen is the first one whose end has not gone under the bar.
    private func note(_ i: Int, _ gone: Bool?) {
        ends.gone[i] = gone
        let open = ends.gone.filter { !$0.value }.keys.min()
        guard let p = open ?? ends.gone.keys.max().map({ min($0 + 1, pages.count) }) else { return }
        if p != page { page = p }
    }
}

/// Stands at the end of a page and tells when that end goes under the top bar, comes back, or is no longer laid out.
private struct EndMark: View {
    let line: CGFloat
    let tell: (Bool?) -> Void

    var body: some View {
        GeometryReader { g in
            let gone = g.frame(in: .global).minY < line
            Color.clear
                .onAppear { tell(gone) }
                .onChange(of: gone) { tell($0) }
                .onDisappear { tell(nil) }
        }
    }
}

/// One page as text that can be selected. A text view, because SwiftUI's own text ignores paragraph spacing,
/// justified lines and hyphens.
private struct PageText: UIViewRepresentable {
    let page: BookPage
    let style: PageStyle
    let quote: String
    let tap: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        let v = UITextView(usingTextLayoutManager: false)
        v.isEditable = false
        v.isScrollEnabled = false
        v.backgroundColor = .clear
        v.textContainerInset = .zero
        v.textContainer.lineFragmentPadding = 0
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let g = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        g.delegate = context.coordinator
        v.addGestureRecognizer(g)
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) {
        let c = context.coordinator
        c.tap = tap
        guard c.page != page || c.style != style || c.quote != quote else { return }
        (c.page, c.style, c.quote) = (page, style, quote)
        v.attributedText = style.set(page, quote: quote)
        v.tintColor = UIColor(hex: Palette.named(style.theme).accent)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let w = proposal.width, w > 1, w < 10_000 else { return nil }
        return CGSize(width: w, height: uiView.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude)).height.rounded(.up))
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var page: BookPage?
        var style: PageStyle?
        var quote = ""
        var tap: () -> Void = {}

        @objc func tapped(_ g: UITapGestureRecognizer) {
            // The tap that takes a selection away is not one for the bars.
            guard let v = g.view as? UITextView, v.selectedRange.length == 0 else { return }
            tap()
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

// MARK: Turning pages

/// A text cut into screens, set with TextKit so that hyphens and justified lines come out right: one stored page, or a
/// stretch of a chapter when the file has no pages of its own.
private final class SetPage {
    let layout = NSLayoutManager()
    let storage: NSTextStorage
    /// Where each stored page begins in the text.
    let starts: [Int]
    var screens: [NSTextContainer] = []

    init(_ text: NSAttributedString, starts: [Int], size: CGSize) {
        self.starts = starts
        storage = NSTextStorage(attributedString: text)
        storage.addLayoutManager(layout)
        guard size.width > 40, size.height > 40 else { return }
        repeat {
            let c = NSTextContainer(size: size)
            c.lineFragmentPadding = 0
            layout.addTextContainer(c)
            screens.append(c)
            layout.ensureLayout(for: c)
            liftHeading(from: c)
        } while screens.count < 400 && NSMaxRange(layout.glyphRange(for: screens[screens.count - 1])) < layout.numberOfGlyphs
    }

    /// A heading does not stay behind at the foot of a screen.
    private func liftHeading(from c: NSTextContainer) {
        let shown = layout.glyphRange(for: c)
        guard shown.length > 0, NSMaxRange(shown) < layout.numberOfGlyphs else { return }
        let last = layout.characterIndexForGlyph(at: NSMaxRange(shown) - 1)
        var heading = NSRange(location: 0, length: 0)
        let whole = NSRange(location: 0, length: storage.length)
        guard storage.attribute(.heading, at: last, longestEffectiveRange: &heading, in: whole) != nil else { return }
        let glyph = layout.glyphIndexForCharacter(at: heading.location)
        guard glyph > shown.location else { return }
        let y = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
        guard y > c.size.height * 0.4 else { return }
        c.size = CGSize(width: c.size.width, height: y + 1)
        layout.ensureLayout(for: c)
    }

    private func range(_ screen: Int) -> NSRange {
        guard let c = screens[safe: screen] else { return NSRange(location: 0, length: 0) }
        return layout.characterRange(forGlyphRange: layout.glyphRange(for: c), actualGlyphRange: nil)
    }

    func text(_ screen: Int) -> String { (storage.string as NSString).substring(with: range(screen)) }

    /// The first place in the text that a screen shows.
    func place(of screen: Int) -> Int { range(screen).location }

    /// The screen a place in the text falls on.
    func screen(of place: Int) -> Int { screens.indices.first { NSLocationInRange(place, range($0)) } ?? (place > 0 ? max(0, screens.count - 1) : 0) }

    /// Which of the stored pages, counted from 0, a place in the text belongs to.
    func page(at place: Int) -> Int { max(0, (starts.firstIndex { $0 > place } ?? starts.count) - 1) }

    /// The text of one stored page.
    func page(_ i: Int) -> String {
        guard let from = starts[safe: i] else { return "" }
        return (storage.string as NSString).substring(with: NSRange(location: from, length: (starts[safe: i + 1] ?? storage.length) - from))
    }
}

private final class PageCanvas: UIView {
    var page: SetPage? { didSet { setNeedsDisplay() } }
    var screen = 0 { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityTraits = .staticText
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ rect: CGRect) {
        guard let p = page, let c = p.screens[safe: screen] else { return }
        let r = p.layout.glyphRange(for: c)
        p.layout.drawBackground(forGlyphRange: r, at: .zero)
        p.layout.drawGlyphs(forGlyphRange: r, at: .zero)
        accessibilityLabel = p.text(screen)
    }
}

/// Kindle-like reading: a screen at a time. Tap the right side to go on, the left to go back, the middle for the bars.
private struct TurningPages: UIViewRepresentable {
    let pages: [BookPage]
    /// The file has no pages to show as they are, so the text runs on from one counted page to the next.
    let flows: Bool
    let style: PageStyle
    let quote: String
    let quotePage: Int
    let jump: (page: Int, turn: Int)
    /// The bars lie over the first and last lines.
    let covered: Bool
    @Binding var page: Int
    let tap: () -> Void

    func makeUIView(context: Context) -> TurnView { TurnView() }

    func updateUIView(_ v: TurnView, context: Context) {
        v.tell = { p in if p != page { DispatchQueue.main.async { page = p } } }
        v.middle = tap
        v.covered = covered
        v.show(pages: pages, flows: flows, style: style, quote: quote, quotePage: quotePage, jump: jump.page, turn: jump.turn)
    }
}

private final class TurnView: UIView {
    var tell: (Int) -> Void = { _ in }
    var middle: () -> Void = {}
    /// Lines are hidden under the bars: a tap or a swipe takes the bars away first, so that no line is missed.
    var covered = false
    private let canvas = PageCanvas()
    private var pages: [BookPage] = []
    private var flows = false
    /// Stored pages, counted from 0, that are set as one text.
    private var leaves: [Range<Int>] = []
    private var style: PageStyle?
    private var quote = "", quotePage = 0
    private var turn = -1
    private var leaf = 0, screen = 0
    /// The first words on the screen: they stay there when the type or the room for it changes.
    private var place = 0
    /// A page to go to as soon as it is set.
    private var target: Int?
    private var at = 1
    private var ready: [Int: SetPage] = [:]
    private var laid = CGSize.zero
    private var fresh = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(canvas)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        for d in [UISwipeGestureRecognizer.Direction.left, .right] {
            let s = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
            s.direction = d
            addGestureRecognizer(s)
        }
        accessibilityElements = [canvas]
    }

    required init?(coder: NSCoder) { nil }

    func show(pages: [BookPage], flows: Bool, style: PageStyle, quote: String, quotePage: Int, jump: Int, turn: Int) {
        if self.style != style || self.pages.count != pages.count || self.flows != flows { ready = [:] }
        if self.pages.count != pages.count || self.flows != flows { leaves = Self.leaves(pages, flows) }
        self.pages = pages
        self.flows = flows
        self.style = style
        self.quote = quote
        self.quotePage = quotePage
        if turn != self.turn {
            self.turn = turn
            let p = min(max(1, jump), max(1, pages.count)) - 1
            leaf = leaves.firstIndex { $0.contains(p) } ?? 0
            target = p
            fresh = turn == 0 && !quote.isEmpty
        }
        draw()
    }

    /// Chapters, in stretches of up to 24 pages so that setting one takes no time to speak of. A file with pages of its
    /// own is shown page by page.
    private static func leaves(_ pages: [BookPage], _ flows: Bool) -> [Range<Int>] {
        guard flows else { return pages.indices.map { $0..<($0 + 1) } }
        var out: [Range<Int>] = []
        var from = 0
        for i in pages.indices where i > from && (pages[i].section != pages[from].section || i - from >= 24) {
            out.append(from..<i)
            from = i
        }
        if from < pages.count { out.append(from..<pages.count) }
        return out
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        canvas.frame = bounds.insetBy(dx: 26, dy: 8)
        if canvas.bounds.size != laid {
            laid = canvas.bounds.size
            ready = [:]
            draw()
        }
    }

    private func set(_ n: Int) -> SetPage? {
        if let p = ready[n] { return p }
        guard let range = leaves[safe: n], let style, laid.width > 0 else { return nil }
        let text = NSMutableAttributedString()
        var starts: [Int] = []
        for i in range {
            if text.length > 0 {
                text.append(NSAttributedString(string: "\n", attributes: text.attributes(at: text.length - 1, effectiveRange: nil)))
            }
            starts.append(text.length)
            let page = pages[i].text.isEmpty && range.count == 1 ? BookPage(text: "This page has no text.") : pages[i]
            text.append(style.set(page, quote: i + 1 == quotePage ? quote : "", follows: i > range.lowerBound))
        }
        let p = SetPage(text, starts: starts, size: laid)
        if ready.count > 8 || flows { ready = ready.filter { abs($0.key - n) < 3 } }
        ready[n] = p
        return p
    }

    private func draw() {
        guard let p = set(leaf) else { return }
        if let page = target {
            target = nil
            let i = page - (leaves[safe: leaf]?.lowerBound ?? 0)
            place = p.starts[safe: i] ?? 0
            if fresh, let r = Marking.range(of: quote, in: p.page(i)) { place += r.location }
            fresh = false
        }
        screen = p.screen(of: place)
        canvas.page = p
        canvas.screen = screen
    }

    private func move(_ by: Int) {
        guard let now = set(leaf) else { return }
        var (l, n) = (leaf, screen + by)
        if n < 0 {
            guard l > 0, let before = set(l - 1) else { return }
            l -= 1
            n = before.screens.count - 1
        } else if n >= now.screens.count {
            guard l + 1 < leaves.count else { return }
            l += 1
            n = 0
        }
        guard let next = set(l) else { return }
        leaf = l
        place = next.place(of: n)
        // A short blend, as quiet as e-ink but without its flash.
        UIView.transition(with: canvas, duration: 0.16, options: [.transitionCrossDissolve, .allowUserInteraction]) { self.draw() }
        // Only a turn moves the page number; while the slider is dragged the number leads.
        let end = l == leaves.count - 1 && n == next.screens.count - 1
        at = end ? pages.count : leaves[l].lowerBound + next.page(at: place) + 1
        tell(at)
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let x = g.location(in: self).x / max(1, bounds.width), y = g.location(in: self).y / max(1, bounds.height)
        if covered || y < 0.14 || (x > 0.34 && x < 0.62) { middle() } else { move(x >= 0.62 ? 1 : -1) }
    }

    @objc private func swiped(_ g: UISwipeGestureRecognizer) { if covered { middle() } else { move(g.direction == .left ? 1 : -1) } }

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        move(direction == .left || direction == .next || direction == .down ? 1 : -1)
        UIAccessibility.post(notification: .pageScrolled, argument: "Page \(at)")
        return true
    }
}

// MARK: The original page

private struct OriginalPages: View {
    @Environment(\.theme) private var t
    let book: Book
    let folder: URL
    @Binding var page: Int
    let count: Int
    let tap: () -> Void
    @State private var image: UIImage?
    @State private var missing = false

    var body: some View {
        ZStack {
            if let i = image {
                ZoomPicture(image: i, tap: tap, move: { by in page = min(max(1, page + by), count) }).ignoresSafeArea()
            } else if missing {
                Text("The original page can't be shown.").font(Fonts.body(16)).foregroundStyle(t.soft).onTapGesture(perform: tap)
            } else {
                ProgressView()
            }
        }
        .task(id: page) {
            let (b, f, p) = (book, folder, page)
            let made = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                autoreleasepool { PageSource(folder: f, book: b)?.image(p, longSide: 2_800).map { UIImage(cgImage: $0) } }
            }.value
            guard !Task.isCancelled else { return }
            image = made
            missing = made == nil
        }
    }
}

private struct ZoomPicture: UIViewRepresentable {
    let image: UIImage
    let tap: () -> Void
    let move: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIScrollView {
        let s = UIScrollView()
        s.delegate = context.coordinator
        s.maximumZoomScale = 6
        s.showsVerticalScrollIndicator = false
        s.showsHorizontalScrollIndicator = false
        s.contentInsetAdjustmentBehavior = .never
        let v = context.coordinator.view
        v.contentMode = .scaleAspectFit
        v.frame = s.bounds
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        s.addSubview(v)
        let one = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.one(_:)))
        let two = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.two(_:)))
        two.numberOfTapsRequired = 2
        one.require(toFail: two)
        s.addGestureRecognizer(one)
        s.addGestureRecognizer(two)
        for d in [UISwipeGestureRecognizer.Direction.left, .right] {
            let g = UISwipeGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.swipe(_:)))
            g.direction = d
            s.addGestureRecognizer(g)
        }
        return s
    }

    func updateUIView(_ s: UIScrollView, context: Context) {
        context.coordinator.tap = tap
        context.coordinator.move = move
        if context.coordinator.view.image !== image {
            context.coordinator.view.image = image
            s.setZoomScale(1, animated: false)
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let view = UIImageView()
        var tap: () -> Void = {}
        var move: (Int) -> Void = { _ in }
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { view }

        @objc func one(_ g: UITapGestureRecognizer) {
            guard let s = g.view as? UIScrollView else { return }
            let x = g.location(in: s.superview).x / max(1, s.bounds.width)
            if s.zoomScale > 1.05 || (x > 0.25 && x < 0.75) { tap() } else { move(x >= 0.75 ? 1 : -1) }
        }

        @objc func two(_ g: UITapGestureRecognizer) {
            guard let s = g.view as? UIScrollView else { return }
            if s.zoomScale > 1.05 { s.setZoomScale(1, animated: true); return }
            let p = g.location(in: view)
            let w = s.bounds.width / 2.6, h = s.bounds.height / 2.6
            s.zoom(to: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), animated: true)
        }

        @objc func swipe(_ g: UISwipeGestureRecognizer) {
            guard let s = g.view as? UIScrollView, s.zoomScale <= 1.05 else { return }
            move(g.direction == .left ? 1 : -1)
        }
    }
}

// MARK: Sheets

/// Colours, typeface, size: how reading looks.
struct LooksSheet: View {
    @EnvironmentObject private var library: Library
    @Environment(\.theme) private var t
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.font) private var font = "serif"
    @AppStorage(Pref.size) private var size = 19.0
    @AppStorage(Pref.spacing) private var spacing = 1.35
    @AppStorage(Pref.turn) private var turn = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("Reading").font(Fonts.title(26)).foregroundStyle(t.title)
                    Spacer()
                    Button("Done") { dismiss() }.font(Fonts.strong(16))
                }
                ThemeGrid()
                VStack(alignment: .leading, spacing: 10) {
                    Text("Typeface").font(Fonts.strong(15)).foregroundStyle(t.soft)
                    Flow(spacing: 8) {
                        ForEach(ReadingFont.allCases, id: \.self) { f in Chip(text: f.rawValue, on: font == f.id) { font = f.id } }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Size").font(Fonts.strong(15)).foregroundStyle(t.soft)
                    HStack(spacing: 14) {
                        Text("A").font(.system(size: 14, design: .serif))
                        Slider(value: $size, in: 13...34, step: 1)
                        Text("A").font(.system(size: 26, design: .serif))
                    }
                    .foregroundStyle(t.text)
                    Text("Line spacing").font(Fonts.strong(15)).foregroundStyle(t.soft).padding(.top, 6)
                    Slider(value: $spacing, in: 1.1...1.9, step: 0.05)
                }
                .tint(t.accent)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Pages").font(Fonts.strong(15)).foregroundStyle(t.soft)
                    HStack(spacing: 8) {
                        Chip(text: "As the theme does", on: turn.isEmpty) { turn = "" }
                        Chip(text: "Scroll", on: turn == "scroll") { turn = "scroll" }
                        Chip(text: "Turn", on: turn == "turn") { turn = "turn" }
                    }
                    Text("The Kindle theme turns pages: tap right to go on, left to go back, the middle for the controls.").font(Fonts.label(13)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
        }
        .screen()
        .presentationDetents([.medium, .large])
    }
}

struct ThemeGrid: View {
    @EnvironmentObject private var library: Library
    @Environment(\.theme) private var t

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 12) {
            ForEach(Palette.all) { p in
                Button {
                    Haptic.tap()
                    library.themeID = p.id
                } label: {
                    VStack(spacing: 6) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(hex: p.bg))
                            VStack(spacing: 5) {
                                Text("Aa").font(.system(size: 22, weight: .semibold, design: .serif)).foregroundStyle(Color(hex: p.text))
                                Capsule().fill(Color(hex: p.accent)).frame(width: 22, height: 4)
                            }
                        }
                        .frame(height: 68)
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(library.themeID == p.id ? t.accent : t.line, lineWidth: library.themeID == p.id ? 2.5 : 1))
                        Text(p.name).font(Fonts.label(12)).foregroundStyle(library.themeID == p.id ? t.text : t.soft)
                    }
                }
                .buttonStyle(RowButton())
                .accessibilityLabel("\(p.name): \(p.mood)")
                .accessibilityAddTraits(library.themeID == p.id ? .isSelected : [])
            }
        }
    }
}

/// Chapters, and a search through the text on the phone.
struct ContentsSheet: View {
    @EnvironmentObject private var library: Library
    @Environment(\.theme) private var t
    @Environment(\.dismiss) private var dismiss
    let id: String
    let pages: [BookPage]
    let page: Int
    let go: (Int) -> Void
    @State private var query = ""
    @State private var found: [Reading.Found] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if query.trimmed.isEmpty {
                        ForEach(Array((library.book(id)?.sections ?? []).enumerated()), id: \.offset) { i, s in
                            line(s.title.isEmpty ? "Beginning" : s.title, nil, s.first, now: i == pages[safe: page - 1]?.section)
                        }
                    } else if found.isEmpty {
                        Text("Nothing found.").font(Fonts.body(16)).foregroundStyle(t.soft).padding(.vertical, 20)
                    } else {
                        ForEach(found, id: \.page) { f in line("Page \(f.page)", f.snippet, f.page, now: false) }
                    }
                }
                .padding(.horizontal, 20)
            }
            .screen()
            .navigationTitle("Contents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search the book")
            .task(id: query) {
                let q = query, p = pages
                guard q.trimmed.count > 1 else { found = []; return }
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                let r = await Task.detached(priority: .userInitiated) { Reading.search(q, pages: p, limit: 40) }.value
                if !Task.isCancelled { found = r.sorted { $0.page < $1.page } }
            }
        }
    }

    private func line(_ a: String, _ b: String?, _ p: Int, now: Bool) -> some View {
        Button {
            dismiss()
            go(p)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(a).font(now ? Fonts.strong(16) : Fonts.body(16)).foregroundStyle(now ? t.accent : t.text).multilineTextAlignment(.leading)
                    Spacer(minLength: 10)
                    Text("\(p)").font(Fonts.label(14)).foregroundStyle(t.soft)
                }
                if let b { Text(b).font(Fonts.body(14)).foregroundStyle(t.soft).lineLimit(4).multilineTextAlignment(.leading) }
            }
            .padding(.vertical, 13)
            .overlay(alignment: .bottom) { Rectangle().fill(t.line).frame(height: 0.5) }
        }
        .buttonStyle(RowButton())
    }
}
