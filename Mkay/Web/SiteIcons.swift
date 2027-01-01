import Observation
import SwiftUI
import WebKit

/// "www.example.com" -> "example.com"
func shortHost(_ url: URL?) -> String {
    guard let host = url?.host() else { return "" }
    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
}

/// Website icons, fetched from the websites themselves and kept on this Mac.
@MainActor @Observable
final class SiteIcons {
    static let shared = SiteIcons()
    private var images: [String: NSImage] = [:]
    @ObservationIgnored private var looked: Set<String> = []

    func image(for url: URL?) -> NSImage? {
        let host = shortHost(url)
        if let image = images[host] { return image }
        if !host.isEmpty, looked.insert(host).inserted, let image = NSImage(contentsOf: file(host)) {
            Task { images[host] = image } // not while a view is being drawn
        }
        return nil
    }

    /// Asks the open page where its icon is. Larger ones come first.
    func fetch(from view: WKWebView) async {
        let host = shortHost(view.url)
        guard !host.isEmpty, images[host] == nil else { return }
        let script = """
            const links = [...document.querySelectorAll('link[rel~="icon"],link[rel="apple-touch-icon"]')];
            const size = l => l.rel.includes('apple') ? 180 : parseInt(l.sizes?.value) || 16;
            return [...links.sort((a, b) => size(b) - size(a)).map(l => l.href), location.origin + '/favicon.ico'].slice(0, 4);
            """
        let found = try? await view.callAsyncJavaScript(script, contentWorld: .defaultClient) as? [String]
        for link in found ?? [] {
            guard let url = URL(string: link), url.scheme == "https",
                  let (data, response) = try? await URLSession.shared.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200,
                  data.count < 1_000_000, let image = NSImage(data: data), image.isValid, image.size.width > 0 else { continue }
            images[host] = image
            try? FileManager.default.createDirectory(at: file(host).deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file(host))
            return
        }
    }

    private func file(_ host: String) -> URL { Library.home.appending(path: "Icons/\(host.replacing("/", with: "_"))") }
}

/// A site's own icon, or its first letter until there is one.
struct SiteIcon: View {
    let url: URL?
    let size: CGFloat
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        if let image = SiteIcons.shared.image(for: url) {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                .padding(size * 0.14).frame(width: size, height: size).background(.white, in: shape).clipShape(shape)
        } else {
            Text(shortHost(url).prefix(1).uppercased()).font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(.white)
                .frame(width: size, height: size).background(Color(white: 0.32), in: shape)
        }
    }
}
