import SwiftUI
import UIKit
import UserNotifications

@main
struct EnforcementApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var library = Library.shared
    @Environment(\.scenePhase) private var phase

    init() {
        Pref.register()
        Theme.current = Theme(Palette.named(Pref.d.string(forKey: Pref.theme) ?? Palette.defaultID))
    }

    var body: some Scene {
        WindowGroup {
            Themed { RootView() }
                .onOpenURL { url in Router.shared.open(url) }
                .onChange(of: phase) { p in
                    if Diag.enabled { Diag.log("phase \(p == .active ? "active" : p == .inactive ? "inactive" : "background") footprint=\(Diag.footprintMB()) MB") }
                    Lock.shared.phase(p)
                    if p == .active {
                        Reminders.clearBadge()
                        Reminders.refresh(library)
                        library.resumeImports()
                    }
                }
        }
    }
}

/// Hands the shared objects and the reading theme to a screen, also to sheets and covers, which don't always inherit them.
struct Themed<Content: View>: View {
    @ObservedObject private var library = Library.shared
    private let content: Content

    init(@ViewBuilder _ content: () -> Content) { self.content = content() }

    var body: some View {
        let theme = Theme(library.palette)
        content
            .environmentObject(library)
            .environmentObject(Engine.shared)
            .environmentObject(Router.shared)
            .environment(\.theme, theme)
            .tint(theme.accent)
            .preferredColorScheme(theme.isDark ? .dark : .light)
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Diag.setup()
        UNUserNotificationCenter.current().delegate = self
        Reminders.setup()
        Engine.shared.load()
        return true
    }

    func applicationDidReceiveMemoryWarning(_ application: UIApplication) { Library.shared.forgetPages() }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let action = response.actionIdentifier
        let info = response.notification.request.content.userInfo
        DispatchQueue.main.async {
            Reminders.answered(action, info)
            done()
        }
    }
}

enum MainTab: String {
    case library, situations, enforce, me
}

enum Route: Hashable {
    case book(String)
    case situation(String)
    case retention(String)
    case ask(String)
}

/// What a run is to do.
struct RunTarget: Equatable {
    enum Kind: String { case book, plan, review }
    var kind: Kind
    var book: String
    var situation: String?
    var outcome = ""
}

enum Sheet: Identifiable, Equatable {
    case run(RunTarget)
    case newSituation(book: String?, text: String)
    /// A situation, to be used with another book.
    case another(String)
    case outcome(String)
    case enforce(String)
    case remind(situation: String, move: String)
    case password(String)
    case looks

    var id: String {
        switch self {
        case .run(let r): return "run\(r.kind.rawValue)\(r.book)\(r.situation ?? "")"
        case .newSituation(let b, _): return "new" + (b ?? "")
        case .another(let s): return "another" + s
        case .outcome(let s): return "outcome" + s
        case .enforce(let s): return "enforce" + s
        case .remind(let s, let m): return "remind" + s + m
        case .password(let b): return "password" + b
        case .looks: return "looks"
        }
    }
}

enum Cover: Identifiable, Equatable {
    case reader(book: String, page: Int, quote: String)
    case cue(String)
    case test(String)

    var id: String {
        switch self {
        case .reader(let b, let p, _): return "reader\(b)\(p)"
        case .cue(let s): return "cue" + s
        case .test(let b): return "test" + b
        }
    }
}

/// Which screen is up.
@MainActor
final class Router: ObservableObject {
    static let shared = Router()
    @Published var tab: MainTab = .library
    @Published var libraryPath: [Route] = []
    @Published var situationsPath: [Route] = []
    @Published var enforcePath: [Route] = []
    @Published var mePath: [Route] = []
    @Published var sheet: Sheet?
    @Published var cover: Cover?
    /// A question that could not be sent, given back to its field.
    var unsent: [String: String] = [:]
    /// Test hooks: scroll the screen in front to a named place.
    @Published var scrollTarget: String?
    /// The book that was just added, to open once it is read in.
    var opens: String?

    func open(_ url: URL) {
        if url.isFileURL {
            if Transfer.isLibrary(url) { MeModel.shared.bringIn(url) } else { added(Library.shared.add(files: [url])) }
            return
        }
        guard url.scheme == "enforcement" else { return }
        if url.host == "_diag" { Diag.handle(url); return }
        tab = MainTab(rawValue: url.host ?? "") ?? .library
    }

    /// New books: show the first of them when it is alone, so that one can see it being read in. A situation that was to
    /// be used with them goes to each.
    func added(_ ids: [String], for situation: Situation? = nil) {
        guard !ids.isEmpty else { return }
        if let s = situation {
            for id in ids { Library.shared.add(s.with(book: id)) }
            if ids.count > 1 { Library.shared.say("Your situation goes with all \(ids.count) of them.") }
            Diag.log("situation carried to new books \(ids.count)")
        }
        tab = .library
        libraryPath = ids.count == 1 ? [.book(ids[0])] : []
        opens = ids.count == 1 ? ids[0] : nil
    }

    func imported(_ id: String) {
        Haptic.success()
        if opens == id, sheet == nil, cover == nil, libraryPath == [.book(id)], tab == .library {
            // Straight on to the choice of models and the situation: that is what one adds a book for.
            analyse(id)
        }
        opens = nil
    }

    /// The sheet before a book is read for the first time. When a situation waits for this book, its plan is made as well.
    func analyse(_ book: String) {
        let waiting = Library.shared.situations(of: book).first { $0.rounds.isEmpty }
        sheet = .run(RunTarget(kind: waiting == nil ? .book : .plan, book: book, situation: waiting?.id))
    }

    func push(_ route: Route) {
        switch tab {
        case .library: libraryPath.append(route)
        case .situations: situationsPath.append(route)
        case .enforce: enforcePath.append(route)
        case .me: mePath.append(route)
        }
    }

    func show(_ route: Route) {
        cover = nil
        sheet = nil
        switch route {
        case .situation:
            tab = .situations
            situationsPath = [route]
        case .book:
            tab = .library
            libraryPath = [route]
        case .retention(let b), .ask(let b):
            tab = .library
            libraryPath = [.book(b), route]
        }
    }

    func recall(_ book: String) {
        guard Library.shared.book(book) != nil else { return }
        show(.retention(book))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.cover = .test(book) }
    }

    func read(_ book: String, page: Int, quote: String = "") { cover = .reader(book: book, page: max(1, page), quote: quote) }

    func home() {
        libraryPath = []
        situationsPath = []
        enforcePath = []
        mePath = []
        sheet = nil
        cover = nil
    }

    /// Scrolls the screen in front to a named place (again, too, for the same place).
    func scroll(to target: String) {
        scrollTarget = nil
        DispatchQueue.main.async { self.scrollTarget = target }
    }
}

struct RootView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var router: Router
    @Environment(\.theme) private var t

    var body: some View {
        TabView(selection: $router.tab) {
            NavigationStack(path: $router.libraryPath) {
                LibraryView().navigationDestination(for: Route.self) { RouteView(route: $0) }
            }
            .tabItem { label("Library", .library, .library) }
            .tag(MainTab.library)

            NavigationStack(path: $router.situationsPath) {
                SituationsView().navigationDestination(for: Route.self) { RouteView(route: $0) }
            }
            .tabItem { label("Situations", .situation, .situations) }
            .tag(MainTab.situations)

            NavigationStack(path: $router.enforcePath) {
                EnforceView().navigationDestination(for: Route.self) { RouteView(route: $0) }
            }
            .tabItem { label("Enforce", .enforce, .enforce) }
            .tag(MainTab.enforce)

            NavigationStack(path: $router.mePath) {
                MeView().navigationDestination(for: Route.self) { RouteView(route: $0) }
            }
            .tabItem { label("Me", .me, .me) }
            .tag(MainTab.me)
        }
        #if IOS27
        // The bar shrinks out of the way while a page is read, and comes back on the way up.
        .tabBarMinimizeBehavior(.onScrollDown)
        #endif
        .overlay {
            // A soft fade under the status bar, so content scrolled up does not run into the clock.
            GeometryReader { g in
                LinearGradient(stops: [.init(color: t.bg, location: 0), .init(color: t.bg.opacity(0.97), location: 0.74),
                                       .init(color: t.bg.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                    .frame(height: g.safeAreaInsets.top + 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) { ToastLayer().padding(.bottom, 92) }
        .overlay { LockCover() }
        .sheet(item: $router.sheet) { s in Themed { SheetView(sheet: s) } }
        .fullScreenCover(item: $router.cover) { c in Themed { CoverView(cover: c) } }
    }

    private func label(_ text: String, _ glyph: Glyph, _ tab: MainTab) -> some View {
        Label { Text(text) } icon: { Image(uiImage: glyph.tabImage(selected: router.tab == tab)) }
    }
}

struct ToastLayer: View {
    @EnvironmentObject private var library: Library

    var body: some View {
        ZStack {
            if let toast = library.toast {
                ToastView(text: toast.text).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: library.toast)
        .task(id: library.toast?.id) {
            guard library.toast != nil else { return }
            do {
                try await Task.sleep(nanoseconds: 3_200_000_000)
                library.toast = nil
            } catch {}
        }
    }
}

struct RouteView: View {
    let route: Route

    var body: some View {
        switch route {
        case .book(let id): BookView(id: id)
        case .situation(let id): PlanView(id: id).id(id)
        case .retention(let id): RetentionView(id: id)
        case .ask(let id): AskView(id: id)
        }
    }
}

struct SheetView: View {
    let sheet: Sheet

    var body: some View {
        switch sheet {
        case .run(let r): RunSheet(target: r)
        case .newSituation(let b, let text): NewSituationSheet(book: b, text: text)
        case .another(let s): AnotherBookSheet(id: s)
        case .outcome(let s): OutcomeSheet(id: s)
        case .enforce(let s): EnforceSheet(id: s)
        case .remind(let s, let m): RemindSheet(situation: s, move: m)
        case .password(let b): PasswordSheet(id: b)
        case .looks: LooksSheet()
        }
    }
}

struct CoverView: View {
    let cover: Cover

    var body: some View {
        Group {
            switch cover {
            case .reader(let b, let p, let q): ReaderView(id: b, page: p, quote: q)
            case .cue(let s): CueCardView(id: s)
            case .test(let b): RecallView(id: b)
            }
        }
        .overlay(alignment: .bottom) { ToastLayer().padding(.bottom, 40) }
        .overlay { LockCover() }
    }
}

/// The big heading of a tab's first screen.
struct TabHeading: View {
    @Environment(\.theme) private var t
    let title: String
    let line: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Fonts.title(34)).foregroundStyle(t.title)
            Text(line).font(Fonts.body(15)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 6)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Lets the test hooks scroll a screen to a named place.
struct Scrolls: ViewModifier {
    @EnvironmentObject private var router: Router
    let proxy: ScrollViewProxy

    func body(content: Content) -> some View {
        content.onChange(of: router.scrollTarget) { to in
            if let to { proxy.scrollTo(to, anchor: .top) }
        }
    }
}
