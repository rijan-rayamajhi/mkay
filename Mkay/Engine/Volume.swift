import AudioToolbox
import Observation

/// The Mac's own volume, the same as the keyboard keys change. Outputs without one, such as many
/// HDMI screens, are turned down inside the player instead.
@MainActor @Observable
final class Volume {
    private(set) var level = 1.0
    private(set) var muted = false
    var silent: Bool { muted || level == 0 }

    /// Turns the player's own sound up or down, from 0 to 1.
    @ObservationIgnored private let setGain: (Double) -> Void
    @ObservationIgnored private var device = AudioObjectID(kAudioObjectUnknown)
    @ObservationIgnored private var real = false
    @ObservationIgnored private var canMute = false
    @ObservationIgnored private var lastSet = ContinuousClock.now - .seconds(1)
    @ObservationIgnored private var settle: Task<Void, Never>?

    private static let output = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
    private static let main = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
    private static let mute = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)

    /// Core Audio calls these on its own thread. The object lives as long as the app.
    private static let levelChanged: AudioObjectPropertyListenerProc = { _, _, _, context in
        let volume = Unmanaged<Volume>.fromOpaque(context!).takeUnretainedValue()
        DispatchQueue.main.async { MainActor.assumeIsolated { volume.read() } }
        return noErr
    }
    private static let outputChanged: AudioObjectPropertyListenerProc = { _, _, _, context in
        let volume = Unmanaged<Volume>.fromOpaque(context!).takeUnretainedValue()
        DispatchQueue.main.async { MainActor.assumeIsolated { volume.follow() } }
        return noErr
    }

    init(setGain: @escaping (Double) -> Void) {
        self.setGain = setGain
        listen(AudioObjectID(kAudioObjectSystemObject), Self.output, Self.outputChanged, true)
        follow()
    }

    func set(_ value: Double) {
        level = min(1, max(0, value))
        lastSet = .now
        if real { write(Self.main, Float32(level)) } else { UserDefaults.standard.set(level * 100, forKey: "volume") }
        if muted, level > 0 { setMuted(false) } else { applyGain() }
    }

    func setMuted(_ value: Bool) {
        muted = value
        lastSet = .now
        if canMute { write(Self.mute, UInt32(value ? 1 : 0)) }
        applyGain()
    }

    /// Switches to whatever the Mac is playing through now, such as headphones just connected.
    private func follow() {
        if real { listen(device, Self.main, Self.levelChanged, false) }
        if canMute { listen(device, Self.mute, Self.levelChanged, false) }
        device = get(AudioObjectID(kAudioObjectSystemObject), Self.output, AudioObjectID(kAudioObjectUnknown)) ?? AudioObjectID(kAudioObjectUnknown)
        real = settable(Self.main)
        canMute = real && settable(Self.mute)
        if real { listen(device, Self.main, Self.levelChanged, true) }
        else { level = (UserDefaults.standard.object(forKey: "volume") as? Double ?? 80) / 100 }
        if canMute { listen(device, Self.mute, Self.levelChanged, true) } else { muted = false }
        lastSet = .now - .seconds(1)
        read()
        applyGain()
    }

    private func read() {
        guard real else { return }
        // Our own changes echo back a moment later. Wait for them to finish, or the bar would jump.
        settle?.cancel()
        guard ContinuousClock.now - lastSet > .milliseconds(250) else {
            settle = Task {
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { read() }
            }
            return
        }
        if let value = get(device, Self.main, Float32(0)) { level = Double(value) }
        if canMute, let value = get(device, Self.mute, UInt32(0)) { muted = value != 0 }
    }

    private func applyGain() {
        setGain(muted && !canMute ? 0 : real ? 1 : level)
    }

    // MARK: Core Audio

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private func settable(_ address: AudioObjectPropertyAddress) -> Bool {
        var address = address, answer: DarwinBoolean = false
        return AudioObjectHasProperty(device, &address) && AudioObjectIsPropertySettable(device, &address, &answer) == noErr && answer.boolValue
    }

    private func get<T: BitwiseCopyable>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ start: T) -> T? {
        var address = address, value = start, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private func write<T: BitwiseCopyable>(_ address: AudioObjectPropertyAddress, _ value: T) {
        var address = address, value = value
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value)
    }

    private func listen(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ call: AudioObjectPropertyListenerProc, _ on: Bool) {
        var address = address
        let context = Unmanaged.passUnretained(self).toOpaque()
        if on { AudioObjectAddPropertyListener(object, &address, call, context) }
        else { AudioObjectRemovePropertyListener(object, &address, call, context) }
    }
}
