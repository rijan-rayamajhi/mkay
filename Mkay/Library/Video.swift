import Foundation

struct Video: Codable, Identifiable, Equatable {
    enum State: String, Codable { case reading, ready, unreadable }

    var id = UUID()
    var path: String
    var bookmark: Data?
    var title: String
    var bytes: Int64
    var duration = 0.0
    var height = 0
    var width = 0
    var position = 0.0
    var added = Date.now
    var played: Date?
    var state = State.reading
    var hasFrame = false

    var url: URL { URL(filePath: path) }
    var progress: Double { duration > 0 ? position / duration : 0 }

    /// "4K", "1080p" and so on.
    var quality: String? {
        // Judge by both sides: a widescreen film is 1920x800 but still 1080p, and a phone video can be upright.
        let lines = max(min(width, height), max(width, height) * 9 / 16)
        guard lines > 0 else { return nil }
        return lines >= 2000 ? "4K" : "\([1440, 1080, 720, 576, 480].first { lines >= $0 - 20 } ?? height)p"
    }

    static func length(_ seconds: Double) -> String {
        let minutes = Int(seconds) / 60
        if minutes == 0 { return "\(Int(seconds))s" }
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }

    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "Night.Ferry.2024.1080p.WEB.x264.mkv" becomes "Night Ferry 2024".
    static func title(for url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent
        var title = name.replacing(/^\[[^\]]*\]\s*/, with: "")
        if !title.contains(" ") { title = title.replacing(/[._]+/, with: " ") }
        title = title.replacing(/(?i)[\s\-\[(]+(2160p|1440p|1080p|720p|576p|480p|4k|uhd|web-?dl|web-?rip|web|blu-?ray|bdrip|brrip|hdtv|dvdrip|x26[45]|h\s?26[45]|hevc)\b.*$/, with: "")
        title = title.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? name : title
    }
}
