import AppKit

/// The system's own floating video window, the one Safari uses. Apple only offers it publicly for
/// its own video players, so this uses the private framework behind it. If a system update
/// removes it, `isAvailable` turns false and the button disappears.
@MainActor
final class PictureInPicture: NSObject {
    static let isAvailable = system != nil
    private static let system: NSViewController.Type? = {
        guard dlopen("/System/Library/PrivateFrameworks/PIP.framework/PIP", RTLD_NOW) != nil,
              let found = NSClassFromString("PIPViewController") as? NSViewController.Type,
              ["presentViewControllerAsPictureInPicture:", "setDelegate:", "setPlaying:", "setAspectRatio:", "setReplacementRect:", "setReplacementWindow:"]
                .allSatisfy({ found.instancesRespond(to: NSSelectorFromString($0)) }) else { return nil }
        return found
    }()

    /// Follows the floating window's size. Left alone, the video keeps the size it had before.
    private final class Box: NSView {
        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            guard let superview else { return }
            translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                leadingAnchor.constraint(equalTo: superview.leadingAnchor), trailingAnchor.constraint(equalTo: superview.trailingAnchor),
                topAnchor.constraint(equalTo: superview.topAnchor), bottomAnchor.constraint(equalTo: superview.bottomAnchor),
            ])
        }
    }

    var onPlaying: (Bool) -> Void = { _ in }
    var onSkip: (Double) -> Void = { _ in }
    /// The window has gone, either to put the video back or because the viewer closed it.
    var onClose: (_ goingBack: Bool) -> Void = { _ in }

    private var pip: NSViewController?
    private var content: NSViewController?
    private var goingBack = true

    func open(_ view: NSView, aspect: Double, playing: Bool, from window: NSWindow?) {
        guard pip == nil, let pip = Self.system?.init() else { return }
        let box = Box(frame: view.superview?.bounds ?? view.bounds), content = NSViewController()
        content.view = box
        view.frame = box.bounds
        box.addSubview(view)
        self.pip = pip; self.content = content; goingBack = true
        pip.setValue(self, forKey: "delegate")
        pip.setValue(window, forKey: "replacementWindow")
        pip.setValue(NSValue(rect: window?.contentView?.bounds ?? .zero), forKey: "replacementRect")
        pip.setValue(NSValue(size: NSSize(width: 1000 * aspect, height: 1000)), forKey: "aspectRatio")
        setPlaying(playing)
        pip.perform(NSSelectorFromString("presentViewControllerAsPictureInPicture:"), with: content)
    }

    func setPlaying(_ playing: Bool) { pip?.setValue(playing, forKey: "playing") }

    /// Closes the window and puts the video back.
    func close() {
        guard let pip, let content else { return }
        goingBack = true
        pip.dismiss(content)
    }

    // MARK: Called by the system

    @objc(pipActionPlay:) func played(_ pip: Any) { onPlaying(true) }
    @objc(pipActionPause:) func paused(_ pip: Any) { onPlaying(false) }
    @objc(pipAction:skipInterval:) func skipped(_ pip: Any, by seconds: Double) { onSkip(seconds) }
    @objc(pipActionStop:) func stopped(_ pip: Any) { goingBack = false }
    @objc(pipActionReturn:) func returned(_ pip: Any) { goingBack = true }
    @objc(pipShouldClose:) func shouldClose(_ pip: Any) -> Bool { true }
    @objc(pipDidClose:) func closed(_ pip: Any) {
        guard self.pip != nil else { return }
        self.pip = nil; content = nil
        onClose(goingBack)
    }

    #if DEBUG
    /// Goes through the same path as the window's close button.
    func pressClose() {
        guard let pip else { return }
        let press = NSSelectorFromString("_pipAction:")
        typealias Press = @convention(c) (AnyObject, Selector, Int) -> Void
        unsafeBitCast(pip.method(for: press), to: Press.self)(pip, press, 0)
    }
    #endif
}
