import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app
    @State private var dropping = false

    var body: some View {
        @Bindable var app = app
        ZStack {
            if app.current != nil, !app.floating { PlayerView().ignoresSafeArea() }
            else { MainPages() }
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
        .dropDestination(for: URL.self) { urls, _ in drop(urls) } isTargeted: { dropping = $0 }
        .alert("“\(app.lost?.title ?? "")” Can't Be Found", isPresented: .init(get: { app.lost != nil }, set: { if !$0 { app.lost = nil } }), presenting: app.lost) { video in
            Button("Locate…") { app.locate(video) }
            Button("Remove from Library", role: .destructive) { app.library.remove(video.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The file was moved or deleted, or its drive isn't connected.")
        }
        .alert("Something Went Wrong", isPresented: .init(get: { app.web.problem != nil }, set: { if !$0 { app.web.problem = nil } })) {
            Button("OK") {}
        } message: { Text(app.web.problem ?? "") }
    }

    private func drop(_ urls: [URL]) -> Bool {
        if let link = urls.first(where: Browser.isWeb) { app.openSite(link); return true }
        return app.library.add(urls) != nil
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
