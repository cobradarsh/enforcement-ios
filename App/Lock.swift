import LocalAuthentication
import SwiftUI

/// The Face ID lock. It closes when the app is left, and the app switcher shows a cover instead of the screen.
@MainActor
final class Lock: ObservableObject {
    static let shared = Lock()

    @Published private(set) var locked: Bool
    /// The app is not in front: cover what is on screen.
    @Published private(set) var covered = false
    @Published var on: Bool = Pref.d.bool(forKey: Pref.lock) {
        didSet {
            Pref.d.set(on, forKey: Pref.lock)
            if !on { locked = false }
        }
    }
    private var asking = false
    private var left: Date?

    init() { locked = Pref.d.bool(forKey: Pref.lock) }

    static var kind: String {
        let c = LAContext()
        _ = c.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        return c.biometryType == .touchID ? "Touch ID" : "Face ID"
    }

    func phase(_ p: ScenePhase) {
        guard on else {
            covered = false
            return
        }
        switch p {
        case .active:
            covered = false
            // A glance at another app for a few seconds does not lock.
            if let l = left, Date().timeIntervalSince(l) > 15 { locked = true }
            left = nil
            if locked { open() }
        case .inactive:
            if !asking { covered = true }
        case .background:
            covered = true
            if left == nil { left = Date() }
        @unknown default: break
        }
    }

    func open() {
        guard locked, !asking else { return }
        asking = true
        let c = LAContext()
        c.localizedFallbackTitle = ""
        Task {
            // Without a passcode on the phone there is nothing to lock with.
            guard c.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
                locked = false
                asking = false
                return
            }
            let ok = (try? await c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Opens your books and situations.")) ?? false
            if ok { withAnimation(.easeOut(duration: 0.25)) { locked = false } }
            // The system's sheet makes the app inactive for a moment after it closes.
            try? await Task.sleep(nanoseconds: 400_000_000)
            asking = false
        }
    }

    /// Turning the lock on or off asks first, so that nobody else can.
    func set(_ want: Bool) {
        let c = LAContext()
        guard c.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            Library.shared.say("Set a passcode in the phone's Settings first.")
            return
        }
        asking = true
        Task {
            let ok = (try? await c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: want ? "Locks Enforcement." : "Turns the lock off.")) ?? false
            if ok { on = want }
            try? await Task.sleep(nanoseconds: 400_000_000)
            asking = false
        }
    }
}

struct LockCover: View {
    @ObservedObject private var lock = Lock.shared
    @Environment(\.theme) private var t

    var body: some View {
        if lock.locked || lock.covered {
            ZStack {
                Backdrop().ignoresSafeArea()
                VStack(spacing: 22) {
                    HeroGlyph(.lock, size: 96)
                    Text("Enforcement").font(Fonts.title(28)).foregroundStyle(t.title)
                    if lock.locked, !lock.covered {
                        Button("Open with \(Lock.kind)") { lock.open() }.buttonStyle(MainButton(wide: false))
                    }
                }
            }
            .transition(.opacity)
        }
    }
}
