import AppKit
import Observation

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    let library = Library()
    let player = Player()
    let web = Browser()
    let brightness = Brightness()
    let volume: Volume
    private(set) var current: Video.ID?
    enum Page: Hashable { case videos, internet }
    var page = Page.videos
    /// The bar at the bottom shrinks while scrolling down.
    var small = false
    /// There is nothing above to scroll back to, so the bar stays whole.
    @ObservationIgnored var atTop = true
    private(set) var fullScreen = false
    /// A video whose file is gone, waiting for "Locate" or "Remove".
    var lost: Video?
    /// Goes up with each keyboard or mouse action, to bring the controls back.
    private(set) var activity = 0

    /// Where the playhead is being dragged to, from 0 to 1.
    private(set) var scrub: Double?
    /// The level bar on screen just now.
    private(set) var gauge: Swipe.Kind?

    /// The video is in the system's floating window, and the library shows in ours.
    private(set) var floating = false

    @ObservationIgnored weak var window: NSWindow? { didSet { web.window = window } }
    @ObservationIgnored let pip = PictureInPicture()
    @ObservationIgnored private var settle: Task<Void, Never>?
    @ObservationIgnored private var resumeAfterScrub = false
    @ObservationIgnored private var swiping: (kind: Swipe.Kind, from: Double)?
    @ObservationIgnored private var gaugeTimer: Task<Void, Never>?

    private init() {
        volume = Volume { [player] in player.setGain($0) }
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didChangeScreenNotification,
                     NSApplication.didChangeScreenParametersNotification, .NSProcessInfoPowerStateDidChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [unowned self] _ in
                MainActor.assumeIsolated { player.matchDisplay() }
            }
        }
        for (name, on) in [(NSWindow.willEnterFullScreenNotification, true), (NSWindow.willExitFullScreenNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [unowned self] note in
                let changed = note.object as? NSWindow // a website's full screen video has a window of its own
                MainActor.assumeIsolated { if changed === window { fullScreen = on } }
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
        pip.onPlaying = { [unowned self] playing in
            if playing == (player.paused || player.ended) { player.togglePause() }
        }
        pip.onSkip = { [unowned self] in player.skip($0) }
        pip.onClose = { [unowned self] in floatingClosed(goingBack: $0) }
        NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [unowned self] event in
            MainActor.assumeIsolated { scrolled(event) }
            return event
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [unowned self] event in
            MainActor.assumeIsolated { handle(event) } ? nil : event
        }
    }

    func touch() { activity += 1 }

    private func scrolled(_ event: NSEvent) {
        guard current == nil || floating, !(page == .internet && web.panel), event.window === window,
              abs(event.scrollingDeltaY) > max(2, abs(event.scrollingDeltaX)) else { return }
        let down = event.scrollingDeltaY < 0 && (web.current != nil || !atTop)
        if small != down { small = down; web.wake() }
    }

    func play(_ video: Video) {
        if floating {
            pip.close()
            if video.id == current { return }
        }
        savePosition()
        guard FileManager.default.fileExists(atPath: video.path) else {
            lost = video
            library.refresh()
            return
        }
        web.select(nil)
        library.markPlayed(video.id)
        current = video.id
        player.open(video.url, at: video.position)
    }

    func closePlayer() {
        endScrub()
        savePosition()
        player.close()
        current = nil
        Updates.shared.filmClosed()
    }

    // MARK: Picture in Picture

    func float() {
        guard PictureInPicture.isAvailable, current != nil, !floating, player.error == nil, !player.loading, player.aspect > 0 else { return }
        endScrub()
        player.view.floating = true
        pip.open(player.view, aspect: player.aspect, playing: !player.paused && !player.ended, from: window)
        floating = true
    }

    /// Keeps the floating window's play button right, and brings errors back where they can be read.
    func updateFloating() {
        guard floating else { return }
        if player.error != nil { return pip.close() }
        pip.setPlaying(!player.paused && !player.ended)
    }

    private func floatingClosed(goingBack: Bool) {
        player.view.floating = false
        player.view.removeFromSuperview()
        floating = false
        if goingBack {
            if window?.isMiniaturized == true { window?.deminiaturize(nil) }
            window?.makeKeyAndOrderFront(nil)
            NSApp.activate()
            touch()
        } else {
            closePlayer()
            // Nothing of the app is left on screen, so finish as if its last window was closed.
            if let window, !window.isVisible, !window.isMiniaturized, !NSApp.isHidden { NSApp.terminate(nil) }
        }
    }

    func savePosition() {
        guard let current, player.error == nil, !player.loading else { return }
        library.setPosition(current, player.time, of: player.duration)
    }

    func open(_ urls: [URL]) {
        if let link = urls.first(where: Browser.isWeb) { return openSite(link) }
        if let video = library.add(urls) { play(video) }
    }

    // MARK: Web

    func openSite(_ url: URL) {
        showInternet()
        web.open(url)
    }

    /// Asks for a link: in the island when a site is showing, or else on the Internet page.
    func askForLink() {
        if page == .internet, web.current != nil { web.showPanel() } else { showInternet() }
    }

    func showVideos() {
        web.select(nil)
        page = .videos
    }

    private func showInternet() {
        if current != nil, !floating { closePlayer() }
        page = .internet
    }

    /// The red, yellow and green buttons.
    func showWindowButtons(_ shown: Bool) {
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window?.standardWindowButton(button)?.animator().alphaValue = shown ? 1 : 0
        }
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
            case .volume: swiping = (kind, volume.muted ? 0 : volume.level)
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
            case .volume: volume.set(swiping.from + distance / (size.height * 0.6)); show(.volume)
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
        if event.keyCode == 53, web.panel, page == .internet, event.window === window, window?.attachedSheet == nil {
            web.panel = false
            return true
        }
        guard current != nil, !floating, event.window === window,
              event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        switch event.keyCode {
        case 49: if !event.isARepeat { player.togglePause() }
        case 123: player.skip(-10)
        case 124: player.skip(10)
        case 126: volume.set(volume.level + 0.05); show(.volume); return true
        case 125: volume.set(volume.level - 0.05); show(.volume); return true
        case 53:
            if window?.styleMask.contains(.fullScreen) == true { toggleFullScreen() }
            else { closePlayer() }
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "m": volume.setMuted(!volume.muted); show(.volume); return true
            case "z": if !event.isARepeat { player.fills.toggle() }
            case "p": if !event.isARepeat { float() }
            case "f": if !event.isARepeat { toggleFullScreen() }
            default: return false
            }
        }
        touch()
        return true
    }
}
