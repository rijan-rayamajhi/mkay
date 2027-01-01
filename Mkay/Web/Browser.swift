import AppKit
import Observation
import SafariServices
import WebKit

struct SavedSite: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var url: URL
}

/// The open websites, the saved ones, and the blocker that runs on all of them.
@MainActor @Observable
final class Browser: NSObject {
    private(set) var tabs: [WebTab] = []
    private(set) var current: WebTab?
    private(set) var saved: [SavedSite] = []
    /// Small pictures of the saved sites, for the home page.
    private(set) var pictures: [SavedSite.ID: NSImage] = [:]
    var problem: String?

    /// Whether the island shows the panel, and whether its link replaces the current page.
    var panel = false
    private(set) var editing = false
    /// Goes up when something happens that should bring a faded island back.
    private(set) var stirred = 0
    /// Where the shield is in the window, so its settings open from it.
    @ObservationIgnored var shield = CGRect.zero
    @ObservationIgnored weak var window: NSWindow?

    @ObservationIgnored private(set) var context: WKWebExtensionContext?
    @ObservationIgnored private var starting = false
    @ObservationIgnored private var waiting: [URL] = []
    @ObservationIgnored private lazy var controller: WKWebExtensionController = {
        let controller = WKWebExtensionController(configuration: Self.testing ? .nonPersistent() : .default())
        controller.delegate = self
        return controller
    }()
    /// Test runs must not touch the user's cookies and blocker settings.
    private static let testing = Library.home != Library.usualHome
    @ObservationIgnored private lazy var websiteData = Self.testing ? WKWebsiteDataStore.nonPersistent() : .default()

    private var file: URL { Library.home.appending(path: "sites.json") }
    private func picture(_ id: SavedSite.ID) -> URL { Library.home.appending(path: "Sites/\(id.uuidString).jpg") }

    override init() {
        super.init()
        if let data = try? Data(contentsOf: file) {
            do { saved = try JSONDecoder().decode([SavedSite].self, from: data) }
            catch { // Keep an unreadable list for recovery instead of overwriting it.
                try? FileManager.default.moveItem(at: file, to: Library.home.appending(path: "sites-unreadable-\(Int(Date.now.timeIntervalSince1970)).json"))
            }
        }
        for site in saved { pictures[site.id] = NSImage(contentsOf: picture(site.id)) }
    }

    func wake() { stirred += 1 }

    // MARK: Blocker

    /// Starts the blocker when the web is first used, so people who only play files don't pay for it.
    func prepare() {
        guard context == nil, !starting else { return }
        starting = true
        Task {
            do {
                try await start()
                let urls = waiting
                waiting = []
                urls.forEach(open)
            } catch {
                waiting = []
                problem = "The blocker could not start, so no sites will be opened. \(error.localizedDescription)"
            }
            starting = false
        }
    }

    private func start() async throws {
        guard let url = Bundle.main.builtInPlugInsURL?.appending(path: "Mkay Blocker.appex"),
              let bundle = Bundle(url: url) else { throw CocoaError(.fileNoSuchFile) }
        let blocker = try await WKWebExtension(appExtensionBundle: bundle)
        let context = WKWebExtensionContext(for: blocker)
        context.uniqueIdentifier = "blocker"
        context.hasAccessToPrivateData = Self.testing // a temporary data store counts as private
        for permission in blocker.requestedPermissions { context.setPermissionStatus(.grantedExplicitly, for: permission) }
        for pattern in blocker.allRequestedMatchPatterns { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
        try controller.load(context)
        self.context = context
        context.didOpenWindow(self)
        context.didFocusWindow(self)
    }

    func showBlockerSettings() { context?.performAction(for: current) }

    /// Safari only accepts the blocker from an app signed with an Apple developer certificate.
    static let worksInSafari: Bool = {
        var code: SecCode?, still: SecStaticCode?, facts: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &still) == errSecSuccess, let still,
              SecCodeCopySigningInformation(still, SecCSFlags(rawValue: kSecCSSigningInformation), &facts) == errSecSuccess else { return false }
        return (facts as? [CFString: Any])?[kSecCodeInfoTeamIdentifier] != nil
    }()

    /// Safari answers "not found" when it has not noticed this copy of the app yet, or knows another one.
    /// So on a failure the blocker is registered again, and Safari is asked once more.
    func showSafariSettings() {
        Task {
            if await Self.safariSettingsError() == nil { return }
            await Self.register()
            try? await Task.sleep(for: .seconds(1.5))
            guard let error = await Self.safariSettingsError() else { return }
            problem = "Safari hasn't noticed the blocker yet. Quit Safari, open it again, then try once more. (\(error.domain) \(error.code))"
        }
    }

    static func safariSettingsError() async -> NSError? {
        await withCheckedContinuation { done in
            SFSafariApplication.showPreferencesForExtension(withIdentifier: "local.mkay.player.Blocker") { done.resume(returning: $0 as NSError?) }
        }
    }

    private static func register() async {
        guard let blocker = Bundle.main.builtInPlugInsURL?.appending(path: "Mkay Blocker.appex") else { return }
        LSRegisterURL(Bundle.main.bundleURL as CFURL, true)
        let tool = Process()
        tool.executableURL = URL(filePath: "/usr/bin/pluginkit")
        tool.arguments = ["-a", blocker.path]
        await withCheckedContinuation { done in
            tool.terminationHandler = { _ in done.resume() }
            do { try tool.run() } catch { tool.terminationHandler = nil; done.resume() }
        }
    }

    // MARK: Tabs

    static func isWeb(_ url: URL) -> Bool { ["http", "https"].contains(url.scheme?.lowercased()) }

    static func link(from text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace),
              let url = URL(string: text.contains("://") ? text : "https://" + text), isWeb(url),
              let host = url.host(), host.contains(".") || host == "localhost" else { return nil }
        return url
    }

    /// Nothing is opened until the blocker is running.
    func open(_ url: URL) {
        guard context != nil else { waiting.append(url); return prepare() }
        if let tab = tabs.first(where: { $0.url == url }) { return select(tab) }
        let config = WKWebViewConfiguration()
        config.webExtensionController = controller
        config.websiteDataStore = websiteData
        config.applicationNameForUserAgent = "Version/27.2 Safari/605.1.15"
        config.preferences.isElementFullscreenEnabled = true
        add(WebTab(browser: self, configuration: config)).view.load(URLRequest(url: url))
    }

    @discardableResult
    func add(_ tab: WebTab) -> WebTab {
        tabs.append(tab)
        context?.didOpenTab(tab)
        select(tab)
        return tab
    }

    func showPanel(editing: Bool = false) {
        self.editing = editing
        current?.capture()
        wake()
        panel = true
    }

    /// Shows a site, or none. Sites stay open but stop playing when Mkay shows something else.
    func select(_ tab: WebTab?) {
        panel = false
        guard tab !== current else { return }
        let previous = current
        previous?.capture()
        if tab == nil { previous?.view.pauseAllMediaPlayback() }
        current = tab
        if let tab { context?.didActivateTab(tab, previousActiveTab: previous) }
        wake()
    }

    func selectNext() {
        guard !tabs.isEmpty else { return }
        let index = tabs.firstIndex { $0 === current } ?? -1
        select(tabs[(index + 1) % tabs.count])
    }

    func close(_ tab: WebTab) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        tabs.remove(at: index)
        if current === tab { select(tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)]) }
        context?.didCloseTab(tab, windowIsClosing: false)
        tab.view.stopLoading()
        tab.view.loadHTMLString("", baseURL: nil) // stops any sound
    }

    // MARK: Saved sites

    func isSaved(_ tab: WebTab) -> Bool { saved.contains { $0.url == tab.url } }

    func toggleSaved(_ tab: WebTab) {
        guard let url = tab.url else { return }
        if let site = saved.first(where: { $0.url == url }) { return remove(site) }
        saved.append(SavedSite(name: tab.title, url: url))
        store()
        if let preview = tab.preview { keep(preview, of: url) }
    }

    func remove(_ site: SavedSite) {
        saved.removeAll { $0.id == site.id }
        pictures[site.id] = nil
        try? FileManager.default.removeItem(at: picture(site.id))
        store()
    }

    /// Keeps the picture if it is of a saved site.
    func keep(_ image: NSImage, of url: URL) {
        guard let site = saved.first(where: { $0.url == url }) else { return }
        pictures[site.id] = image
        guard let data = image.tiffRepresentation.flatMap(NSBitmapImageRep.init)?.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { return }
        try? FileManager.default.createDirectory(at: picture(site.id).deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: picture(site.id), options: .atomic)
    }

    private func store() {
        do { try JSONEncoder().encode(saved).write(to: file, options: .atomic) }
        catch { problem = "Your saved sites could not be stored. \(error.localizedDescription)" }
    }
}

extension Browser: WKWebExtensionWindow, WKWebExtensionControllerDelegate {
    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { tabs }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { current }
    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor context: WKWebExtensionContext) -> [any WKWebExtensionWindow] { [self] }
    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { self }

    /// The blocker asks here before a redirect, so the question can be real glass.
    func webExtensionController(_ controller: WKWebExtensionController, sendMessage message: Any, toApplicationWithIdentifier id: String?,
                                for context: WKWebExtensionContext, replyHandler: @escaping (Any?, (any Error)?) -> Void) {
        guard let message = message as? [String: Any], message["type"] as? String == "ask", let token = message["token"] as? String,
              let url = (message["url"] as? String).flatMap(URL.init), Self.isWeb(url),
              let tab = tabs.first(where: { $0.url?.absoluteString == message["page"] as? String }) ?? current
        else { return replyHandler(["shown": false], nil) }
        tab.question = Question(token: token, url: url, opensNewTab: message["kind"] as? String == "new")
        replyHandler(["shown": true], nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action,
                                for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if let content = window?.contentView {
            var spot = shield
            if !content.isFlipped { spot.origin.y = content.bounds.height - spot.maxY }
            let above = shield.midY > content.bounds.midY
            action.popupPopover?.show(relativeTo: spot, of: content, preferredEdge: above == content.isFlipped ? .minY : .maxY)
        }
        completionHandler(nil)
    }
}
