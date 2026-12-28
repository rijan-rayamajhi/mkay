import AppKit
import Observation

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    let library = Library()
    let player = Player()
    let brightness = Brightness()
    private(set) var current: Video.ID?
    enum Page: Hashable { case home, library }
    var page = Page.home
    private(set) var fullScreen = false
    /// A video whose file is gone, waiting for "Locate" or "Remove".
    var lost: Video?
    /// Goes up with each keyboard or mouse action, to bring the controls back.
    private(set) var activity = 0

    /// Where the playhead is being dragged to, from 0 to 1.
    private(set) var scrub: Double?
    /// The level bar on screen just now.
    private(set) var gauge: Swipe.Kind?

    @ObservationIgnored weak var window: NSWindow? { didSet { player.matchDisplay(of: window) } }
    @ObservationIgnored private var settle: Task<Void, Never>?
    @ObservationIgnored private var resumeAfterScrub = false
    @ObservationIgnored private var swiping: (kind: Swipe.Kind, from: Double)?
    @ObservationIgnored private var gaugeTimer: Task<Void, Never>?

    private init() {
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didChangeScreenNotification,
                     NSApplication.didChangeScreenParametersNotification, .NSProcessInfoPowerStateDidChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [unowned self] _ in
                MainActor.assumeIsolated { player.matchDisplay(of: window) }
            }
        }
        for (name, on) in [(NSWindow.willEnterFullScreenNotification, true), (NSWindow.willExitFullScreenNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [unowned self] _ in
                MainActor.assumeIsolated { fullScreen = on }
            }
        }
        player.view.onClick = { [unowned self] in
            player.togglePause()
            touch()
        }
        player.view.onSwipe = { [unowned self] in swipe($0) }
        player.view.onPinch = { [unowned self] outward in
            if player.fills != outward { player.fills = outward }
            touch()
        }
        player.view.onDoubleClick = { [unowned self] in toggleFullScreen() }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [unowned self] event in
            MainActor.assumeIsolated { handle(event) } ? nil : event
        }
    }

    func touch() { activity += 1 }

    func play(_ video: Video) {
        savePosition()
        guard FileManager.default.fileExists(atPath: video.path) else {
            lost = video
            library.refresh()
            return
        }
        library.markPlayed(video.id)
        current = video.id
        player.open(video.url, at: video.position)
    }

    func closePlayer() {
        endScrub()
        savePosition()
        player.close()
        current = nil
    }

    func savePosition() {
        guard let current, player.error == nil, !player.loading else { return }
        library.setPosition(current, player.time, of: player.duration)
    }

    func open(_ urls: [URL]) {
        if let video = library.add(urls) { play(video) }
    }

    func chooseVideos() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Library.types
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.prompt = "Add"
        panel.message = "Choose videos, or a folder of them."
        if panel.runModal() == .OK { library.add(panel.urls) }
    }

    func locate(_ video: Video) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Library.types
        panel.prompt = "Use this file"
        panel.message = "Where is “\(video.title)” now?"
        if panel.runModal() == .OK, let url = panel.url { library.relocate(video.id, to: url) }
    }

    // MARK: Scrubbing and swipes

    func scrub(to point: Double) {
        guard player.duration > 0 else { return }
        if scrub == nil {
            // Hold the picture still under the finger, then carry on afterwards.
            resumeAfterScrub = !player.paused && !player.ended
            player.setPaused(true)
        }
        scrub = min(1, max(0, point))
        let target = scrub! * player.duration
        // Keyframes are quick enough to follow the hand. Once it pauses, show the exact frame.
        player.seek(to: target, exact: false)
        settle?.cancel()
        settle = Task {
            try? await Task.sleep(for: .milliseconds(80))
            if !Task.isCancelled { player.seek(to: target) }
        }
    }

    func endScrub() {
        guard let point = scrub else { return }
        settle?.cancel()
        player.seek(to: point * player.duration)
        if resumeAfterScrub { player.setPaused(false) }
        scrub = nil
        touch()
    }

    func setVolume(_ value: Double) {
        player.volume = min(100, max(0, value))
        if player.volume > 0 { player.muted = false }
    }

    private func swipe(_ swipe: Swipe) {
        guard player.error == nil, !player.loading else { return }
        switch swipe {
        case .began(let kind):
            switch kind {
            case .seek:
                guard player.duration > 0 else { return }
                swiping = (kind, player.time / player.duration)
            case .brightness:
                brightness.refresh(for: window?.screen)
                swiping = (kind, brightness.level)
            case .volume: swiping = (kind, player.muted ? 0 : player.volume / 100)
            }
            if kind != .seek { show(kind) }
        case .changed(let distance):
            guard let swiping else { return }
            let size = player.view.bounds.size
            switch swiping.kind {
            case .seek:
                // All the way across is ten minutes at most, so long films stay easy to aim.
                scrub(to: swiping.from + distance / size.width * min(1, 600 / player.duration))
            case .brightness: brightness.set(swiping.from + distance / (size.height * 0.6)); show(.brightness)
            case .volume: setVolume((swiping.from + distance / (size.height * 0.6)) * 100); show(.volume)
            }
        case .ended:
            if swiping?.kind == .seek { endScrub() }
            swiping = nil
        }
    }

    private func show(_ kind: Swipe.Kind) {
        gauge = kind
        gaugeTimer?.cancel()
        gaugeTimer = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { gauge = nil }
        }
    }

    func toggleFullScreen() { window?.toggleFullScreen(nil) }

    /// Player shortcuts. Returns true if the key was used.
    private func handle(_ event: NSEvent) -> Bool {
        guard current != nil, event.window === window,
              event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        switch event.keyCode {
        case 49: if !event.isARepeat { player.togglePause() }
        case 123: player.skip(-10)
        case 124: player.skip(10)
        case 126: setVolume(player.volume + 5); show(.volume); return true
        case 125: setVolume(player.volume - 5); show(.volume); return true
        case 53:
            if window?.styleMask.contains(.fullScreen) == true { toggleFullScreen() }
            else { closePlayer() }
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "m": player.muted.toggle()
            case "z": if !event.isARepeat { player.fills.toggle() }
            case "f": if !event.isARepeat { toggleFullScreen() }
            default: return false
            }
        }
        touch()
        return true
    }
}
