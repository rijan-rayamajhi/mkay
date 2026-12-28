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

    private typealias Can = @convention(c) (UInt32) -> Bool
    private typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Put = @convention(c) (UInt32, Float) -> Int32

    init() {
        let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
        func find<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
        can = find("DisplayServicesCanChangeBrightness", Can.self)
        get = find("DisplayServicesGetBrightness", Get.self)
        put = find("DisplayServicesSetBrightness", Put.self)
    }

    /// Reads the current level, which the keyboard keys may have changed since.
    func refresh(for screen: NSScreen?) {
        let id = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? CGMainDisplayID()
        let wasReal = real, moved = id != display
        display = id
        var value: Float = 0
        real = put != nil && can?(id) == true && get?(id, &value) == 0
        if real { level = Double(value) } else if wasReal || moved { level = 1 }
    }

    func set(_ value: Double) {
        // Never all the way down: at zero a MacBook's backlight switches off.
        level = min(1, max(0.05, value))
        if real { _ = put?(display, Float(level)) }
    }
}
