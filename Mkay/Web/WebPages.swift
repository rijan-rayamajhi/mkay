import SwiftUI
import WebKit

/// Everything except the player: a page or an open site, with the one bar over it.
struct MainPages: View {
    @Environment(AppModel.self) private var app
    @AppStorage("islandOnTop") private var onTop = false
    @State private var nearButtons = false
    @State private var overIsland = false
    @State private var awake = true
    @State private var moved = 0

    private var tab: WebTab? { app.page == .internet ? app.web.current : nil }
    /// In full screen the window buttons are in the bar that slides down with the menu bar, so they are never hidden there.
    private var buttons: Bool { tab == nil || nearButtons || app.fullScreen }
    private var shown: Bool { tab == nil || awake || overIsland || app.web.panel || tab?.question != nil }

    var body: some View {
        let web = app.web, tab = tab, asking = tab?.question != nil
        ZStack {
            if let tab {
                SiteView(view: tab.view).id(tab.id)
                // Dims the page behind a question, and closes the panel when the page is clicked.
                Color.black.opacity(asking ? 0.3 : web.panel ? 0.12 : 0)
                    .contentShape(.rect).onTapGesture { web.panel = false }.allowsHitTesting(web.panel || asking)
                    .animation(.easeOut(duration: 0.2), value: web.panel || asking)
                // The page covers the title bar, so this strip moves the window.
                Color.clear.contentShape(.rect).frame(height: 10).gesture(WindowDragGesture()).frame(maxHeight: .infinity, alignment: .top)
            } else {
                ZStack {
                    if app.page == .videos { VideosPage().transition(.opacity) } else { InternetPage().transition(.opacity) }
                }
                .animation(.easeOut(duration: 0.25), value: app.page)
            }
            Island(tab: tab, onTop: $onTop)
                .onHover { overIsland = $0 }
                .padding(.vertical, 20).padding(.horizontal, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: tab != nil && onTop ? .top : .bottom)
                .opacity(shown ? 1 : 0).allowsHitTesting(shown)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .background(tab == nil ? Color.backdrop : .black).foregroundStyle(.white)
        .onContinuousHover { phase in
            guard tab != nil else { return }
            if case .active(let point) = phase {
                nearButtons = point.y < 44 && point.x < 130
                moved += 1
                if !awake { awake = true }
            } else { nearButtons = false }
        }
        .task(id: moved / 8) { // the pointer has been still for a while
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { awake = false }
        }
        .onChange(of: web.stirred) { awake = true; moved += 8 }
        .onChange(of: tab?.id) { app.small = false }
        .onChange(of: app.page) { app.small = false }
        .onChange(of: web.panel) { app.small = false }
        .animation(.easeInOut(duration: 0.25), value: shown)
        .onChange(of: buttons, initial: true) { app.showWindowButtons(buttons) }
        .onDisappear { app.showWindowButtons(true); app.small = false }
    }
}

/// Websites: a link field, the open ones, and the saved ones.
private struct InternetPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let web = app.web, columns = [GridItem(.flexible(), spacing: 18), GridItem(.flexible())]
        GeometryReader { area in
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    LinkField(tab: nil, height: 60).modifier(IslandGlass(radius: 30))
                    if !web.tabs.isEmpty {
                        section("Open Now") {
                            ScrollView(.horizontal) {
                                HStack(spacing: 12) { ForEach(web.tabs) { Thumb(tab: $0, on: false) } }
                            }
                            .scrollIndicators(.never)
                        }
                    }
                    if !web.saved.isEmpty {
                        section("Your Sites") { LazyVGrid(columns: columns, spacing: 18) { ForEach(web.saved) { SiteCard(site: $0) } } }
                    }
                    if web.tabs.isEmpty, web.saved.isEmpty {
                        Text("Sites open here without the ads. Save one with the star to keep it on this page.")
                            .font(.system(size: 13)).foregroundStyle(.white.opacity(0.6)).frame(maxWidth: .infinity).padding(.top, -10)
                    }
                    if Browser.worksInSafari {
                        Button { web.showSafariSettings() } label: {
                            Label("Use the blocker in Safari", systemImage: "safari").font(.system(size: 13, weight: .medium)).contentShape(.rect)
                        }
                        .buttonStyle(.plain).foregroundStyle(.white.opacity(0.6)).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 580)
                .padding(.top, 60).padding(.bottom, 100)
                .frame(maxWidth: .infinity, minHeight: area.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .modifier(WatchesTop())
        }
        .background {
            EllipticalGradient(colors: [Color(red: 0.157, green: 0.169, blue: 0.208), .backdrop], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
                .overlay { Self.grain.resizable(resizingMode: .tile).opacity(0.022) }
        }
        .onAppear { web.prepare() }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 16, weight: .bold)).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    /// Fine noise, which keeps the glow from showing rings.
    private static let grain: Image = {
        let side = 256, pixels = (0..<side * side).map { _ in UInt8.random(in: 0...255) }
        let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                            bitmapInfo: [], provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return Image(decorative: image, scale: 2)
    }()
}

private struct SiteView: NSViewRepresentable {
    let view: WKWebView
    func makeNSView(context: Context) -> WKWebView { view }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
