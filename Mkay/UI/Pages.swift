import SwiftUI

/// The person's own videos: the one to carry on with, the unfinished ones, then all of them.
struct VideosPage: View {
    @Environment(AppModel.self) private var app
    @State private var pastHero = false

    var body: some View {
        let library = app.library
        if let hero = library.featured {
            GeometryReader { area in
                ScrollView {
                    VStack(alignment: .leading, spacing: 34) {
                        let unfinished = library.unfinished.filter { $0.id != hero.id }
                        // Leaves room for the next row to show above the bar.
                        Hero(video: hero).frame(height: max(340, area.size.height - 290))
                        if !unfinished.isEmpty {
                            Row(title: "Continue Watching") { ForEach(unfinished) { WideCard(video: $0).frame(width: 290) } }
                        }
                        VStack(alignment: .leading, spacing: 14) {
                            Text("All Videos").font(.system(size: 19, weight: .bold)).accessibilityAddTraits(.isHeader)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 220), spacing: 22)], alignment: .leading, spacing: 26) {
                                ForEach(library.videos) { PosterCard(video: $0) }
                            }
                        }
                        .padding(.horizontal, 32)
                    }
                    .padding(.bottom, 100)
                }
                .ignoresSafeArea(edges: .top)
                .modifier(WatchesTop())
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > max(340, area.size.height - 290) - 190 } action: { _, past in pastHero = past }
            }
            .ignoresSafeArea(edges: .top)
            .overlay(alignment: .top) {
                // Keeps the window buttons clear of what scrolls under them.
                LinearGradient(colors: [.backdrop, .backdrop.opacity(0.9), .backdrop.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 64).opacity(pastHero ? 1 : 0).animation(.easeOut(duration: 0.2), value: pastHero)
                    .ignoresSafeArea(edges: .top).allowsHitTesting(false)
            }
            .overlay(alignment: .bottom) {
                // Posters fade out as they scroll under the bar.
                LinearGradient(colors: [.backdrop.opacity(0), .backdrop.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 96).allowsHitTesting(false)
            }
        } else { EmptyPage() }
    }
}

/// Tells the bar when a page is at its top.
struct WatchesTop: ViewModifier {
    @Environment(AppModel.self) private var app
    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 8 } action: { _, top in
                app.atTop = top
                if top { app.small = false }
            }
            .onAppear { app.atTop = true }
    }
}

struct EmptyPage: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        ContentUnavailableView {
            Label("No Videos Yet", systemImage: "play.rectangle.on.rectangle")
        } description: {
            Text("Drag videos into this window, or choose them from Finder.")
        } actions: {
            Button("Add Videos") { app.chooseVideos() }.buttonStyle(PlayButtonStyle()).padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct Row<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 19, weight: .bold)).accessibilityAddTraits(.isHeader).padding(.horizontal, 32)
            ScrollView(.horizontal) {
                // Padding leaves room for a lifted card and its shadow.
                LazyHStack(spacing: 18) { content }.padding(.horizontal, 32).padding(.vertical, 14)
            }
            .scrollIndicators(.never)
        }
    }
}

private struct Hero: View {
    @Environment(AppModel.self) private var app
    let video: Video

    var body: some View {
        Artwork(video: video, size: .hero)
            .overlay {
                LinearGradient(stops: [.init(color: .black.opacity(0.25), location: 0), .init(color: .clear, location: 0.2),
                                       .init(color: .clear, location: 0.4), .init(color: .backdrop.opacity(0.7), location: 0.8),
                                       .init(color: .backdrop, location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(video.title).font(.system(size: 50, weight: .heavy)).tracking(-1.2).lineLimit(2).minimumScaleFactor(0.6)
                        .shadow(color: .black.opacity(0.4), radius: 10)
                    Facts(video: video)
                    HStack(spacing: 12) {
                        Button { app.play(video) } label: { Label(video.position > 0 ? "Resume" : "Play", systemImage: "play.fill") }
                            .buttonStyle(PlayButtonStyle())
                        MoreButton(video: video, size: 42)
                        if video.position > 0 {
                            ProgressLine(value: video.progress).frame(width: 110).padding(.leading, 6)
                            Text("\(Video.length(video.duration - video.position)) left").font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    .padding(.top, 6)
                }
                .padding(.horizontal, 32).padding(.bottom, 14)
            }
            .contextMenu { VideoActions(video: video) }
    }
}

/// 16:9 artwork with the time left inside it.
private struct WideCard: View {
    @Environment(AppModel.self) private var app
    let video: Video
    @State private var hover = false

    var body: some View {
        Button { app.play(video) } label: {
            Artwork(video: video, size: .wide).aspectRatio(16 / 9, contentMode: .fit)
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(video.title).font(.system(size: 16, weight: .bold)).lineLimit(1)
                        HStack(spacing: 7) {
                            Image(systemName: "play.fill").font(.system(size: 10))
                            ProgressLine(value: video.progress).frame(width: 34)
                            Text(app.library.problem(with: video) ?? Video.length(video.duration - video.position)).font(.system(size: 13, weight: .medium))
                        }
                        .foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(.horizontal, 14).padding(.bottom, 12).padding(.trailing, 34)
                }
                .modifier(Lift(on: hover))
        }
        .buttonStyle(.plain)
        .modifier(CardExtras(video: video, hover: $hover, corner: .bottomTrailing))
    }
}

/// A saved website, with the last picture of its page.
struct SiteCard: View {
    @Environment(AppModel.self) private var app
    let site: SavedSite
    @State private var hover = false

    var body: some View {
        Button { app.openSite(site.url) } label: {
            LinearGradient(colors: [Color(white: 0.27), Color(white: 0.15)], startPoint: .top, endPoint: .bottom)
                .overlay(alignment: .top) { if let picture = app.web.pictures[site.id] { Image(nsImage: picture).resizable().scaledToFill() } }
                .overlay { LinearGradient(colors: [.black.opacity(0.85), .clear], startPoint: .bottom, endPoint: .init(x: 0.5, y: 0.35)) }
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay(alignment: .topLeading) { SiteIcon(url: site.url, size: 36).shadow(color: .black.opacity(0.35), radius: 5, y: 1).padding(12) }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(site.name).font(.system(size: 16, weight: .bold)).lineLimit(1)
                        Text(shortHost(site.url)).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                    }
                    .padding(.horizontal, 14).padding(.bottom, 12)
                }
                .modifier(Lift(on: hover))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(site.url.absoluteString)
        .contextMenu { Button("Remove from Saved", systemImage: "minus.circle") { app.web.remove(site) } }
    }
}

/// Tall poster with the title set into the artwork.
private struct PosterCard: View {
    @Environment(AppModel.self) private var app
    let video: Video
    @State private var hover = false

    var body: some View {
        let problem = app.library.problem(with: video)
        Button { app.play(video) } label: {
            Artwork(video: video, size: .poster).aspectRatio(2 / 3, contentMode: .fit)
                .overlay(alignment: .bottom) {
                    VStack(spacing: 5) {
                        Text(video.title).font(.system(size: 19, weight: .heavy)).tracking(-0.3).lineLimit(3).minimumScaleFactor(0.75)
                        Text(problem ?? (video.duration > 0 ? Video.length(video.duration) : " ")).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                    }
                    .multilineTextAlignment(.center).padding(.horizontal, 12).padding(.bottom, 14)
                }
                .modifier(Lift(on: hover))
        }
        .buttonStyle(.plain)
        .opacity(problem == nil ? 1 : 0.55)
        .modifier(CardExtras(video: video, hover: $hover, corner: .topTrailing))
    }
}

/// The menu button of a card. Building these for every card made
/// scrolling stutter, so they are created when the pointer first reaches the card, then kept.
private struct CardExtras: ViewModifier {
    let video: Video
    @Binding var hover: Bool
    let corner: Alignment
    @State private var reached = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: corner) {
                if reached { MoreButton(video: video, size: 28, glass: hover).padding(9).opacity(hover ? 1 : 0) }
            }
            .onHover { inside in hover = inside; if inside { reached = true } }
            .help(reached ? video.url.lastPathComponent : "")
            .contextMenu { VideoActions(video: video) }
    }
}

private struct Facts: View {
    @Environment(AppModel.self) private var app
    let video: Video
    var body: some View {
        HStack(spacing: 9) {
            if let problem = app.library.problem(with: video) { Text(problem) }
            else {
                if video.duration > 0 { Text(Video.length(video.duration)) }
                if let quality = video.quality {
                    Text(quality).font(.system(size: 11, weight: .bold)).padding(.horizontal, 5).padding(.vertical, 2)
                        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.5)) }
                }
            }
        }
        .font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.8))
    }
}

private struct ProgressLine: View {
    let value: Double
    var body: some View {
        GeometryReader { line in
            Capsule().fill(.white.opacity(0.35))
            Capsule().fill(.white).frame(width: max(4, line.size.width * min(1, value)))
        }
        .frame(height: 4)
    }
}

private struct MoreButton: View {
    let video: Video
    let size: CGFloat
    /// Glass is costly to draw, so hidden buttons go without.
    var glass = true
    var body: some View {
        Menu { VideoActions(video: video) } label: {
            Image(systemName: "ellipsis").font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(.white)
                .frame(width: size, height: size).contentShape(.circle)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .glassEffect(glass ? .regular.interactive() : .identity, in: .circle)
        .accessibilityLabel("More")
    }
}

private struct VideoActions: View {
    @Environment(AppModel.self) private var app
    let video: Video
    var body: some View {
        if video.position > 0 {
            Button("Play from Beginning", systemImage: "arrow.counterclockwise") {
                app.library.restart(video.id)
                if let fresh = app.library[video.id] { app.play(fresh) }
            }
        }
        if app.library.missing.contains(video.id) { Button("Locate…", systemImage: "magnifyingglass") { app.locate(video) } }
        else { Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([video.url]) } }
        Divider()
        Button("Remove from Library", systemImage: "minus.circle") { app.library.remove(video.id) }
    }
}

/// The video's own frame, filling whatever space it is given.
private struct Artwork: View {
    @Environment(AppModel.self) private var app
    let video: Video
    let size: ArtCache.Size
    @State private var loaded: CGImage?

    var body: some View {
        let image = loaded ?? app.library.cachedArt(for: video, size)
        LinearGradient(colors: [Color(white: 0.27), Color(white: 0.15)], startPoint: .top, endPoint: .bottom)
            .overlay {
                if let image { Image(decorative: image, scale: 2).resizable().scaledToFill() }
                else if !video.hasFrame { Image(systemName: video.state == .unreadable ? "exclamationmark.triangle" : "film").font(.system(size: 34)).foregroundStyle(.white.opacity(0.35)) }
            }
            .clipped()
            .task(id: "\(video.id)\(video.state)\(video.hasFrame)") {
                loaded = await app.library.art(for: video, size)
            }
    }
}
