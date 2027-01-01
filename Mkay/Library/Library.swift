import AppKit
import Observation
import UniformTypeIdentifiers

@MainActor @Observable
final class Library {
    private(set) var videos: [Video] = []
    private(set) var missing: Set<Video.ID> = []

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let art = ArtCache()
    @ObservationIgnored private let saver = DispatchQueue(label: "mkay.saver", qos: .utility)
    @ObservationIgnored private let reader = DispatchQueue(label: "mkay.reader", qos: .utility)
    private var file: URL { folder.appending(path: "library.json") }

    nonisolated static let extensions = ["mkv", "mp4", "m4v", "mov", "avi", "webm", "ts", "m2ts", "mts", "wmv", "flv", "mpg", "mpeg", "ogv", "3gp", "vob"]
    static let types = [UTType.movie] + extensions.compactMap { UTType(filenameExtension: $0) }

    static let usualHome = URL.applicationSupportDirectory.appending(path: "Mkay")
    /// Where everything Mkay remembers is kept.
    static let home: URL = {
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["MKAY_HOME"] { return URL(filePath: test) }
        #endif
        return usualHome
    }()

    init() {
        folder = Self.home
        try? FileManager.default.createDirectory(at: folder.appending(path: "Frames"), withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: file) {
            do { videos = try JSONDecoder().decode([Video].self, from: data) }
            catch {
                // Keep an unreadable library for recovery instead of overwriting it.
                try? FileManager.default.moveItem(at: file, to: folder.appending(path: "library-unreadable-\(Int(Date.now.timeIntervalSince1970)).json"))
            }
        }
        refresh()
        videos.filter { $0.state == .reading }.forEach(read)
    }

    subscript(id: Video.ID?) -> Video? { videos.first { $0.id == id } }

    /// The large one at the top: last watched, or else the newest.
    var featured: Video? {
        videos.filter { $0.played != nil && !missing.contains($0.id) }.max { $0.played! < $1.played! } ?? videos.first
    }

    /// Started but not finished, most recent first.
    var unfinished: [Video] {
        videos.filter { $0.position > 0 }.sorted { ($0.played ?? .distantPast) > ($1.played ?? .distantPast) }
    }

    /// Why a video can't be played, if it can't.
    func problem(with video: Video) -> String? {
        if missing.contains(video.id) { return "File not found" }
        return video.state == .unreadable ? "Can't be read" : nil
    }

    /// Adds files, and any videos inside folders. Returns the first one, new or already here.
    @discardableResult
    func add(_ urls: [URL]) -> Video? {
        var first: Video?
        for url in urls.flatMap(Self.expand) {
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            if let known = videos.first(where: { $0.path == path }) { first = first ?? known; continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            let video = Video(path: path, bookmark: try? URL(filePath: path).bookmarkData(), title: Video.title(for: url), bytes: Int64(size))
            videos.insert(video, at: 0)
            first = first ?? video
            read(video)
        }
        save()
        return first
    }

    /// Forgets a video. The file itself is never touched.
    func remove(_ id: Video.ID) {
        videos.removeAll { $0.id == id }
        missing.remove(id)
        art.forget(id)
        try? FileManager.default.removeItem(at: frameFile(id))
        save()
    }

    func relocate(_ id: Video.ID, to url: URL) {
        update(id) {
            $0.path = url.resolvingSymlinksInPath().path
            $0.bookmark = try? url.bookmarkData()
            $0.bytes = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            $0.state = .reading
        }
        missing.remove(id)
        if let video = self[id] { read(video) }
    }

    func setPosition(_ id: Video.ID, _ seconds: Double, of duration: Double) {
        guard duration > 0 else { return }
        // The credits count as finished, so next time starts from the beginning.
        let finished = duration - seconds < min(120, duration * 0.04)
        update(id) { $0.position = finished || seconds < 3 ? 0 : seconds }
    }

    func markPlayed(_ id: Video.ID) { update(id) { $0.played = .now } }
    func restart(_ id: Video.ID) { update(id) { $0.position = 0 } }

    func cachedArt(for video: Video, _ size: ArtCache.Size) -> CGImage? { art.cached(video.id, size) }
    func art(for video: Video, _ size: ArtCache.Size) async -> CGImage? {
        video.hasFrame ? await art.load(video.id, size, from: frameFile(video.id)) : nil
    }

    /// Finds files that moved, and marks those that are gone or on an unplugged drive.
    func refresh() {
        let list = videos
        Task.detached(priority: .utility) {
            var gone: Set<Video.ID> = [], moved: [Video.ID: String] = [:]
            for video in list where !FileManager.default.fileExists(atPath: video.path) {
                var stale = false
                if let bookmark = video.bookmark,
                   let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
                   FileManager.default.fileExists(atPath: url.path), !url.path.contains("/.Trash/") {
                    moved[video.id] = url.path
                } else { gone.insert(video.id) }
            }
            await MainActor.run { [gone, moved] in
                self.missing = gone.filter { self[$0] != nil }
                for (id, path) in moved { self.update(id) { $0.path = path } }
            }
        }
    }

    private func read(_ video: Video) {
        let id = video.id, url = video.url, target = frameFile(id)
        reader.async {
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            let grabber = FrameGrabber(url: url)
            var saved = false
            if let poster = grabber?.poster(),
               let jpeg = NSBitmapImageRep(cgImage: poster).representation(using: .jpeg, properties: [.compressionFactor: 0.82]) {
                saved = (try? jpeg.write(to: target, options: .atomic)) != nil
            }
            let duration = grabber?.duration ?? 0, width = grabber?.width ?? 0, height = grabber?.height ?? 0, ok = grabber != nil
            DispatchQueue.main.async { [saved] in
                self.art.forget(id)
                self.update(id) {
                    $0.duration = duration; $0.width = width; $0.height = height
                    $0.hasFrame = saved; $0.state = ok ? .ready : .unreadable
                }
            }
        }
    }

    private func update(_ id: Video.ID, _ change: (inout Video) -> Void) {
        guard let index = videos.firstIndex(where: { $0.id == id }) else { return }
        change(&videos[index])
        save()
    }

    private func save() {
        saver.async { [videos, file] in
            do { try JSONEncoder().encode(videos).write(to: file, options: .atomic) }
            catch { NSLog("Mkay: could not save the library: %@", error.localizedDescription) }
        }
    }

    /// Waits for saving to finish, before quitting.
    func flush() { saver.sync {} }

    private func frameFile(_ id: Video.ID) -> URL { folder.appending(path: "Frames/\(id.uuidString).jpg") }

    private static func expand(_ url: URL) -> [URL] {
        let isVideo = { (url: URL) in extensions.contains(url.pathExtension.lowercased()) }
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return isVideo(url) ? [url] : [] }
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        return (files?.compactMap { $0 as? URL } ?? []).filter(isVideo).sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }
}
