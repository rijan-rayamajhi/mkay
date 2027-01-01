// Loads the extension into WebKit and clicks through ad tricks and normal links.
// Run: Tests/run.sh
import AppKit
import WebKit

@MainActor final class Tab: NSObject, WKWebExtensionTab, WKWebExtensionWindow, WKWebExtensionControllerDelegate, WKNavigationDelegate, WKUIDelegate {
  var view: WKWebView!
  var left: [String] = []     // where the tab or a new tab tried to go
  var loaded = false
  func webView(for c: WKWebExtensionContext) -> WKWebView? { view }
  func url(for c: WKWebExtensionContext) -> URL? { view.url }
  func window(for c: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { self }
  func tabs(for c: WKWebExtensionContext) -> [any WKWebExtensionTab] { [self] }
  func activeTab(for c: WKWebExtensionContext) -> (any WKWebExtensionTab)? { self }
  func webExtensionController(_ c: WKWebExtensionController, openWindowsFor x: WKWebExtensionContext) -> [any WKWebExtensionWindow] { [self] }
  func webExtensionController(_ c: WKWebExtensionController, focusedWindowFor x: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { self }
  func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
    let u = a.request.url!
    if a.targetFrame == nil { decisionHandler(.allow); return }
    // Same check the Mac app makes.
    if RedirectPolicy.shouldAsk(a, page: w.url) { decisionHandler(.cancel); RedirectPolicy.ask(u, in: w); return }
    if a.targetFrame!.isMainFrame && u.host != "site.test" && u.host != "localhost" && u.scheme == "https" { left.append("tab:" + u.host!); decisionHandler(.cancel); return }
    decisionHandler(.allow)
  }
  func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    left.append("new:" + (a.request.url?.host ?? "blank")); return nil
  }
  func webView(_ w: WKWebView, didFinish n: WKNavigation!) { loaded = true }
}

struct Case { let name, html: String; let expect: [String]; var ui = "ask", base = "https://site.test/" }
let big = "style='position:fixed;left:0;top:0;width:300px;height:200px;font-size:20px'"
let cases = [
  Case(name: "button opens ad tab", html: "<button \(big) onclick=\"window.open('https://ads.test/')\">Play</button>", expect: []),
  Case(name: "button redirects this tab", html: "<button \(big) onclick=\"location.href='https://ads.test/'\">Play</button>", expect: []),
  Case(name: "delayed redirect", html: "<button \(big) onclick=\"setTimeout(()=>location.replace('https://ads.test/'),300)\">Play</button>", expect: []),
  Case(name: "real page in new tab, ad in this tab", html: "<button \(big) onclick=\"window.open('https://site.test/x');location='https://ads.test/'\">Play</button>", expect: ["new:site.test"]),
  Case(name: "blank window then ad", html: "<button \(big) onclick=\"let w=window.open('');w.location='https://ads.test/'\">Play</button>", expect: []),
  Case(name: "detached link click", html: "<button \(big) onclick=\"let a=document.createElement('a');a.href='https://ads.test/';a.target='_blank';a.click()\">Play</button>", expect: []),
  Case(name: "detached link dispatchEvent", html: "<button \(big) onclick=\"let a=document.createElement('a');a.href='https://ads.test/';a.target='_blank';a.dispatchEvent(new MouseEvent('click'))\">Play</button>", expect: []),
  Case(name: "invisible link over page", html: "<button \(big)>Play</button><a href='https://ads.test/' target=_blank style='position:fixed;inset:0;z-index:9'></a>", expect: []),
  Case(name: "link swapped on mousedown", html: "<a \(big) href='https://site.test/x' onmousedown=\"this.href='https://ads.test/'\">Next</a>", expect: []),
  Case(name: "ad tab on any click", html: "<p \(big)>Text</p><script>document.addEventListener('click',()=>open('https://ads.test/'))</script>", expect: []),
  Case(name: "borrowed iframe window.open", html: "<button \(big) onclick=\"let f=document.createElement('iframe');document.body.append(f);f.contentWindow.open('https://ads.test/')\">Play</button>", expect: []),
  Case(name: "iframe opens ad tab", html: "<iframe \(big) srcdoc=\"<button style='width:280px;height:180px' onclick='window.open(&quot;https://ads.test/&quot;)'>Play</button>\"></iframe>", expect: []),
  Case(name: "iframe redirects whole page", html: "<iframe \(big) srcdoc=\"<button style='width:280px;height:180px' onclick='top.location=&quot;https://ads.test/&quot;'>Play</button>\"></iframe>", expect: []),
  Case(name: "other-origin iframe redirects whole page", html: "<iframe \(big) src=\"data:text/html,<button style='width:280px;height:180px' onclick='top.location=&quot;https://ads.test/&quot;'>Play</button>\"></iframe>", expect: []),
  Case(name: "iframe link to ad, scripted click", html: "<iframe \(big) srcdoc=\"<a id=a target=_blank href='https://ads.test/'></a><button style='width:280px;height:180px' onclick='a.click()'>Play</button>\"></iframe>", expect: []),
  Case(name: "known ad site, new tab", html: "<button \(big) onclick=\"window.open('https://popads.net/x')\">Play</button>", expect: [], ui: "notice"),
  Case(name: "known ad site, this tab", html: "<button \(big) onclick=\"location='https://www.exoclick.com/'\">Play</button>", expect: [], ui: "notice"),
  Case(name: "page forges the settings", html: "<button \(big) onclick=\"window.open('https://ads.test/')\">Play</button><script>const f=()=>document.dispatchEvent(new CustomEvent('mkay:config',{detail:JSON.stringify({off:true,allow:['ads.test'],site:'x'})}));f();setInterval(f,20)</script>", expect: []),
  Case(name: "page forges a settings channel", html: "<button \(big) onclick=\"window.open('https://ads.test/')\">Play</button><script>document.dispatchEvent(new CustomEvent('mkay:hello',{detail:'mine'}));document.dispatchEvent(new CustomEvent('mine',{detail:JSON.stringify({off:true,allow:['ads.test'],site:'x'})}))</script>", expect: []),
  Case(name: "page asks for the channel", html: "<button \(big) onclick=\"window.open('https://ads.test/')\">Play</button><script>document.addEventListener('mkay:hello',e=>document.dispatchEvent(new CustomEvent(e.detail,{detail:JSON.stringify({off:true,allow:[],site:'x'})})));document.dispatchEvent(new CustomEvent('mkay:ready'))</script>", expect: []),
  Case(name: "page rewrites JSON.parse", html: "<button \(big) onclick=\"window.open('https://ads.test/')\">Play</button><script>const p=JSON.parse;JSON.parse=t=>({...p(t),off:true})</script>", expect: []),
  Case(name: "not secure page still asks", html: "<button \(big) onclick=\"window.open('https://ads.test/')\">Play</button>", expect: [], base: "http://site.test/"),
  Case(name: "OK: normal external link", html: "<a \(big) href='https://other.test/'>Read more</a>", expect: ["tab:other.test"], ui: "none"),
  Case(name: "OK: external link in new tab", html: "<a \(big) target=_blank href='https://other.test/'>Read more</a>", expect: ["new:other.test"], ui: "none"),
  Case(name: "OK: image link", html: "<a \(big) href='https://other.test/'><img width=200 height=100></a>", expect: ["tab:other.test"], ui: "none"),
  Case(name: "OK: same-site popup", html: "<button \(big) onclick=\"window.open('https://www.site.test/x')\">Go</button>", expect: ["new:www.site.test"], ui: "none"),
  Case(name: "OK: Google sign-in button", html: "<button \(big) onclick=\"location='https://accounts.google.com/'\">Sign in</button>", expect: ["tab:accounts.google.com"], ui: "none"),
  Case(name: "OK: form to another site", html: "<form action='https://other.test/'><button \(big)>Search</button></form>", expect: ["tab:other.test"], ui: "none"),
]

@MainActor func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

@MainActor func run() async throws {
  print("start")
  let ext = try await WKWebExtension(resourceBaseURL: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
  print("manifest errors:", ext.errors)
  let ctx = WKWebExtensionContext(for: ext)
  ctx.hasAccessToPrivateData = true  // the test page uses a temporary data store, which counts as private
  for p in ext.requestedPermissions { ctx.setPermissionStatus(.grantedExplicitly, for: p) }
  for p in ext.allRequestedMatchPatterns { ctx.setPermissionStatus(.grantedExplicitly, for: p) }
  let ctl = WKWebExtensionController(configuration: .nonPersistent())
  let tab = Tab(); ctl.delegate = tab
  let cfg = WKWebViewConfiguration(); cfg.webExtensionController = ctl
  cfg.websiteDataStore = .nonPersistent()
  let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
  tab.view = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: cfg)
  tab.view.navigationDelegate = tab; tab.view.uiDelegate = tab
  win.contentView = tab.view
  win.orderFrontRegardless(); win.makeKey()
  try ctl.load(ctx)
  ctx.didOpenWindow(tab); ctx.didOpenTab(tab)
  await wait(1)

  func click(_ x: Double = 100, _ y: Double = 500) async {
    for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let e = NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: win.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
      if t == .leftMouseDown { tab.view.mouseDown(with: e) } else { tab.view.mouseUp(with: e) }; await wait(0.05)
    }
    await wait(0.9)
  }
  func open(_ html: String, base: String = "https://site.test/") async {
    tab.loaded = false
    tab.view.loadSimulatedRequest(URLRequest(url: URL(string: base)!), responseHTML: "<!doctype html><body>" + html)
    for _ in 0..<50 where !tab.loaded { await wait(0.1) }
    await wait(0.3); tab.left = []
  }
  func js(_ s: String) async -> Any? { try? await tab.view.evaluateJavaScript(s) }

  var failed = 0
  func check(_ name: String, _ ok: Bool, _ info: String) {
    print(ok ? "PASS" : "FAIL", name, ok ? "" : info)
    if !ok { failed += 1 }
  }
  let uiJS = "document.querySelector('[data-mkay]')?.dataset.mkay ?? 'none'"
  print("Navigation API:", await js("'navigation' in window") ?? "?")
  await open("<button \(big) onclick='window.hit=event.isTrusted'>x</button>"); await click()
  check("harness: trusted click arrives and guard is installed",
    await js("window.hit === true && !window.open.toString().includes('[native code]')") as? Bool == true, "")
  // Optional "shard count" arguments split the cases over parallel processes.
  let shard = CommandLine.arguments.count > 3 ? Int(CommandLine.arguments[2])! : 0
  let count = CommandLine.arguments.count > 3 ? Int(CommandLine.arguments[3])! : 1
  for (i, c) in cases.enumerated() where i % count == shard {
    await open(c.html, base: c.base); await click()
    let ui = await js(uiJS) as? String
    check(c.name, tab.left == c.expect && ui == c.ui, "went to \(tab.left), showed \(ui ?? "?")")
  }
  // Groups below share settings, so each runs in one process.
  func shown() async -> String { await js(uiJS) as? String ?? "?" }
  func expect(_ name: String, _ left: [String], _ ui: String) async {
    let now = await shown()
    check(name, tab.left == left && now == ui, "went to \(tab.left), showed \(now)")
  }
  func send(_ message: String) async {
    let popup = ctx.action(for: tab)?.popupWebView
    await wait(0.5)
    _ = try? await popup?.callAsyncJavaScript("await browser.runtime.sendMessage(\(message))", contentWorld: .page)
    await wait(0.3)
  }
  // Where the question's buttons are in this 800x600 view, from the bottom left.
  let visit = (326.0, 225.0), stay = (474.0, 225.0), remember = (271.0, 275.0)
  let newTab = cases[0].html, sameTab = cases[1].html

  if shard == 0 {
    await open(sameTab); await click()
    if let dir = ProcessInfo.processInfo.environment["SNAPSHOT"], let image = try? await tab.view.takeSnapshot(configuration: nil) {
      try? NSBitmapImageRep(data: image.tiffRepresentation!)?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/ask.png"))
    }
    await click(visit.0, visit.1)
    await expect("Visit goes there in this tab", ["tab:ads.test"], "none")
    await open(newTab); await click(); await click(visit.0, visit.1)
    await expect("Visit opens the new tab", ["new:ads.test"], "none")
    await open(sameTab); await click(); await click(stay.0, stay.1)
    await expect("Stay closes the question", [], "none")
    await click()
    await expect("Stay is not asked twice on a page", [], "notice")
  }
  if shard == 1 {
    await open(newTab); await click(); await click(remember.0, remember.1); await click(stay.0, stay.1)
    await open(newTab); await click()
    await expect("remembered Stay", [], "notice")
    await send("{type:'remember',choice:'allow',page:'https://site.test/',url:'https://ads.test/'}")
    await open(newTab); await click()
    check("remembered Visit", tab.left == ["new:ads.test"], "\(tab.left)")
  }
  if shard == 2 {
    await send("{type:'ask',on:false}")
    await open(newTab); await click()
    await expect("asking turned off blocks quietly", [], "notice")
    await send("{type:'toggle',page:'https://site.test/',on:false}")
    await open(newTab); await click()
    check("turned off for site", tab.left == ["new:ads.test"], "\(tab.left)")
  }
  if shard == 3, let port = ProcessInfo.processInfo.environment["PORT"] {
    func visitLocal() async -> String {
      tab.loaded = false
      tab.view.load(URLRequest(url: URL(string: "http://localhost:\(port)/")!))
      for _ in 0..<50 where !tab.loaded { await wait(0.1) }
      await wait(1)
      return await js("[window.adRan?'ad ran':'ad blocked', window.normalRan?'normal ran':'normal blocked', ad.offsetHeight?'box shown':'box hidden', text.offsetHeight?'text shown':'text hidden'].join()") as? String ?? "?"
    }
    let on = await visitLocal()
    check("ad script blocked and ad box hidden", on == "ad blocked,normal ran,box hidden,text shown", on)
    await send("{type:'toggle',page:'http://localhost/',on:false}")
    let off = await visitLocal()
    check("ads come back when turned off", off == "ad ran,normal ran,box shown,text shown", off)
  }
  print("context errors:", ctx.errors)
  print(failed == 0 ? "ALL PASSED" : "\(failed) FAILED"); exit(failed == 0 ? 0 : 1)
}
setvbuf(stdout, nil, _IONBF, 0)
DispatchQueue.main.asyncAfter(deadline: .now() + 45) { print("TIMED OUT"); exit(3) }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in do { try await run() } catch { print("error", error); exit(2) } }
app.run()
