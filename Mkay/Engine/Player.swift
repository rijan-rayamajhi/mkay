import AppKit
import Libmpv
import Observation

struct Track: Identifiable, Equatable {
    let id: Int
    let isAudio: Bool
    let label: String
}

/// One mpv instance for the life of the app.
///
/// Every call made from the main thread uses mpv's async API. mpv's video thread
/// may need the main thread, so a blocking call from here could deadlock.
@MainActor @Observable
final class Player {
    private(set) var time = 0.0
    private(set) var duration = 0.0
    private(set) var paused = true
    private(set) var ended = false
    private(set) var loading = false
    private(set) var tracks: [Track] = []
    private(set) var audioID: Int?
    private(set) var subtitleID: Int?
    private(set) var error: String?
    /// Zooms in until the black bars are gone, cropping the edges. Off shows the whole picture.
    var fills: Bool {
        didSet {
            set("panscan", fills ? "1" : "0")
            resized() // A paused picture isn't redrawn otherwise.
            UserDefaults.standard.set(fills, forKey: "fills")
        }
    }

    @ObservationIgnored let view = VideoView()
    @ObservationIgnored private nonisolated(unsafe) let mpv: OpaquePointer
    @ObservationIgnored private let events = DispatchQueue(label: "mkay.mpv.events")
    @ObservationIgnored private var awake: NSObjectProtocol?
    @ObservationIgnored private var active = false
    private(set) var aspect = 0.0
    @ObservationIgnored private var nudged = false
    @ObservationIgnored private var resizing = false

    init() {
        fills = UserDefaults.standard.bool(forKey: "fills")
        guard let handle = mpv_create() else { fatalError("mpv could not start") }
        mpv = handle

        var layer = Int64(Int(bitPattern: Unmanaged.passUnretained(view.videoLayer).toOpaque()))
        mpv_set_option(mpv, "wid", MPV_FORMAT_INT64, &layer)
        let options = [
            "vo": "gpu-next", "gpu-api": "vulkan", "gpu-context": "moltenvk",
            "hwdec": "videotoolbox", "ytdl": "no", "config": "no",
            "idle": "yes", "keep-open": "yes", "osd-level": "0", "reset-on-next-file": "aid,sid,video-aspect-override",
            "input-media-keys": "no", "input-default-bindings": "no",
            "sub-auto": "fuzzy", "subs-match-os-language": "yes", "subs-fallback": "yes",
            "volume-max": "100", "panscan": fills ? "1" : "0",
        ]
        for (name, value) in options where mpv_set_option_string(mpv, name, value) < 0 {
            NSLog("Mkay: mpv rejected option %@=%@", name, value)
        }
        mpv_request_log_messages(mpv, "warn")
        let started = mpv_initialize(mpv)
        if started < 0 { error = "The video engine could not start: \(String(cString: mpv_error_string(started)))" }

        mpv_observe_property(mpv, 0, "time-pos", MPV_FORMAT_DOUBLE)
        mpv_observe_property(mpv, 0, "duration", MPV_FORMAT_DOUBLE)
        mpv_observe_property(mpv, 0, "pause", MPV_FORMAT_FLAG)
        mpv_observe_property(mpv, 0, "eof-reached", MPV_FORMAT_FLAG)
        mpv_observe_property(mpv, 0, "video-params/aspect", MPV_FORMAT_DOUBLE)
        mpv_observe_property(mpv, 0, "track-list", MPV_FORMAT_STRING)
        #if DEBUG
        mpv_observe_property(mpv, 0, "hwdec-current", MPV_FORMAT_STRING)
        #endif
        view.onResize = { [unowned self] in resized() }
        view.onWindowChange = { [unowned self] in matchDisplay() }
        mpv_set_wakeup_callback(mpv, { context in
            let player = Unmanaged<Player>.fromOpaque(context!).takeUnretainedValue()
            player.events.async { player.drain() }
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    // MARK: Controls

    /// Shows frames in step with the screen's refresh. Timed by the audio clock alone, up to half of
    /// all frames landed one refresh early or late, which looks like stutter. When the window
    /// can't be seen, or in Low Power Mode, the audio clock is the safer and cheaper choice.
    func matchDisplay() {
        let window = view.window
        let rate = (window?.screen ?? NSScreen.main)?.maximumFramesPerSecond ?? 0
        // The system shows a floating video itself, so our own window for it always counts as hidden.
        let seen = window?.occlusionState.contains(.visible) == true || view.floating
        let locked = rate > 0 && seen && !ProcessInfo.processInfo.isLowPowerModeEnabled
        if locked { set("override-display-fps", String(rate)) }
        set("video-sync", locked ? "display-resample" : "audio")
    }

    func open(_ url: URL, at start: Double) {
        time = start; duration = 0; aspect = 0; tracks = []; audioID = nil; subtitleID = nil
        error = nil; ended = false; loading = true; active = true; paused = false
        set("pause", "no")
        command("loadfile", url.path, "replace", "-1", "start=\(start)")
        keepAwake()
    }

    func close() {
        active = false; loading = false
        command("stop")
        keepAwake()
    }

    func togglePause() {
        if ended { seek(to: 0); set("pause", "no") } else { setPaused(!paused) }
    }

    /// The player's own loudness, from 0 to 1, on top of the Mac's volume.
    func setGain(_ value: Double) { set("volume", String(value * 100)) }

    func setPaused(_ value: Bool) { paused = value; set("pause", value ? "yes" : "no") }

    func seek(to seconds: Double, exact: Bool = true) {
        guard duration > 0 else { return }
        let target = min(max(0, seconds), duration)
        time = target
        ended = false
        command("seek", String(target), exact ? "absolute+exact" : "absolute+keyframes")
    }

    func skip(_ seconds: Double) { seek(to: time + seconds) }
    func selectAudio(_ id: Int) { set("aid", String(id)) }
    func selectSubtitle(_ id: Int?) {
        set("sid", id.map(String.init) ?? "no")
        // A paused picture isn't redrawn with the new subtitle unless we seek in place.
        if paused, !ended { command("seek", String(time), "absolute+exact") }
    }
    /// Lifts plain subtitles above the control bar while it is showing.
    func liftSubtitles(_ lifted: Bool) {
        let bar = 95 / max(400, view.bounds.height) * 100
        set("sub-pos", String(Int(lifted ? 100 - bar : 100)))
    }

    /// MPVKit's Metal output only reads the layer's size when the video's format changes, so without
    /// this the picture keeps its old size in the corner. Moving the aspect ratio by a hundredth
    /// of a percent is invisible, and makes mpv read the size again, even while paused.
    private func resized() {
        guard !resizing else { return }
        resizing = true
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            resizing = false
            guard active, aspect > 0 else { return }
            nudged.toggle()
            set("video-aspect-override", String(aspect * (nudged ? 1.0001 : 0.9999)))
        }
    }

    private func set(_ name: String, _ value: String) {
        value.withCString { text in
            var text: UnsafePointer<CChar>? = text
            mpv_set_property_async(mpv, 0, name, MPV_FORMAT_STRING, &text)
        }
    }

    private func command(_ words: String...) {
        let copies = words.map { strdup($0) }
        defer { copies.forEach { free($0) } }
        var args = copies.map { UnsafePointer<CChar>($0) } + [nil]
        mpv_command_async(mpv, 0, &args)
    }

    private func show(_ list: (tracks: [Track], audio: Int?, subtitle: Int?)) {
        tracks = list.tracks; audioID = list.audio; subtitleID = list.subtitle
    }

    private func keepAwake() {
        let wanted = active && !paused && error == nil
        if wanted, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Playing video")
        } else if !wanted, let token = awake {
            ProcessInfo.processInfo.endActivity(token); awake = nil
        }
    }

    #if DEBUG
    /// Blocking reads, for tests only.
    func counters() -> [String: Double] {
        events.sync {
            var result: [String: Double] = [:]
            for name in ["frame-drop-count", "decoder-frame-drop-count", "vo-delayed-frame-count", "mistimed-frame-count", "display-fps", "vsync-jitter", "estimated-vf-fps"] {
                var value = 0.0
                if mpv_get_property(mpv, name, MPV_FORMAT_DOUBLE, &value) >= 0 { result[name] = value }
            }
            return result
        }
    }
    func text(_ name: String) -> String { mpv_get_property_string(mpv, name).map { let s = String(cString: $0); mpv_free($0); return s } ?? "-" }
    func option(_ name: String, _ value: String) { set(name, value) }
    #endif

    // MARK: Events (runs on `events`)

    private nonisolated func drain() {
        while let event = mpv_wait_event(mpv, 0)?.pointee, event.event_id != MPV_EVENT_NONE {
            switch event.event_id {
            case MPV_EVENT_FILE_LOADED:
                // Reopening a file can leave these unchanged, and then no change event arrives.
                var length = 0.0
                mpv_get_property(mpv, "duration", MPV_FORMAT_DOUBLE, &length)
                let list = mpv_get_property_string(mpv, "track-list")
                let parsed = Self.parse(Data((list.map { String(cString: $0) } ?? "[]").utf8))
                mpv_free(list)
                main { [length] in $0.loading = false; $0.duration = length; $0.show(parsed) }
            case MPV_EVENT_END_FILE:
                let end = event.data.assumingMemoryBound(to: mpv_event_end_file.self).pointee
                guard end.reason == MPV_END_FILE_REASON_ERROR else { break }
                let reason = String(cString: mpv_error_string(end.error))
                NSLog("Mkay: could not play file: %@", reason)
                main {
                    guard $0.active else { return }
                    $0.loading = false
                    $0.error = "The file may be damaged or in a format Mkay can't read (\(reason))."
                    $0.keepAwake()
                }
            case MPV_EVENT_LOG_MESSAGE:
                let log = event.data.assumingMemoryBound(to: mpv_event_log_message.self).pointee
                NSLog("mpv %@: %@", String(cString: log.prefix), String(cString: log.text).trimmingCharacters(in: .newlines))
            case MPV_EVENT_PROPERTY_CHANGE:
                change(event.data.assumingMemoryBound(to: mpv_event_property.self).pointee)
            default: break
            }
        }
    }

    private nonisolated func change(_ property: mpv_event_property) {
        guard let data = property.data else { return }
        switch String(cString: property.name) {
        case "time-pos":
            let value = data.load(as: Double.self)
            // Four updates a second is plenty for the clock and the scrubber.
            main { if $0.active, !$0.loading, abs($0.time - value) > 0.24 { $0.time = value } }
        case "duration":
            let value = data.load(as: Double.self)
            main { $0.duration = value }
        case "video-params/aspect":
            let value = data.load(as: Double.self)
            // The first value after opening is the video's own; later ones are our nudges.
            main { if $0.aspect == 0, !$0.loading, value > 0 { $0.aspect = value; $0.resized() } }
        case "pause":
            let value = data.load(as: Int32.self) != 0
            main { $0.paused = value; $0.keepAwake() }
        case "eof-reached":
            let value = data.load(as: Int32.self) != 0
            main { $0.ended = value; if value { $0.time = $0.duration } }
        case "track-list":
            guard let text = data.load(as: UnsafePointer<CChar>?.self) else { return }
            let parsed = Self.parse(Data(String(cString: text).utf8))
            main { $0.show(parsed) }
        #if DEBUG
        case "hwdec-current":
            if let text = data.load(as: UnsafePointer<CChar>?.self) { NSLog("Mkay: hwdec=%@", String(cString: text)) }
        #endif
        default: break
        }
    }

    private nonisolated func main(_ update: @escaping @MainActor (Player) -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { update(self) } }
    }

    private nonisolated static func parse(_ json: Data) -> (tracks: [Track], audio: Int?, subtitle: Int?) {
        struct Raw: Decodable {
            let id: Int, type: String, title: String?, lang: String?, selected: Bool?, count: Int?
            enum CodingKeys: String, CodingKey { case id, type, title, lang, selected, count = "demux-channel-count" }
        }
        let raw = (try? JSONDecoder().decode([Raw].self, from: json)) ?? []
        let tracks = raw.filter { $0.type == "audio" || $0.type == "sub" }.map { track in
            var parts: [String] = []
            if let lang = track.lang, lang != "und" {
                parts.append(Locale.current.localizedString(forIdentifier: Locale.canonicalLanguageIdentifier(from: lang)) ?? lang)
            }
            if let title = track.title, !title.isEmpty, title != parts.first { parts.append(title) }
            if parts.isEmpty { parts.append("Track \(track.id)") }
            if track.type == "audio", let count = track.count {
                parts.append([1: "mono", 2: "stereo", 6: "5.1", 8: "7.1"][count] ?? "\(count) channels")
            }
            return Track(id: track.id, isAudio: track.type == "audio", label: parts.joined(separator: ", "))
        }
        let selected = { (type: String) in raw.first { $0.type == type && $0.selected == true }?.id }
        return (tracks, selected("audio"), selected("sub"))
    }
}
