#if DEBUG
import AppKit
import Darwin
import IOKit
import Libmpv

/// Debug builds only. Records when each video frame really reaches the screen, how evenly the
/// main thread keeps up with the display, and what it costs.
final class PerfTest: NSObject, @unchecked Sendable {
    static let shared = PerfTest()
    private let lock = NSLock()
    private var recording = false
    private var shown: [Double] = []
    private var unshown = 0
    private var ticks: [Double] = []
    private var link: CADisplayLink?
    private var gpu: [Double] = [], gpuTimer: Timer?
    private var startedAt = 0.0, cpuAt = 0.0, energyAt = 0.0
    private(set) var lastShown = 0.0
    private var countersAt: [String: Double] = [:]
    private var scroll: (view: NSScrollView, speed: CGFloat)?

    /// Called for every drawable the video layer hands out.
    /// When macOS said each frame was done with. Rougher than the time shown, but it also comes when
    /// that is missing, as can happen after Picture in Picture.
    private var arrived: [Double] = []
    private var arrivals: String {
        let gaps = lock.withLock { zip(arrived.dropFirst(), arrived).map { ($0 - $1) * 1000 } }.sorted()
        guard gaps.count > 10 else { return "" }
        return String(format: " [handed over %d gap p50 %.1f p99 %.1f max %.1f]", gaps.count, gaps[gaps.count / 2], gaps[gaps.count * 99 / 100], gaps.last!)
    }

    func track(_ drawable: CAMetalDrawable?) {
        guard recording, let drawable else { return }
        drawable.addPresentedHandler { [weak self] drawable in
            guard let self else { return }
            let now = CACurrentMediaTime()
            self.lock.withLock { self.arrived.append(now); if drawable.presentedTime > 0 { self.shown.append(drawable.presentedTime); self.lastShown = drawable.presentedTime } else { self.unshown += 1 } }
        }
    }

    @MainActor func begin(scrolling speed: CGFloat? = nil, watchMain: Bool = true) {
        let app = AppModel.shared
        lock.withLock { shown = []; arrived = []; unshown = 0 }
        ticks = []
        if let speed, let view = Self.scrollView(in: app.window?.contentView) { scroll = (view, speed) }
        // The link asks for 120 Hz, which itself can change how the display runs.
        if watchMain { link = app.window?.contentView?.displayLink(target: self, selector: #selector(tick)) }
        link?.preferredFrameRateRange = .init(minimum: 120, maximum: 120, preferred: 120)
        link?.add(to: .main, forMode: .common)
        gpu = []; gpuTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.gpu.append(Self.gpuLoad()) }
        countersAt = app.player.counters(); cpuAt = Self.cpu(); energyAt = Self.energy(); startedAt = CACurrentMediaTime(); recording = true
    }

    @MainActor func end(_ label: String, fps: Double) {
        recording = false
        let wall = CACurrentMediaTime() - startedAt, cpu = (Self.cpu() - cpuAt) / wall * 100
        gpuTimer?.invalidate()
        let watts = (Self.energy() - energyAt) / wall
        link?.invalidate(); link = nil; scroll = nil
        let now = AppModel.shared.player.counters()
        let times = lock.withLock { shown.sorted() }, gaps = zip(times.dropFirst(), times).map { ($0 - $1) * 1000 }
        var line = "PERF \(label.padding(toLength: 26, withPad: " ", startingAt: 0))"
        if fps > 0, gaps.count > 2 {
            let ideal = 1000 / fps, sorted = gaps.sorted()
            // On a 120 Hz screen a frame that is a whole refresh early or late is visible as judder.
            let uneven = gaps.filter { abs($0 - ideal) > 5 }.count
            let skipped = gaps.filter { $0 > ideal * 1.6 }.count
            line += String(format: " fps %6.2f/%.0f  gap p50 %5.1f p99 %5.1f max %5.1f  uneven %4.1f%% skipped %d", Double(gaps.count) / (times.last! - times[0]), fps, sorted[sorted.count / 2], sorted[sorted.count * 99 / 100], sorted.last!, Double(uneven) / Double(gaps.count) * 100, skipped)
        }
        let window = AppModel.shared.window
        if fps > 0, gaps.count <= 2 { line += " NO FRAMES SHOWN" }
        line += "  [shown \(times.count) not \(unshown) visible=\(window?.occlusionState.contains(.visible) == true) active=\(NSApp.isActive)]" + arrivals
        let delta = { (key: String) in Int((now[key] ?? 0) - (self.countersAt[key] ?? 0)) }
        line += "  drops vo \(delta("frame-drop-count")) dec \(delta("decoder-frame-drop-count")) late \(delta("vo-delayed-frame-count")) mistimed \(delta("mistimed-frame-count"))"
        let beats = zip(ticks.dropFirst(), ticks).map { ($0 - $1) * 1000 }
        line += String(format: "  | main %3.0fHz worst %4.0fms stalls %d | cpu %3.0f%% %.2fW gpu(whole Mac) %2.0f%% mem %.0fMB", Double(beats.count) / wall, beats.max() ?? 0, beats.filter { $0 > 25 }.count, cpu, watts, gpu.reduce(0, +) / Double(max(1, gpu.count)), Self.memory())
        print(line)
    }

    @objc private func tick(_ link: CADisplayLink) {
        ticks.append(CACurrentMediaTime())
        if let scroll {
            let clip = scroll.view.contentView, limit = (scroll.view.documentView?.bounds.height ?? 0) - clip.bounds.height
            var y = clip.bounds.origin.y + scroll.speed
            if y >= limit || y <= 0 { self.scroll?.speed *= -1; y = min(max(0, y), limit) }
            clip.scroll(to: NSPoint(x: 0, y: y)); scroll.view.reflectScrolledClipView(clip)
        }
    }

    private static func scrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let scroll = view as? NSScrollView, (scroll.documentView?.bounds.height ?? 0) > scroll.bounds.height + 50 { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    private static func cpu() -> Double {
        var usage = rusage(); getrusage(RUSAGE_SELF, &usage)
        let seconds = { (t: timeval) in Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    /// Joules the system has billed to this process.
    private static func energy() -> Double {
        var info = rusage_info_v6()
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) } }
        return Double(info.ri_energy_nj) / 1e9
    }

    /// Sweeps the playhead the way a hand would, then times how long the exact frame takes to appear.
    @MainActor func scrub() async {
        let app = AppModel.shared
        begin()
        for step in 0..<150 {
            app.scrub(to: 0.1 + 0.7 * Double(step) / 150)
            try? await Task.sleep(for: .milliseconds(13))
        }
        let sweep = lock.withLock { shown.count }, seconds = CACurrentMediaTime() - startedAt
        let last = CACurrentMediaTime()
        try? await Task.sleep(for: .milliseconds(900))
        print(String(format: "SCRUB pictures per second %.0f, exact picture %.0f ms after stopping", Double(sweep) / seconds, (lastShown - last) * 1000))
        app.endScrub()
    }

    private static func gpuLoad() -> Double {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
        defer { IOObjectRelease(service) }
        let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, nil, 0)?.takeRetainedValue() as? [String: Any]
        return (stats?["Device Utilization %"] as? NSNumber)?.doubleValue ?? -1
    }

    private static func memory() -> Double {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return Double(info.phys_footprint) / 1_048_576
    }
}
#endif
