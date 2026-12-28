import AppKit
import Libmpv

/// Reads details and still images from a file, off screen.
/// Not thread-safe: create and use each one on a single background queue.
final class FrameGrabber {
    let duration: Double
    let width: Int
    let height: Int
    private let mpv: OpaquePointer
    private let renderer: OpaquePointer

    init?(url: URL) {
        guard let handle = mpv_create() else { return nil }
        for (name, value) in ["vo": "libmpv", "config": "no", "ytdl": "no", "pause": "yes", "aid": "no", "sid": "no",
                              // Software decoding took 3 CPU cores while scrubbing and left hundreds of MB behind.
                              "hwdec": "videotoolbox-copy", "vd-lavc-threads": "4", "hr-seek": "no", "keep-open": "yes", "sub-auto": "no", "audio-file-auto": "no"] {
            mpv_set_option_string(handle, name, value)
        }
        guard mpv_initialize(handle) >= 0 else { mpv_terminate_destroy(handle); return nil }

        var context: OpaquePointer?
        let created = MPV_RENDER_API_TYPE_SW.withCString { api in
            var params = [mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: UnsafeMutableRawPointer(mutating: api)), mpv_render_param()]
            return mpv_render_context_create(&context, handle, &params)
        }
        guard created >= 0, let context else { mpv_terminate_destroy(handle); return nil }

        Self.command(handle, "loadfile", url.path)
        var loaded = false, failed = false
        let deadline = Date.now.addingTimeInterval(20)
        while !loaded, !failed, Date.now < deadline {
            guard let event = mpv_wait_event(handle, 0.05)?.pointee else { break }
            if event.event_id == MPV_EVENT_FILE_LOADED { loaded = true }
            if event.event_id == MPV_EVENT_END_FILE { failed = true }
        }
        guard loaded else {
            mpv_render_context_free(context); mpv_terminate_destroy(handle); return nil
        }
        var length = 0.0
        mpv_get_property(handle, "duration", MPV_FORMAT_DOUBLE, &length)
        let int = { (name: String) -> Int in
            var value: Int64 = 0
            return mpv_get_property(handle, name, MPV_FORMAT_INT64, &value) >= 0 ? Int(value) : 0
        }
        mpv = handle; renderer = context; duration = length
        width = int("current-tracks/video/demux-w"); height = int("current-tracks/video/demux-h")
    }

    deinit {
        mpv_render_context_free(renderer)
        mpv_terminate_destroy(mpv)
    }

    /// The nearest keyframe to `seconds`, at most `maxWidth` pixels wide.
    func frame(at seconds: Double, maxWidth: Int) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let w = min(maxWidth, width) & ~1
        let h = max(2, Int(Double(w) * displayRatio)) & ~1
        let stride = (w * 4 + 63) & ~63
        guard let pixels = aligned_alloc(64, stride * h) else { return nil }
        defer { free(pixels) }

        Self.command(mpv, "seek", String(seconds), "absolute+keyframes")
        var restarted = false, drawn = false
        var deadline = Date.now.addingTimeInterval(6)
        while Date.now < deadline {
            if mpv_wait_event(mpv, 0.005)?.pointee.event_id == MPV_EVENT_PLAYBACK_RESTART, !restarted {
                restarted = true
                // A frame drawn before this could be the old one, so allow a moment for the new one.
                deadline = .now.addingTimeInterval(drawn ? 0.15 : 3)
            }
            if mpv_render_context_update(renderer) & UInt64(MPV_RENDER_UPDATE_FRAME.rawValue) != 0 {
                drawn = draw(into: pixels, w, h, stride) || drawn
                if restarted { break }
            }
        }
        guard drawn else { return nil }
        let data = Data(bytes: pixels, count: stride * h)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: stride,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// A frame worth showing: skips past black openings and fades.
    func poster() -> CGImage? {
        var best: (image: CGImage, light: Double)?
        for point in [0.15, 0.3, 0.5] {
            guard let image = frame(at: duration * point, maxWidth: 1600) else { continue }
            let light = Self.brightness(image)
            if light > 0.12 { return image }
            if light > best?.light ?? -1 { best = (image, light) }
        }
        return best?.image
    }

    /// Height over width as shown, which differs from the stored size for anamorphic video.
    private var displayRatio: Double {
        var ratio = 0.0
        mpv_get_property(mpv, "video-params/aspect", MPV_FORMAT_DOUBLE, &ratio)
        return ratio > 0 ? 1 / ratio : Double(height) / Double(width)
    }

    private func draw(into pixels: UnsafeMutableRawPointer, _ w: Int, _ h: Int, _ stride: Int) -> Bool {
        var size = [Int32(w), Int32(h)], stride = stride, wait: Int32 = 0
        return size.withUnsafeMutableBytes { size in
            withUnsafeMutablePointer(to: &stride) { stride in
                withUnsafeMutablePointer(to: &wait) { wait in
                    "rgb0".withCString { format in
                        var params = [
                            mpv_render_param(type: MPV_RENDER_PARAM_SW_SIZE, data: size.baseAddress),
                            mpv_render_param(type: MPV_RENDER_PARAM_SW_FORMAT, data: UnsafeMutableRawPointer(mutating: format)),
                            mpv_render_param(type: MPV_RENDER_PARAM_SW_STRIDE, data: stride),
                            mpv_render_param(type: MPV_RENDER_PARAM_SW_POINTER, data: pixels),
                            mpv_render_param(type: MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, data: wait),
                            mpv_render_param(),
                        ]
                        return mpv_render_context_render(renderer, &params) >= 0
                    }
                }
            }
        }
    }

    private static func brightness(_ image: CGImage) -> Double {
        var pixels = [UInt8](repeating: 0, count: 32 * 18)
        let context = CGContext(data: &pixels, width: 32, height: 18, bitsPerComponent: 8, bytesPerRow: 32,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 18))
        return Double(pixels.reduce(0) { $0 + Int($1) }) / Double(pixels.count) / 255
    }

    private static func command(_ mpv: OpaquePointer, _ words: String...) {
        let copies = words.map { strdup($0) }
        defer { copies.forEach { free($0) } }
        var args = copies.map { UnsafePointer<CChar>($0) } + [nil]
        mpv_command(mpv, &args)
    }
}
