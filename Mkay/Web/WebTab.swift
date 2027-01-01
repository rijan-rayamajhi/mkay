import AppKit
import Observation
import WebKit

/// A redirect waiting for the user's answer.
struct Question {
    let token: String
    let url: URL
    let opensNewTab: Bool
}

/// One open website.
@MainActor @Observable
final class WebTab: NSObject, Identifiable {
    let view: WKWebView
    private(set) var url: URL?
    private(set) var title = ""
    private(set) var loading = false
    /// Whether the page is light, so the glass over it turns light too.
    private(set) var light = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var preview: NSImage?
    var question: Question?

    @ObservationIgnored private weak var browser: Browser?
    @ObservationIgnored private var watching: [NSKeyValueObservation] = []

    init(browser: Browser, configuration: WKWebViewConfiguration) {
        view = WKWebView(frame: .zero, configuration: configuration)
        self.browser = browser
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        watching = [
            // Mkay is always dark. Websites follow the Mac's own setting.
            NSApp.observe(\.effectiveAppearance, options: .initial) { [weak self] app, _ in
                MainActor.assumeIsolated { self?.view.appearance = app.effectiveAppearance }
            },
            view.observe(\.title) { [weak self] _, _ in MainActor.assumeIsolated { self?.changed(.title) } },
            view.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { self?.changed(.URL) } },
            view.observe(\.isLoading) { [weak self] _, _ in MainActor.assumeIsolated { self?.changed(.loading) } },
            view.observe(\.canGoBack) { [weak self] _, _ in MainActor.assumeIsolated { self?.refresh() } },
            view.observe(\.underPageBackgroundColor, options: .initial) { [weak self] _, _ in MainActor.assumeIsolated { self?.readColor() } },
            view.observe(\.canGoForward) { [weak self] _, _ in MainActor.assumeIsolated { self?.refresh() } },
        ]
    }

    private func readColor() {
        guard let color = view.underPageBackgroundColor.usingColorSpace(.sRGB) else { return }
        let now = 0.299 * color.redComponent + 0.587 * color.greenComponent + 0.114 * color.blueComponent > 0.6
        if light != now { light = now }
    }

    private func refresh() {
        if url != view.url { url = view.url }
        let name = view.title.flatMap { $0.isEmpty ? nil : $0 } ?? view.url?.host() ?? "New Site"
        if title != name { title = name }
        if loading != view.isLoading { loading = view.isLoading }
        readColor()
        if canGoBack != view.canGoBack { canGoBack = view.canGoBack }
        if canGoForward != view.canGoForward { canGoForward = view.canGoForward }
    }

    private func changed(_ what: WKWebExtension.TabChangedProperties) {
        refresh()
        browser?.context?.didChangeTabProperties(what, for: self)
    }

    /// Passes the answer to the blocker, which remembers it and continues in this tab.
    func answer(visit: Bool, remember: Bool) {
        guard let question else { return }
        self.question = nil
        let answer: [String: Any] = ["token": question.token, "choice": visit ? "allow" : "deny", "remember": remember]
        if let data = try? JSONSerialization.data(withJSONObject: answer) {
            view.callAsyncJavaScript("document.dispatchEvent(new CustomEvent('mkay:answer', { detail }))",
                                     arguments: ["detail": String(decoding: data, as: UTF8.self)], in: nil, in: .page)
        }
        if visit, question.opensNewTab { browser?.open(question.url) }
    }

    /// Takes a small picture of the page for the panel and the home page.
    func capture() {
        guard view.window != nil, view.bounds.width > 0, let page = url else { return }
        let config = WKSnapshotConfiguration()
        config.rect = CGRect(x: 0, y: 0, width: view.bounds.width, height: min(view.bounds.height, view.bounds.width * 9 / 16))
        config.snapshotWidth = 580
        view.takeSnapshot(with: config) { [weak self] image, _ in
            guard let self, let image else { return }
            preview = image
            browser?.keep(image, of: page)
        }
    }
}

extension WebTab: WKWebExtensionTab {
    func webView(for context: WKWebExtensionContext) -> WKWebView? { view }
    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { browser }
}

extension WebTab: WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return decisionHandler(.cancel) }
        guard ["http", "https", "about", "blob", "data", "webkit-extension"].contains(scheme) else {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated { openElsewhere(url, scheme) }
            return
        }
        if RedirectPolicy.shouldAsk(action, page: view.url) {
            decisionHandler(.cancel)
            return RedirectPolicy.ask(url, in: view)
        }
        decisionHandler(action.shouldPerformDownload ? .download : .allow)
    }

    func webView(_ view: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(response.canShowMIMEType ? .allow : .download)
    }

    func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) { question = nil } // it was about the previous page

    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
        Task { await SiteIcons.shared.fetch(from: view) }
        Task { try? await Task.sleep(for: .seconds(1)); capture() }
    }

    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        let error = error as NSError
        // 102: became a download or a question. 204: shown by something else, such as a media player.
        let stopped = error.code == NSURLErrorCancelled || error.domain == "WebKitErrorDomain" && [102, 204].contains(error.code)
        if !stopped { browser?.problem = "That page could not be opened. \(error.localizedDescription)" }
        if view.url == nil, view.backForwardList.currentItem == nil { browser?.close(self) } // nothing to show in it
    }

    /// Links for other apps, such as mail or a meeting. Always asks, except for mail and phone numbers.
    private func openElsewhere(_ url: URL, _ scheme: String) {
        guard let other = NSWorkspace.shared.urlForApplication(toOpen: url) else { return }
        if !["mailto", "tel"].contains(scheme) {
            let name = FileManager.default.displayName(atPath: other.path)
            guard alert("This page wants to open \(name).", cancel: true).runModal() == .alertFirstButtonReturn else { return }
        }
        NSWorkspace.shared.open(url)
    }

    func webView(_ view: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let browser else { return nil }
        return browser.add(WebTab(browser: browser, configuration: configuration)).view
    }

    func webViewDidClose(_ view: WKWebView) { browser?.close(self) }

    // MARK: Messages and file pickers that websites ask for

    private func alert(_ text: String, cancel: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = view.url?.host() ?? "Website"
        alert.informativeText = text
        alert.addButton(withTitle: "OK")
        if cancel { alert.addButton(withTitle: "Cancel") }
        return alert
    }

    func webView(_ view: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
        alert(message, cancel: false).runModal()
        completionHandler()
    }

    func webView(_ view: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
        completionHandler(alert(message, cancel: true).runModal() == .alertFirstButtonReturn)
    }

    func webView(_ view: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (String?) -> Void) {
        let alert = alert(prompt, cancel: true)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        completionHandler(alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil)
    }

    func webView(_ view: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        completionHandler(panel.runModal() == .OK ? panel.urls : nil)
    }

    // MARK: Downloads always ask where to save

    func webView(_ view: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { begin(download) }
    func webView(_ view: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { begin(download) }

    /// Downloads and the sites they came from, so closing a site doesn't stop its downloads.
    private static var downloads: [WKDownload: WebTab] = [:]
    private func begin(_ download: WKDownload) {
        download.delegate = self
        Self.downloads[download] = self
    }

    func downloadDidFinish(_ download: WKDownload) { Self.downloads[download] = nil }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename name: String, completionHandler: @escaping @MainActor (URL?) -> Void) {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MKAY_SCRIPT"] != nil { return completionHandler(Library.home.appending(path: name)) }
        #endif
        let panel = NSSavePanel()
        panel.message = "\(response.url?.host() ?? "This website") wants to download a file."
        panel.nameFieldStringValue = name
        guard panel.runModal() == .OK, let url = panel.url else { return completionHandler(nil) }
        try? FileManager.default.removeItem(at: url) // the panel already confirmed replacing it
        completionHandler(url)
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        Self.downloads[download] = nil
        if (error as NSError).code != NSURLErrorCancelled { browser?.problem = "The download failed. \(error.localizedDescription)" }
    }
}
