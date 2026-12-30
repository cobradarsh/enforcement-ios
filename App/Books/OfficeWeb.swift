import Foundation
import UIKit
import WebKit

/// Old Word files, presentations, spreadsheets and Apple's Pages and Keynote: iOS can show them in a web view, and
/// from there the text can be taken.
@MainActor
final class OfficeWeb: NSObject, WKNavigationDelegate {
    private var web: WKWebView?
    private var done: CheckedContinuation<Void, Error>?

    static func text(_ url: URL) async throws -> [RawParagraph] {
        let w = OfficeWeb()
        return try await w.read(url)
    }

    private func read(_ url: URL) async throws -> [RawParagraph] {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 1200), configuration: config)
        web.navigationDelegate = self
        self.web = web
        let limit = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 90_000_000_000)
            self?.finish(BookProblem.damaged)
        }
        defer {
            limit.cancel()
            web.stopLoading()
            web.navigationDelegate = nil
            self.web = nil
        }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            done = c
            web.loadFileURL(url, allowingReadAccessTo: url)
        }
        // Slides and sheets fill in after the page itself has loaded.
        try await Task.sleep(nanoseconds: 700_000_000)
        let html = (try? await web.evaluateJavaScript("document.documentElement.outerHTML")) as? String ?? ""
        let made = await Task.detached(priority: .userInitiated) { HTMLText.read(Array(html.utf8)).paragraphs }.value
        if made.reduce(0, { $0 + $1.text.count }) > 40 { return made }
        let plain = (try? await web.evaluateJavaScript("document.body ? document.body.innerText : ''")) as? String ?? ""
        let lines = plain.components(separatedBy: "\n").map { $0.trimmed }.filter { !$0.isEmpty }
        guard !lines.isEmpty else {
            throw BookProblem.unsupported("iOS could not get the text out of this document. Save it as a PDF and add that.")
        }
        return lines.map { RawParagraph($0) }
    }

    private func finish(_ error: Error?) {
        guard let c = done else { return }
        done = nil
        if let error { c.resume(throwing: error) } else { c.resume() }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(nil) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(BookProblem.damaged) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(BookProblem.damaged) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(BookProblem.tooLarge) }

    /// Nothing but the file itself is loaded.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let scheme = action.request.url?.scheme ?? ""
        decisionHandler(["http", "https"].contains(scheme) ? .cancel : .allow)
    }
}
