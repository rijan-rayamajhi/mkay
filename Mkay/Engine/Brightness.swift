import AppKit
import Observation

/// Screen brightness, the same as the keyboard keys change. macOS has no public API for it, so this
/// uses the system's own private one. Displays that refuse (most external monitors) are dimmed
/// by darkening the picture instead.
@MainActor @Observable
final class Brightness {
    private(set) var level = 1.0
    /// How much black to lay over the picture, 0 to 0.85. Zero when the real backlight is used.
    var shade: Double { real ? 0 : (1 - level) * 0.85 }

    private var real = false
    @ObservationIgnored private var display: CGDirectDisplayID = CGMainDisplayID()
    @ObservationIgnored private let can: Can?
    @ObservationIgnored private let get: Get?
    @ObservationIgnored private let put: Put?

    @ObservationIgnored private let watch: Watch?
    @ObservationIgnored private let unwatch: Unwatch?
    @ObservationIgnored private var watching: CGDirectDisplayID?
    @ObservationIgnored private var lastSet = ContinuousClock.now - .seconds(1)
    @ObservationIgnored private var settle: Task<Void, Never>?

    private typealias Watch = @convention(c) (UInt32, UnsafeRawPointer?, CFNotificationCallback) -> Int32
    private typealias Unwatch = @convention(c) (UInt32, UnsafeRawPointer?) -> Int32
    private typealias Can = @convention(c) (UInt32) -> Bool
    private typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Put = @convention(c) (UInt32, Float) -> Int32

    init() {
        let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
        func find<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
        can = find("DisplayServicesCanChangeBrightness", Can.self)
        get = find("DisplayServicesGetBrightness", Get.self)
        put = find("DisplayServicesSetBrightness", Put.self)
        watch = find("DisplayServicesRegisterForBrightnessChangeNotifications", Watch.self)
        unwatch = find("DisplayServicesUnregisterForBrightnessChangeNotifications", Unwatch.self)
    }

    /// Reads the current level, which the keyboard keys may have changed since.
    func refresh(for screen: NSScreen?) {
        let id = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? CGMainDisplayID()
        let wasReal = real, moved = id != display
        display = id
        var value: Float = 0
        real = put != nil && can?(id) == true && get?(id, &value) == 0
        if real { level = Double(value) } else if wasReal || moved { level = 1 }
        follow(real ? id : nil)
    }

    /// Hears about changes made with the keyboard, in Control Center or by the light sensor.
    private func follow(_ id: CGDirectDisplayID?) {
        guard id != watching else { return }
        let me = UnsafeRawPointer(Unmanaged.passUnretained(self).toOpaque())
        if let watching { _ = unwatch?(watching, me) }
        watching = id
        guard let id else { return }
        _ = watch?(id, me) { _, observer, _, _, _ in
            // The object lives as long as the app.
            let brightness = Unmanaged<Brightness>.fromOpaque(observer!).takeUnretainedValue()
            DispatchQueue.main.async { MainActor.assumeIsolated { brightness.read() } }
        }
    }

    private func read() {
        // Our own changes echo back a moment later. Wait for them to finish, or the bar would jump.
        settle?.cancel()
        guard ContinuousClock.now - lastSet > .milliseconds(250) else {
            settle = Task {
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { read() }
            }
            return
        }
        var value: Float = 0
        if real, get?(display, &value) == 0 { level = Double(value) }
    }

    func set(_ value: Double) {
        // Never all the way down: at zero a MacBook's backlight switches off.
        level = min(1, max(0.05, value))
        lastSet = .now
        if real { _ = put?(display, Float(level)) }
    }
}
