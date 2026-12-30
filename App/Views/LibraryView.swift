import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

struct LibraryView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var engine: Engine
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    @State private var gone: Book?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    TabHeading(title: "Enforcement", line: "Read a book once. Use it when it counts.").id("top")
                    UploadCard()
                    if !library.hasKey, library.testKey == nil { KeyHint() }
                    if library.books.isEmpty {
                        HowItWorks()
                    } else {
                        SectionTitle("Your books", glyph: .library).id("books")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 18, alignment: .top)], spacing: 24) {
                            ForEach(library.books) { b in
                                Button { router.push(.book(b.id)) } label: { BookCell(book: b) }
                                    .buttonStyle(RowButton())
                                    .contextMenu {
                                        if b.ready { Button { router.read(b.id, page: b.lastPage) } label: { Label("Read", systemImage: "book") } }
                                        Button(role: .destructive) { gone = b } label: { Label("Delete", systemImage: "trash") }
                                    }
                            }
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
        .confirmationDialog("Delete this book?", isPresented: Binding(get: { gone != nil }, set: { if !$0 { gone = nil } }), titleVisibility: .visible, presenting: gone) { b in
            Button("Delete \(b.title)", role: .destructive) { library.delete(book: b.id) }
        } message: { _ in
            Text("The book goes with its analysis, situations, reminders and Retention section. This can't be undone.")
        }
    }
}

/// "Upload": any ebook, document or picture, from Files, Photos or the camera.
struct UploadCard: View {
    /// A situation that the new book is meant for: it goes along, and the sheet this card stands on closes.
    var situation: Situation?
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    @State private var photos = false
    @State private var camera = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var loading = false

    var body: some View {
        Menu {
            Button { choose() } label: { Label("Files: ebooks, documents, pictures", systemImage: "folder") }
            Button { photos = true } label: { Label("Photos", systemImage: "photo.on.rectangle") }
            if VNDocumentCameraViewController.isSupported {
                Button { camera = true } label: { Label("Scan with the camera", systemImage: "doc.viewfinder") }
            }
        } label: {
            HStack(spacing: 18) {
                HeroGlyph(.upload, size: 84)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Upload").font(Fonts.title(26)).foregroundStyle(t.title)
                    Text("Any ebook, document, scan or picture. 100 pages or 1,000.")
                        .font(Fonts.body(15)).foregroundStyle(t.soft)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if loading { ProgressView() }
            }
            .card(padding: 18)
        }
        .accessibilityLabel("Upload a book or pictures")
        .photosPicker(isPresented: $photos, selection: $picked, maxSelectionCount: 300, selectionBehavior: .ordered, matching: .images)
        .onChange(of: picked) { items in
            guard !items.isEmpty else { return }
            loading = true
            Task {
                let dir = Paths.scratch("photos")
                var files: [URL] = []
                for (n, i) in items.enumerated() {
                    guard let d = try? await i.loadTransferable(type: Data.self) else { continue }
                    let u = dir.appendingPathComponent(String(format: "%04d.jpg", n + 1))
                    if (try? d.write(to: u)) != nil { files.append(u) }
                }
                picked = []
                loading = false
                take {
                    defer { try? FileManager.default.removeItem(at: dir) }
                    if let id = library.add(pictureFiles: files) { return [id] }
                    library.say("The pictures could not be read.")
                    return []
                }
            }
        }
        .fullScreenCover(isPresented: $camera) {
            CameraScan { pages in
                camera = false
                guard !pages.isEmpty else { return }
                take { library.add(pictures: pages).map { [$0] } ?? [] }
            }
            .ignoresSafeArea()
        }
    }

    private func choose() {
        FilePicker.show(several: true) { urls in
            if let l = urls.first(where: { Transfer.isLibrary($0) }) { MeModel.shared.bringIn(l) } else { take { library.add(files: urls) } }
        }
    }

    /// Brings the new books in. The sheet this card stands on has to be gone first: a short book is read in at once, and
    /// then the next sheet comes by itself.
    private func take(_ add: @escaping @MainActor () -> [String]) {
        guard let s = situation else { return router.added(add()) }
        let router = self.router
        Task { @MainActor in
            await FilePicker.settled()
            router.sheet = nil
            await FilePicker.settled(bare: true)
            router.added(add(), for: s)
        }
    }
}

/// Apple's document camera: finds the page's edges and straightens it.
struct CameraScan: UIViewControllerRepresentable {
    let done: ([Data]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let c = VNDocumentCameraViewController()
        c.delegate = context.coordinator
        return c
    }

    func updateUIViewController(_ c: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let done: ([Data]) -> Void
        init(_ done: @escaping ([Data]) -> Void) { self.done = done }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            done((0..<scan.pageCount).compactMap { i in autoreleasepool { scan.imageOfPage(at: i).jpegData(compressionQuality: 0.88) } })
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { done([]) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { done([]) }
    }
}

struct KeyHint: View {
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t

    var body: some View {
        Button { router.tab = .me } label: {
            HStack(spacing: 14) {
                GlyphView(.key, size: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Add your Claude key").font(Fonts.strong(16)).foregroundStyle(t.text)
                    Text("Adding and reading books works without it. Analysing needs it.").font(Fonts.body(14)).foregroundStyle(t.soft)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(t.soft)
            }
            .card(padding: 14, tint: t.accent)
        }
        .buttonStyle(RowButton())
    }
}

struct HowItWorks: View {
    @Environment(\.theme) private var t
    private let steps: [(Glyph, String, String)] = [
        (.book, "Every page is read", "Claude reads the whole book part by part, never a summary of a summary."),
        (.situation, "You describe the moment", "Optional: a negotiation, a hard talk, a habit. The plan is made for it."),
        (.moment, "You learn when to act", "Each move comes with its moment, its signs, the words, and what to do if it fails."),
        (.brain, "It stays with you", "The crux becomes absurd pictures you can't forget, and the app tests you."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("What happens then", glyph: .spark)
            ForEach(Array(steps.enumerated()), id: \.offset) { _, s in
                HStack(alignment: .top, spacing: 14) {
                    HeroGlyph(s.0, size: 58)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(s.1).font(Fonts.heading(17)).foregroundStyle(t.text)
                        Text(s.2).font(Fonts.body(15)).foregroundStyle(t.soft).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .card(padding: 14)
            }
        }
    }
}

struct BookCell: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var engine: Engine
    @Environment(\.theme) private var t
    let book: Book

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            BookCover(book: book, width: 150)
                .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 4) {
                Text(book.title).font(Fonts.strong(15)).foregroundStyle(t.text).lineLimit(2).multilineTextAlignment(.leading)
                state
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var state: some View {
        if let i = library.imports[book.id] {
            if let e = i.error {
                Text(i.needsPassword ? "Needs its password" : e).font(Fonts.label(12)).foregroundStyle(t.bad).lineLimit(2).multilineTextAlignment(.leading)
            } else {
                Text(i.line).font(Fonts.label(12)).foregroundStyle(t.soft).lineLimit(1)
                Bar(value: i.fraction ?? 0.02)
            }
        } else if let j = engine.anyJob(book: book.id) {
            Text(j.state == .running ? "Being read" : "Paused").font(Fonts.label(12)).foregroundStyle(j.state == .running ? t.accent : t.warn)
            Bar(value: engine.live[j.id]?.fraction ?? Double(j.got.count) / Double(max(1, j.ranges.count)))
        } else if library.notes(book.id).report != nil {
            Text("Analysed · \(book.pages) pages").font(Fonts.label(12)).foregroundStyle(t.good)
        } else {
            Text("\(book.pages) pages · not analysed yet").font(Fonts.label(12)).foregroundStyle(t.soft)
        }
    }
}

/// The book's own cover, or one set in type.
struct BookCover: View {
    @EnvironmentObject private var library: Library
    @Environment(\.theme) private var t
    let book: Book
    let width: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: max(4, width * 0.045), style: .continuous)
        ZStack {
            if book.cover {
                StoredImage(url: library.coverURL(book.id), side: width * 1.5, fill: true)
            } else {
                lettered
            }
            // The fold beside the spine.
            HStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.22), .white.opacity(0.10), .black.opacity(0.10), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: width * 0.075)
                Spacer(minLength: 0)
            }
        }
        .frame(width: width, height: width * 1.5)
        .clipShape(shape)
        .overlay(shape.strokeBorder(t.text.opacity(0.12), lineWidth: 0.75))
        .shadow(color: .black.opacity(t.flat ? 0 : t.isDark ? 0.45 : 0.18), radius: width * 0.06, x: 0, y: width * 0.04)
        .accessibilityHidden(true)
    }

    private var lettered: some View {
        ZStack {
            LinearGradient(colors: [t.raised, t.surface], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: width * 0.06) {
                Rectangle().fill(t.accent.opacity(0.7)).frame(width: width * 0.28, height: 1.5)
                Text(book.title)
                    .font(.system(size: width * 0.105, weight: .semibold, design: .serif))
                    .foregroundStyle(t.title)
                    .multilineTextAlignment(.center)
                    .lineLimit(5)
                    .minimumScaleFactor(0.7)
                if let a = book.author {
                    Text(a).font(.system(size: width * 0.07, weight: .regular, design: .serif)).foregroundStyle(t.soft).multilineTextAlignment(.center).lineLimit(2)
                }
                GlyphView(book.format == .pictures ? .photos : .book, size: width * 0.17)
            }
            .padding(.horizontal, width * 0.13)
        }
    }
}
