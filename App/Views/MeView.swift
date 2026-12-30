import SwiftUI
import UniformTypeIdentifiers

/// Moving the library between phones: packing and unpacking run off the main thread, with how far they are.
@MainActor
final class MeModel: ObservableObject {
    static let shared = MeModel()
    @Published var packing: Double?
    @Published var unpacking: Double?
    @Published var packed: URL?
    @Published var checking = false
    @Published var checked: String?

    func pack() {
        guard packing == nil else { return }
        packing = 0
        let l = Library.shared
        l.flush()
        let (root, books, situations) = (l.root, l.books.count, l.situations.count)
        Task {
            do {
                let u = try await Task.detached(priority: .userInitiated) {
                    try Transfer.pack(root: root, books: books, situations: situations) { f in Task { @MainActor in if MeModel.shared.packing != nil { MeModel.shared.packing = f } } }
                }.value
                packed = u
            } catch { l.say("The library could not be packed: \(error.localizedDescription)") }
            packing = nil
        }
    }

    func bringIn(_ url: URL) {
        guard unpacking == nil else { return }
        unpacking = 0
        let l = Library.shared
        l.flush()
        let root = l.root
        Task {
            let open = url.startAccessingSecurityScopedResource()
            defer { if open { url.stopAccessingSecurityScopedResource() } }
            do {
                let o = try await Task.detached(priority: .userInitiated) {
                    try Transfer.unpack(url, into: root) { f in Task { @MainActor in if MeModel.shared.unpacking != nil { MeModel.shared.unpacking = f } } }
                }.value
                l.reload()
                Reminders.refresh(l)
                l.say("\(o.books) \(o.books == 1 ? "book" : "books") and \(o.situations) \(o.situations == 1 ? "situation" : "situations") added" + (o.updated > 0 ? ", \(o.updated) completed" : ""))
                Router.shared.tab = .library
            } catch { l.say(error.localizedDescription) }
            unpacking = nil
        }
    }
}

struct MeView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var router: Router
    @ObservedObject private var model = MeModel.shared
    @ObservedObject private var lock = Lock.shared
    @Environment(\.theme) private var t
    @AppStorage(Pref.reader) private var reader = ClaudeModel.default
    @AppStorage(Pref.writer) private var writer = ClaudeModel.default
    @AppStorage(Pref.asker) private var asker = ClaudeModel.default
    @AppStorage(Pref.workspace) private var workspace = ""
    @State private var key = ""
    @State private var removing = false
    @State private var bringing = false
    @State private var more = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    TabHeading(title: "Me", line: "Your key, your colours, your data. All of it stays on this phone.").id("top")
                    keyCard.id("key")
                    SectionTitle("Colours", glyph: .palette).id("colours")
                    VStack(alignment: .leading, spacing: 14) {
                        ThemeGrid()
                        Button { router.sheet = .looks } label: { Label("Typeface, size, page turning", systemImage: "textformat.size") }.buttonStyle(QuietButton())
                    }
                    .card()
                    SectionTitle("Models", glyph: .model).id("models")
                    VStack(alignment: .leading, spacing: 16) {
                        ModelPicker(label: "Reads every page", choice: $reader)
                        ModelPicker(label: "Writes the analysis, plans and pictures", choice: $writer)
                        ModelPicker(label: "Answers in Ask the book", choice: $asker)
                        Text("You can choose again before every run.").font(Fonts.label(13)).foregroundStyle(t.soft)
                    }
                    .card()
                    SectionTitle("Private", glyph: .lock).id("private")
                    Toggle(isOn: Binding(get: { lock.on }, set: { lock.set($0) })) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Open with \(Lock.kind)").font(Fonts.strong(16)).foregroundStyle(t.text)
                            Text("Locks when you leave, and hides the screen in the app switcher.").font(Fonts.body(14)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(t.accent)
                    .card()
                    SectionTitle("Move between phones", glyph: .transfer).id("move")
                    transfer
                    SectionTitle("Good to know", glyph: .page).id("about")
                    about
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
            .scrollDismissesKeyboard(.interactively)
            .modifier(Scrolls(proxy: proxy))
        }
        .screen()
        .toolbar(.hidden, for: .navigationBar)
        .fileImporter(isPresented: $bringing, allowedContentTypes: [.item]) { r in if case .success(let u) = r { model.bringIn(u) } }
        .sheet(isPresented: Binding(get: { model.packed != nil }, set: { if !$0 { model.packed = nil } })) {
            if let u = model.packed { ShareSheet(items: [u]).presentationDetents([.medium, .large]) }
        }
    }

    private var keyCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                HeroGlyph(.key, size: 60)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Claude API key").font(Fonts.heading(19)).foregroundStyle(t.title)
                    Text(library.hasKey ? "Saved in this phone's keychain" : "From platform.claude.com, under API keys").font(Fonts.body(14)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
                }
            }
            if library.hasKey {
                HStack(spacing: 10) {
                    Button(model.checking ? "Checking…" : "Check it") {
                        model.checking = true
                        Task {
                            model.checked = await library.checkKey()
                            model.checking = false
                        }
                    }
                    .buttonStyle(QuietButton()).disabled(model.checking)
                    Button("Remove") { removing = true }.buttonStyle(QuietButton())
                }
                if let c = model.checked { Text(c).font(Fonts.body(15)).foregroundStyle(t.text).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    Text("Spent this month").font(Fonts.body(15)).foregroundStyle(t.soft)
                    Spacer()
                    Text(library.spentThisMonth > 0 ? "about \(Estimate.dollars(library.spentThisMonth))" : "nothing yet").font(Fonts.strong(15)).foregroundStyle(t.text)
                }
            } else {
                SecureField("sk-ant-…", text: $key)
                    .textContentType(.oneTimeCode)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .font(Fonts.body(16))
                    .foregroundStyle(t.text)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: Corner.control, style: .continuous).fill(t.raised))
                    .overlay(RoundedRectangle(cornerRadius: Corner.control, style: .continuous).strokeBorder(t.line, lineWidth: 1))
                HStack(spacing: 10) {
                    Button("Save") { save(key) }.buttonStyle(MainButton()).disabled(key.trimmed.isEmpty)
                    PasteButton(payloadType: String.self) { s in if let k = s.first { DispatchQueue.main.async { save(k) } } }.labelStyle(.titleAndIcon).buttonBorderShape(.capsule).tint(t.accent2)
                }
            }
            DisclosureGroup("My key needs a workspace", isExpanded: $more) {
                Field("wrkspc_… (only if Claude asks for it)", text: $workspace).textInputAutocapitalization(.never).autocorrectionDisabled().padding(.top, 8)
            }
            .font(Fonts.label(14)).foregroundStyle(t.soft).tint(t.soft)
        }
        .card(padding: 18)
        .confirmationDialog("Remove the key from this phone?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                library.removeKey()
                model.checked = nil
            }
        }
    }

    private func save(_ pasted: String) {
        if let kind = library.setKey(pasted) {
            key = ""
            hideKeyboard()
            Haptic.success()
            library.say("\(kind) saved")
            model.checked = nil
        } else {
            Haptic.warn()
            library.say("That does not look like an Anthropic key. It starts with sk-ant-.")
        }
    }

    private var transfer: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Everything in one file: books, analyses, situations, reminders and memory pictures, never your key. Send it with AirDrop and open it in Enforcement on the other phone. Nothing there is replaced.")
                .font(Fonts.body(15)).foregroundStyle(t.text).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            if let p = model.packing ?? model.unpacking {
                Text(model.packing != nil ? "Packing" : "Bringing it in").font(Fonts.label(14)).foregroundStyle(t.soft)
                Bar(value: p)
            } else {
                HStack(spacing: 10) {
                    Button { model.pack() } label: { Label("Send", systemImage: "square.and.arrow.up") }.buttonStyle(QuietButton()).disabled(library.books.isEmpty)
                    Button { bringing = true } label: { Label("Bring in", systemImage: "square.and.arrow.down") }.buttonStyle(QuietButton())
                }
            }
        }
        .card()
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 12) {
            Bullets([
                "Reading files and recognising text in scans happen on the phone. To analyse, the text goes to Anthropic with your own key; nothing else is sent anywhere.",
                "Opus 5.6 and Fable need Anthropic's 30-day data retention. An account with zero retention can use Opus 5.5.",
                "Quotes are compared with the stored text. A passage that is not found word for word is not shown as a quote.",
                "Copy-protected books from Kindle, Apple Books or Google Play can't be opened by any other app.",
            ])
            Text("Enforcement \(Bundle.main.version) (\(Bundle.main.build))").font(Fonts.label(13)).foregroundStyle(t.soft)
            Link("Source code and licences", destination: URL(string: "https://github.com/cobradarsh/enforcement-ios")!).font(Fonts.strong(14)).foregroundStyle(t.accent)
        }
        .card(padding: 18)
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}
