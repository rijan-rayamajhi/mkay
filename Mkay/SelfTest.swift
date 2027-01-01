#if DEBUG
import AppKit

/// Debug builds only. Runs steps from MKAY_SCRIPT, such as
/// "add /a.mkv; play 0; wait 2; key 49; shot /tmp/a.png; quit", so the app can be
/// checked without permission to control or record the screen.
@MainActor
enum SelfTest {
    private static var held = NSPoint.zero

    static func start() {
        guard let script = ProcessInfo.processInfo.environment["MKAY_SCRIPT"] else { return }
        Task {
            try? await Task.sleep(for: .seconds(1))
            for step in script.split(separator: ";") {
                let words = step.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1).map(String.init)
                guard let name = words.first else { continue }
                await run(name, words.count > 1 ? words[1] : "")
            }
        }
    }

    private static func run(_ name: String, _ value: String) async {
        let app = AppModel.shared, player = app.player
        let numbers = value.split(separator: " ").compactMap { Double($0) }
        switch name {
        case "wait": try? await Task.sleep(for: .seconds(numbers[0]))
        case "add": app.library.add([URL(filePath: value)])
        case "play": if let video = app.library.videos.first(where: { $0.path.contains(value) }) { app.play(video) } else { print("NO VIDEO", value) }
        case "front": NSApp.activate(ignoringOtherApps: true); app.window?.makeKeyAndOrderFront(nil); try? await Task.sleep(for: .seconds(0.5)); print("FRONT active=\(NSApp.isActive) key=\(app.window?.isKeyWindow ?? false)")
        case "seek": player.seek(to: numbers[0])
        case "sub": player.selectSubtitle(value == "off" ? nil : Int(value))
        case "audio": player.selectAudio(Int(value)!)
        case "size": app.window?.setContentSize(NSSize(width: numbers[0], height: numbers[1]))
        case "key":
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                let text = ["46": "m", "3": "f", "6": "z", "35": "p"][value] ?? " "
                NSApp.postEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: app.window!.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(value)!)!, atStart: false)
            }
        case "click", "move": // measured from the top left
            let window = app.window!, spot = NSPoint(x: numbers[0], y: window.contentView!.bounds.height - numbers[1])
            if let content = window.contentView { print("HIT", content.superview?.hitTest(spot).map { String(describing: type(of: $0)) } ?? "nothing") }
            for type in name == "click" ? [NSEvent.EventType.leftMouseDown, .leftMouseUp] : [.mouseMoved] {
                NSApp.postEvent(NSEvent.mouseEvent(with: type, location: spot, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
            }
        case "hold", "scroll": // x1 y1 x2 y2 from the top left; "release" lets go of a hold
            let window = app.window!, height = window.contentView!.bounds.height
            let point = { (t: Double) in NSPoint(x: numbers[0] + (numbers[2] - numbers[0]) * t, y: height - numbers[1] - (numbers[3] - numbers[1]) * t) }
            for step in 0...12 {
                if name == "hold" {
                    NSApp.postEvent(NSEvent.mouseEvent(with: step == 0 ? .leftMouseDown : .leftMouseDragged, location: point(Double(step) / 12), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
                    held = point(1)
                } else {
                    let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32((numbers[3] - numbers[1]) / -12), wheel2: Int32((numbers[2] - numbers[0]) / -12), wheel3: 0)!
                    event.setIntegerValueField(.scrollWheelEventScrollPhase, value: step == 0 ? 1 : step == 12 ? 4 : 2)
                    event.location = CGPoint(x: window.frame.minX + numbers[0], y: NSScreen.screens[0].frame.height - window.frame.minY - height + numbers[1])
                    // Goes through the app's event queue, so it also covers the pointer being over a button.
                    for field in [51, 91, 92] { event.setIntegerValueField(CGEventField(rawValue: UInt32(field))!, value: Int64(window.windowNumber)) }
                    typealias Place = @convention(c) (CGEvent, CGPoint) -> Void
                    if let place = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation") { unsafeBitCast(place, to: Place.self)(event, CGPoint(x: numbers[0], y: numbers[1])) }
                    let ready = NSEvent(cgEvent: event)!
                    if step == 0 { print("SCROLL in window", ready.window === window, ready.locationInWindow) }
                    NSApp.sendEvent(ready)
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
        case "release":
            NSApp.postEvent(NSEvent.mouseEvent(with: .leftMouseUp, location: held, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: app.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!, atStart: false)
        case "fingers": player.view.fingers = numbers.first.map { CGFloat($0) }
        case "volume": app.volume.set(numbers[0])
        case "bright": app.brightness.refresh(for: app.window?.screen); app.brightness.set(numbers[0])
        case "state":
            let video = app.library[app.current]
            print("STATE \(value) | pip=\(app.floating) sync=\(player.text("video-sync")) win=\(app.window?.isVisible ?? false) seen=\(app.window?.occlusionState.contains(.visible) ?? false) playing=\(video?.title ?? "none") t=\(String(format: "%.1f", player.time))/\(String(format: "%.1f", player.duration)) paused=\(player.paused) ended=\(player.ended) muted=\(app.volume.muted) gain=\(player.text("volume")) aid=\(player.audioID ?? 0) sid=\(player.subtitleID ?? 0) error=\(player.error ?? "-") vol=\(String(format: "%.3f", app.volume.level)) fingers=\(player.view.fingers.map { String(format: "%.2f", $0) } ?? "-") gauge=\(app.gauge.map { "\($0)" } ?? "-") bright=\(String(format: "%.2f", app.brightness.level)) scrub=\(app.scrub.map { String(format: "%.2f", $0) } ?? "-") fills=\(player.fills) lights=\(app.window?.standardWindowButton(.closeButton)?.alphaValue ?? -1) mouse=\(app.window.map { $0.convertPoint(fromScreen: NSEvent.mouseLocation) } ?? .zero)")
            for track in player.tracks { print("  track", track.id, track.isAudio ? "audio" : "sub", track.label) }
        case "library":
            for v in app.library.videos { print("LIB \(v.title) | \(Video.length(v.duration)) \(v.quality ?? "-") | pos=\(String(format: "%.1f", v.position)) \(v.state) frame=\(v.hasFrame) missing=\(app.library.missing.contains(v.id))") }
        case "page": app.page = value == "internet" ? .internet : .videos
        case "site": app.openSite(URL(string: value)!)
        case "panel": app.web.showPanel()
        case "save": if let tab = app.web.current { app.web.toggleSaved(tab) }
        case "shield": app.web.showBlockerSettings()
        case "safari": // "ask" only asks, anything else is the button
            if value == "ask" { print("SAFARI", await Browser.safariSettingsError().map { "\($0.domain) \($0.code)" } ?? "opened") } else { app.web.showSafariSettings() }
        case "small": app.small = value == "on"
        case "wake": app.web.wake()
        case "answer": app.web.current?.answer(visit: value == "visit", remember: false)
        case "js": print("JS", (try? await app.web.current?.view.evaluateJavaScript(value)).map { "\($0 ?? "nil")" } ?? "failed")
        case "crash": // ends the process of the open site, as a crash would
            if let id = app.web.current?.view.value(forKey: "_webProcessIdentifier") as? Int32, id > 1 { kill(id, SIGKILL) }
        case "closeall": app.web.tabs.forEach(app.web.close)
        case "web": print("WEB \(value) | page=\(app.page) site=\(app.web.current?.url?.absoluteString ?? "-") title=\(app.web.current?.title ?? "-") open=\(app.web.tabs.count) saved=\(app.web.saved.count) pictures=\(app.web.pictures.count) panel=\(app.web.panel) small=\(app.small) atTop=\(app.atTop) ask=\(app.web.current?.question?.url.absoluteString ?? "-") icon=\(SiteIcons.shared.image(for: app.web.current?.url) != nil) top=\(UserDefaults.standard.bool(forKey: "islandOnTop")) full=\(app.fullScreen) lights=\(app.window?.standardWindowButton(.closeButton)?.alphaValue ?? -1) problem=\(app.web.problem ?? "-")")
        case "fullscreen": app.toggleFullScreen()
        case "command": // a menu shortcut, such as "command w"
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: app.window!.windowNumber, context: nil, characters: value, charactersIgnoringModifiers: value, isARepeat: false, keyCode: 0)!
            print("COMMAND", value, NSApp.mainMenu?.performKeyEquivalent(with: event) ?? false)
        case "menu": // lists the menu that opens next, and picks the named item
            NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
                guard let menu = note.object as? NSMenu, menu !== NSApp.mainMenu else { return }
                print("MENU", menu.items.map { ($0.state == .on ? "*" : "") + $0.title })
                fflush(stdout)
                if let index = menu.items.firstIndex(where: { $0.title == value }) { menu.performActionForItem(at: index) }
                let timer = Timer(timeInterval: 0.4, repeats: false) { _ in menu.cancelTracking() }
                RunLoop.main.add(timer, forMode: .common)
            }
        case "perf": PerfTest.shared.begin(watchMain: value != "quiet")
        case "perfscroll": PerfTest.shared.begin(scrolling: numbers[0])
        case "perfend": PerfTest.shared.end(String(value.split(separator: " ").dropFirst().joined(separator: " ")), fps: numbers[0])
        case "scrubtest": await PerfTest.shared.scrub()
        case "opentest":
            let start = CACurrentMediaTime()
            PerfTest.shared.begin()
            app.play(app.library.videos.first { $0.path.contains(value) }!)
            while PerfTest.shared.lastShown < start, CACurrentMediaTime() - start < 4 { try? await Task.sleep(for: .milliseconds(5)) }
            print(String(format: "OPEN first picture after %.0f ms", (PerfTest.shared.lastShown - start) * 1000))
        case "ontop": // covered windows don't draw, which spoils measurements
            app.window?.level = .floating; app.window?.collectionBehavior.insert(.canJoinAllSpaces); app.window?.orderFrontRegardless()
        case "hide": NSApp.hide(nil)
        case "unhide": NSApp.unhide(nil); NSApp.activate()
        case "touch": app.touch()
        case "get": print("GET \(value) = \(player.text(value))")
        case "set": let parts = value.split(separator: "=").map(String.init); player.option(parts[0], parts[1])
        case "shot": shoot(value, app.window)
        case "updates": // what the updater shows; "check" asks for one, "shot /a.png" takes a picture, "press Install" clicks
            let shown = NSApp.windows.filter { $0.isVisible && $0 !== app.window && $0.styleMask.contains(.titled) }
            if value == "check" { Updates.shared.check() }
            else if value.hasPrefix("shot ") { shoot(String(value.dropFirst(5)), shown.first) }
            else if value.hasPrefix("press ") { shown.first?.contentView.flatMap { button(String(value.dropFirst(6)), in: $0) }?.performClick(nil) }
            else { print("UPDATES \(value) | canCheck=\(Updates.shared.canCheck) daily=\(Updates.shared.checksDaily) windows=\(shown.map(\.title)) film=\(app.current != nil)") }
        case "windows":
            for w in NSApp.windows where w.isVisible { print("WINDOW", type(of: w), w.level.rawValue, w.frame, "video=\(player.view.window === w)") }
        case "drawn": // what mpv has drawn, for windows that can't be captured
            print("DRAWN", player.view.videoLayer.drawableSize, "view", player.view.bounds.size, "aspect", String(format: "%.3f", player.aspect))
            var up: NSView? = player.view
            while let view = up {
                print("  ", type(of: view), view.frame, "auto", view.translatesAutoresizingMaskIntoConstraints, view.autoresizingMask.rawValue, "scale", view.layer.map { "\($0.affineTransform().a) \($0.sublayerTransform.m11)" } ?? "-")
                up = view.superview
            }
        case "pip": // what the system's own buttons send
            let pip = app.pip
            switch value {
            case "pause": pip.paused(pip)
            case "play": pip.played(pip)
            case "back": pip.close()
            case "stop": pip.pressClose()
            default: pip.skipped(pip, by: Double(value)!)
            }
        case "closewindow": app.window?.performClose(nil)
        case "quit": NSApp.terminate(nil)
        default: print("UNKNOWN STEP", name)
        }
        fflush(stdout)
    }

    /// An app may always capture its own windows.
    private static func button(_ title: String, in view: NSView) -> NSButton? {
        if let found = view as? NSButton, found.title.hasPrefix(title) { return found }
        return view.subviews.lazy.compactMap { button(title, in: $0) }.first
    }

    private static func shoot(_ path: String, _ window: NSWindow?) {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), let window,
              let image = unsafeBitCast(symbol, to: Capture.self)(.null, 8, UInt32(window.windowNumber), 1)?.takeRetainedValue(),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { print("SHOT FAILED"); return }
        try? png.write(to: URL(filePath: path))
    }
}
#endif
