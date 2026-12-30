import UIKit
import UniformTypeIdentifiers

/// Apple's file chooser, asked for copies.
///
/// SwiftUI's `fileImporter` asks for the original. The Files service hands that out only when the app ID in the
/// signature is the app's own; an app signed with a shared certificate carries the certificate's one app ID, and then
/// "Open" does nothing at all: no file, no error. A copy is put into the app's own folder and has no such condition.
@MainActor
enum FilePicker {
    private static var choice: Choice?

    /// `then` gets the copies once the chooser has left the screen; it isn't called when nothing was chosen.
    static func show(several: Bool, then: @escaping @MainActor ([URL]) -> Void) {
        let c = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        c.allowsMultipleSelection = several
        c.shouldShowFileExtensions = true
        let mine = Choice { [weak c] urls in
            choice = nil
            Diag.log("files chosen \(urls.count)")
            guard !urls.isEmpty else { return }
            gone(c) { then(urls) }
        }
        c.delegate = mine
        choice = mine
        present(c)
    }

    /// Over whatever is in front. The menu it was asked for from may still be closing: then once more, a moment later.
    private static func present(_ c: UIViewController, tries: Int = 25) {
        if let top = front(), !top.isBeingDismissed, !top.isBeingPresented { top.present(c, animated: true) }
        guard c.presentingViewController == nil else { return }
        guard tries > 0 else {
            Diag.log("files: could not be shown")
            choice = nil
            return Library.shared.say("The Files window could not be opened. Please try again.")
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 120_000_000)
            present(c, tries: tries - 1)
        }
    }

    private static func front() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.windows ?? []
        var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
        while let next = top?.presentedViewController { top = next }
        // The Upload menu itself, on its way out: whatever stood on it would leave with it.
        if let t = top, NSStringFromClass(type(of: t)).contains("ContextMenu") { return nil }
        return top
    }

    /// What comes next may show a sheet of its own, and iOS drops one that is asked for while another is closing.
    private static func gone(_ c: UIViewController?, _ then: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            for _ in 0..<60 where c?.presentingViewController != nil { try? await Task.sleep(nanoseconds: 50_000_000) }
            then()
        }
    }

    /// Waits until no window is opening or closing any more (`bare`: until nothing stands on the main screen), three
    /// seconds at most. What is closed or opened while something else still moves, iOS may drop.
    static func settled(bare: Bool = false) async {
        // What was told to close a moment ago begins to at the next update of the screen.
        try? await Task.sleep(nanoseconds: 120_000_000)
        for _ in 0..<60 {
            if let t = front(), !t.isBeingDismissed, !t.isBeingPresented, !bare || t.presentingViewController == nil { return }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private final class Choice: NSObject, UIDocumentPickerDelegate {
        private let done: ([URL]) -> Void
        init(_ done: @escaping ([URL]) -> Void) { self.done = done }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done(urls) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { done([]) }
    }
}
