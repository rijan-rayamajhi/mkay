import WebKit

/// Catches the one redirect a web page cannot see: an embedded frame from another
/// website sending the whole page away. The question itself is shown by the extension.
@MainActor enum RedirectPolicy {
  static func shouldAsk(_ action: WKNavigationAction, page: URL?) -> Bool {
    guard let target = action.targetFrame, target.isMainFrame, !action.sourceFrame.isMainFrame,
          action.navigationType != .backForward, action.navigationType != .reload,
          let url = action.request.url, ["http", "https"].contains(url.scheme),
          let from = page?.host(), let to = url.host() else { return false }
    return site(from) != site(to)
  }

  static func ask(_ url: URL, in view: WKWebView) {
    guard let data = try? JSONEncoder().encode(["url": url.absoluteString, "kind": "tab"]) else { return }
    view.callAsyncJavaScript("document.dispatchEvent(new CustomEvent('mkay:blocked', { detail }))",
      arguments: ["detail": String(decoding: data, as: UTF8.self)], in: nil, in: .page)
  }

  /// "www.example.co.uk" -> "example.co.uk". Matches siteOf in the extension.
  static func site(_ host: String) -> String {
    let p = host.lowercased().split(separator: ".").map(String.init)
    if p.count <= 2 || p.allSatisfy({ Int($0) != nil }) { return host.lowercased() }
    let twoPart = p[p.count - 1].count == 2 && ["co", "com", "org", "net", "gov", "edu", "ac", "ne", "or"].contains(p[p.count - 2])
    return p.suffix(twoPart ? 3 : 2).joined(separator: ".")
  }
}
