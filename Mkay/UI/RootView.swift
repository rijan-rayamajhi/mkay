import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app
    @State private var dropping = false

    var body: some View {
        @Bindable var app = app
        ZStack {
            if app.current != nil, !app.floating { PlayerView().ignoresSafeArea() } else { browser }
            if dropping {
                Label("Drop to add", systemImage: "plus").font(.system(size: 22, weight: .semibold))
                    .padding(.horizontal, 30).frame(height: 64).glassEffect(.regular, in: .capsule)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.5)).ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        .background(WindowReader { app.window = $0 })
        .background(PositionSaver())
        .onChange(of: app.player.paused) { app.updateFloating() }
        .onChange(of: app.player.ended) { app.updateFloating() }
        .onChange(of: app.player.error) { app.updateFloating() }
        .dropDestination(for: URL.self) { urls, _ in app.library.add(urls) != nil } isTargeted: { dropping = $0 }
        .alert("“\(app.lost?.title ?? "")” Can't Be Found", isPresented: .init(get: { app.lost != nil }, set: { if !$0 { app.lost = nil } }), presenting: app.lost) { video in
            Button("Locate…") { app.locate(video) }
            Button("Remove from Library", role: .destructive) { app.library.remove(video.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The file was moved or deleted, or its drive isn't connected.")
        }
    }

    private var browser: some View {
        Group {
            if app.library.videos.isEmpty { EmptyPage() }
            else if app.page == .home { HomePage() }
            else { LibraryPage() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.backdrop)
        .overlay(alignment: .top) {
            if !app.library.videos.isEmpty {
                ZStack {
                    TabBar()
                    Button("Add videos", systemImage: "plus") { app.chooseVideos() }
                        .buttonStyle(GlassCircle(size: 40)).help("Add videos")
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.horizontal, 20).padding(.top, 14)
            }
        }
        .ignoresSafeArea()
    }
}

/// Home and Library, floating over the artwork. The highlight slides between them.
private struct TabBar: View {
    @Environment(AppModel.self) private var app
    @Namespace private var space

    var body: some View {
        HStack(spacing: 2) {
            tab("Home", "house.fill", .home)
            tab("Library", "rectangle.stack.fill", .library)
        }
        .padding(4).glassEffect(.regular, in: .capsule)
        .animation(.spring(duration: 0.35, bounce: 0.2), value: app.page)
    }

    private func tab(_ name: String, _ symbol: String, _ page: AppModel.Page) -> some View {
        let on = app.page == page
        return Button { app.page = page } label: {
            Label(name, systemImage: symbol).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(on ? 1 : 0.7))
                .padding(.horizontal, 18).frame(height: 32)
                .background { if on { Capsule().fill(.white.opacity(0.22)).matchedGeometryEffect(id: "tab", in: space) } }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Saves the place every few seconds. Kept apart so the clock doesn't redraw everything.
private struct PositionSaver: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        Color.clear.onChange(of: Int(app.player.time / 5)) { app.savePosition() }
    }
}

struct WindowReader: NSViewRepresentable {
    let found: (NSWindow) -> Void
    final class Reader: NSView {
        var found: (NSWindow) -> Void = { _ in }
        override func viewDidMoveToWindow() { if let window { found(window) } }
    }
    func makeNSView(context: Context) -> Reader { let view = Reader(); view.found = found; return view }
    func updateNSView(_ view: Reader, context: Context) {}
}
