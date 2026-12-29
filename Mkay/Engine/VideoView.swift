import AppKit
import SwiftUI

/// The layer mpv draws into.
final class VideoLayer: CAMetalLayer {
    // MoltenVK sometimes sets a 1x1 drawable to force a present, which flickers.
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set { if newValue.width > 1, newValue.height > 1 { super.drawableSize = newValue } }
    }

    #if DEBUG
    override func nextDrawable() -> CAMetalDrawable? {
        let drawable = super.nextDrawable()
        PerfTest.shared.track(drawable)
        return drawable
    }
    #endif

    // Only takes effect on the main thread, but mpv sets it from its own.
    // Async, so mpv's video thread can never wait on the main thread.
    override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set {
            if Thread.isMainThread { super.wantsExtendedDynamicRangeContent = newValue }
            else { DispatchQueue.main.async { super.wantsExtendedDynamicRangeContent = newValue } }
        }
    }
}

final class VideoView: NSView {
    let videoLayer = VideoLayer()
    var onClick: () -> Void = {}
    var onDoubleClick: () -> Void = {}
    var onPinch: (_ outward: Bool) -> Void = { _ in }
    var onSwipe: (Swipe) -> Void = { _ in }
    var onResize: () -> Void = {}
    var onWindowChange: () -> Void = {}
    /// In Picture in Picture the system handles the mouse, so clicks and drags pass through.
    var floating = false
    private var movingWindow = false
    private var origin: NSPoint?
    private var swipe = SwipeTracker()
    private var monitor: Any?
    /// Where the fingers are on the trackpad, from 0 at its left edge to 1 at its right.
    var fingers: CGFloat? { didSet { touched = ProcessInfo.processInfo.systemUptime } }
    private var touched = 0.0

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 1280, height: 720))
        videoLayer.backgroundColor = NSColor.black.cgColor
        videoLayer.framebufferOnly = true
        videoLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        resizeDrawable()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer { videoLayer }
    override func layout() { super.layout(); resizeDrawable() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); resizeDrawable() }

    private func resizeDrawable() {
        let scale = window?.backingScaleFactor ?? videoLayer.contentsScale
        videoLayer.contentsScale = scale
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        guard size != videoLayer.drawableSize, size.width > 1, size.height > 1 else { return }
        videoLayer.drawableSize = size
        onResize()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { floating ? nil : super.hitTest(point) }

    private var pinch = 0.0
    override func magnify(with event: NSEvent) {
        if event.phase == .began { pinch = 0 }
        pinch += event.magnification
        if abs(pinch) > 0.12 { onPinch(pinch > 0); pinch = 0 }
    }

    // Click to pause, double-click for full screen. Dragging the top edge moves the window;
    // dragging anywhere else scrubs, or changes brightness or volume.
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        origin = point
        movingWindow = point.y > bounds.height - 56
        swipe.start(left: point.x < bounds.midX)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let origin else { return }
        if movingWindow { self.origin = nil; window?.performDrag(with: event); return }
        let point = convert(event.locationInWindow, from: nil)
        if let change = swipe.move(to: CGSize(width: point.x - origin.x, height: point.y - origin.y)) { onSwipe(change) }
    }
    override func mouseUp(with event: NSEvent) {
        guard origin != nil else { return }
        origin = nil
        if swipe.isActive { swipe.reset(); onSwipe(.ended); return }
        onClick()
        if event.clickCount == 2 { onDoubleClick() }
    }

    /// While the player is open, two-finger swipes work wherever the pointer is, even over a button.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil; fingers = nil
        onWindowChange()
        guard let window, !floating else { return }
        // Without this, macOS doesn't send finger positions.
        for view in [self, window.contentView] { view?.allowedTouchTypes.insert(.indirect) }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.gesture, .scrollWheel]) { [weak self] event in
            guard let self, let window = self.window, event.window === window else { return event }
            if event.type == .scrollWheel { scrollWheel(with: event); return nil }
            // Other kinds of touch have no position on a trackpad, and asking for one is an error.
            let touches = event.touches(matching: .any, in: nil).filter { $0.type == .indirect }
            guard !touches.isEmpty else { return event }
            let down = touches.filter { !$0.phase.isDisjoint(with: .touching) }.map(\.normalizedPosition.x)
            fingers = down.isEmpty ? nil : down.reduce(0, +) / CGFloat(down.count)
            return event
        }
    }

    /// Two fingers on a trackpad work like a drag, and the side of the trackpad they are on picks
    /// brightness or volume. A mouse has no sides, so there the pointer picks.
    override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase.isEmpty else { return }
        // Follow the fingers whichever way the "natural scrolling" setting is.
        let natural: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        let x = event.scrollingDeltaX * natural, up = -event.scrollingDeltaY * natural
        var left = convert(event.locationInWindow, from: nil).x < bounds.midX
        // Lifting off isn't always reported, so an old position may be left over from before.
        if let fingers, !event.phase.isEmpty, ProcessInfo.processInfo.systemUptime - touched < 0.5 { left = fingers < 0.5 }
        switch event.phase {
        case .began:
            swipe.start(left: left)
        case .changed:
            let total = CGSize(width: swipe.total.width + x, height: swipe.total.height + up)
            if let change = swipe.move(to: total) { onSwipe(change) }
        case .ended, .cancelled:
            if swipe.isActive { onSwipe(.ended) }
            swipe.reset()
        case []:
            guard up != 0 else { return }
            onSwipe(.began(left ? .brightness : .volume))
            onSwipe(.changed(up * (event.hasPreciseScrollingDeltas ? 1 : 10)))
            onSwipe(.ended)
        default: break
        }
    }
}

enum Swipe {
    enum Kind { case seek, brightness, volume }
    case began(Kind)
    /// Points moved since the start: right for seeking, up for the others.
    case changed(CGFloat)
    case ended
}

/// Decides what a movement is for once it has gone far enough, then sticks with it.
struct SwipeTracker {
    private(set) var total = CGSize.zero
    private var left = false
    private var kind: Swipe.Kind?
    private var offset: CGFloat = 0
    var isActive: Bool { kind != nil }

    mutating func start(left: Bool) { self = SwipeTracker(); self.left = left }
    mutating func reset() { self = SwipeTracker() }

    mutating func move(to total: CGSize) -> Swipe? {
        self.total = total
        guard let kind else {
            guard hypot(total.width, total.height) > 8 else { return nil }
            let sideways = abs(total.width) > abs(total.height)
            let chosen: Swipe.Kind = sideways ? .seek : left ? .brightness : .volume
            kind = chosen
            offset = sideways ? total.width : total.height
            return .began(chosen)
        }
        return .changed((kind == .seek ? total.width : total.height) - offset)
    }
}

struct VideoSurface: NSViewRepresentable {
    let view: VideoView
    func makeNSView(context: Context) -> NSView {
        let box = NSView()
        view.frame = box.bounds
        view.autoresizingMask = [.width, .height]
        box.addSubview(view)
        return box
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
