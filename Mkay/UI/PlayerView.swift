import SwiftUI

struct PlayerView: View {
    @Environment(AppModel.self) private var app
    @State private var awake = true
    private enum Area { case top, middle, bottom }
    @State private var hovered: Set<Area> = []
    /// Hides the title while the scrubber shows a frame in the same place.
    @State private var scrubbing = false
    @State private var preview = ScrubPreview()

    private var player: Player { app.player }
    private var visible: Bool { awake || app.scrub != nil || !hovered.isEmpty || scrubbing || player.paused || player.ended || player.error != nil }

    var body: some View {
        ZStack {
            VideoSurface(view: player.view)
            // Hides the last picture of the previous video.
            if player.loading || player.error != nil { Color.black.allowsHitTesting(false) }
            Color.black.opacity(app.brightness.shade).allowsHitTesting(false)
            // Hidden controls are removed, not just faded: glass costs as much to draw when invisible.
            if visible {
                LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.2),
                                       .init(color: .clear, location: 0.55), .init(color: .black.opacity(0.6), location: 1)], startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false).transition(.opacity)
            }
            if let error = player.error { failure(error) }
            else if player.loading { ProgressView().controlSize(.large) }
            else if visible, app.scrub == nil { Transport().onHover { hover(.middle, $0) }.transition(.opacity) }
            Gauge(kind: .brightness, level: app.brightness.level, symbol: "sun.max.fill").frame(maxWidth: .infinity, alignment: .leading)
            Gauge(kind: .volume, level: player.muted ? 0 : player.volume / 100, symbol: player.muted || player.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .overlay(alignment: .top) {
            if visible { HStack {
                Button("Back to library", systemImage: "xmark") { app.closePlayer() }.buttonStyle(GlassCircle(size: 36))
                Spacer()
                if player.error == nil { BrightnessControl(); VolumeControl() }
            }
            .padding(.leading, app.fullScreen ? 20 : 84).padding(.trailing, 20).padding(.top, 14)
            .onHover { hover(.top, $0) }.transition(.opacity) }
        }
        .overlay(alignment: .bottom) {
            if visible, player.error == nil {
                VStack(spacing: 12) {
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 3) {
                            let video = app.library[app.current]
                            if let quality = video?.quality { Text(quality).font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.8)) }
                            Text(video?.title ?? "").font(.system(size: 30, weight: .bold)).tracking(-0.4).lineLimit(1)
                        }
                        .shadow(color: .black.opacity(0.4), radius: 8).allowsHitTesting(false)
                        .opacity(scrubbing ? 0 : 1).animation(.easeOut(duration: 0.15), value: scrubbing)
                        Spacer(minLength: 24)
                        TrackButtons().opacity(app.scrub == nil ? 1 : 0).animation(.easeOut(duration: 0.15), value: app.scrub == nil)
                    }
                    Scrubber(active: $scrubbing, preview: preview)
                }
                .padding(.horizontal, 32).padding(.bottom, 18)
                .onHover { hover(.bottom, $0) }.transition(.opacity)
            }
        }
        .foregroundStyle(.white)
        .animation(.easeInOut(duration: 0.25), value: visible)
        .onContinuousHover { phase in if case .active = phase { app.touch() } }
        .task(id: app.activity) {
            awake = true
            try? await Task.sleep(for: .seconds(2.6))
            if !Task.isCancelled { awake = false }
        }
        .onChange(of: visible, initial: true) {
            player.liftSubtitles(visible)
            setTrafficLights(visible)
            if !visible { hovered = []; NSCursor.setHiddenUntilMouseMoves(true) }
        }
        .background(PositionSaver())
        .animation(.easeOut(duration: 0.15), value: app.scrub == nil)
        .onChange(of: app.current, initial: true) { preview.open(app.library[app.current]?.url) }
        .onAppear { app.brightness.refresh(for: app.window?.screen) }
        .onChange(of: visible) { if visible { app.brightness.refresh(for: app.window?.screen) } }
        .onDisappear { setTrafficLights(true); preview.open(nil) }
    }

    private func hover(_ area: Area, _ inside: Bool) {
        if inside { hovered.insert(area) } else { hovered.remove(area) }
    }

    private func setTrafficLights(_ shown: Bool) {
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            app.window?.standardWindowButton(button)?.animator().alphaValue = shown ? 1 : 0
        }
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: 10) {
            Text("This Video Can't Be Played").font(.system(size: 26, weight: .bold))
            Text(message).font(.system(size: 15)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
            Button("Back to Library") { app.closePlayer() }.buttonStyle(PlayButtonStyle()).padding(.top, 10)
        }
    }
}

/// Saves the place every few seconds. Kept apart so the clock doesn't redraw the whole player.
private struct PositionSaver: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        Color.clear.onChange(of: Int(app.player.time / 5)) { app.savePosition() }
    }
}

private struct Transport: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let player = app.player, stopped = player.paused || player.ended
        GlassEffectContainer {
            HStack(spacing: 34) {
                Button("Back 10 seconds", systemImage: "gobackward.10") { player.skip(-10) }.buttonStyle(GlassCircle(size: 56))
                Button(stopped ? "Play" : "Pause", systemImage: stopped ? "play.fill" : "pause.fill") { player.togglePause() }
                    .buttonStyle(GlassCircle(size: 78)).contentTransition(.symbolEffect(.replace))
                Button("Forward 10 seconds", systemImage: "goforward.10") { player.skip(10) }.buttonStyle(GlassCircle(size: 56))
            }
        }
    }
}

private struct VolumeControl: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        @Bindable var player = app.player
        let silent = player.muted || player.volume == 0
        HStack(spacing: 8) {
            Slider(value: $player.volume, in: 0...100) { editing in if editing { player.muted = false } }
                .controlSize(.small).tint(.white).frame(width: 100).accessibilityLabel("Volume")
            Button { player.muted.toggle() } label: {
                Image(systemName: silent ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 14)).frame(width: 24, height: 36).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel(player.muted ? "Unmute" : "Mute")
        }
        .padding(.leading, 16).padding(.trailing, 10).frame(height: 36)
        .glassEffect(.regular, in: .capsule)
    }
}

private struct BrightnessControl: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        HStack(spacing: 8) {
            Slider(value: .init(get: { app.brightness.level }, set: { app.brightness.set($0) }), in: 0.05...1)
                .controlSize(.small).tint(.white).frame(width: 100).accessibilityLabel("Brightness")
            Image(systemName: "sun.max.fill").font(.system(size: 14)).frame(width: 24)
        }
        .padding(.leading, 16).padding(.trailing, 10).frame(height: 36)
        .glassEffect(.regular, in: .capsule)
    }
}

/// The tall glass level bar shown while swiping up or down.
private struct Gauge: View {
    @Environment(AppModel.self) private var app
    let kind: Swipe.Kind
    let level: Double
    let symbol: String

    var body: some View {
        let on = app.gauge == kind
        ZStack { if on { bar.transition(.opacity.combined(with: .scale(scale: 0.85))) } }
            .animation(.spring(duration: 0.3), value: on)
            .allowsHitTesting(false)
    }

    private var bar: some View {
        ZStack(alignment: .bottom) {
            Color.white.opacity(0.08)
            Rectangle().fill(.white.opacity(0.9)).frame(height: 190 * level)
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).frame(height: 24)
                .foregroundStyle(level > 0.2 ? .black.opacity(0.65) : .white).padding(.bottom, 16)
        }
        .frame(width: 58, height: 190).clipShape(.rect(cornerRadius: 29))
        .glassEffect(.regular, in: .rect(cornerRadius: 29))
        .padding(.horizontal, 32)
    }
}

/// The playhead: a small white pill that swells into a clear glass bubble when held,
/// and stretches a little in the direction it is moving.
private struct Bubble: View {
    let held: Bool
    let near: Bool
    let position: CGFloat
    @State private var stretch: CGFloat = 0

    var body: some View {
        let width: CGFloat = held ? 48 + stretch : near ? 24 : 18
        let height: CGFloat = held ? 32 - stretch * 0.25 : near ? 16 : 12
        Capsule().fill(.white.opacity(held ? 0.12 : 1))
            .frame(width: width, height: height)
            .glassEffect(held ? .clear : .identity, in: .capsule)
            .overlay {
                Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.25), .white.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2)
                    .opacity(held ? 1 : 0)
            }
            .shadow(color: .black.opacity(held ? 0.35 : 0.25), radius: held ? 10 : 3, y: held ? 4 : 1)
            .animation(.spring(duration: 0.35, bounce: 0.45), value: held)
            .animation(.spring(duration: 0.25), value: near)
            .animation(.spring(duration: 0.3, bounce: 0.4), value: stretch)
            .onChange(of: position) { old, new in if held { stretch = min(18, abs(new - old) * 1.5) } }
            .task(id: position) {
                // Settle back once the movement stops.
                try? await Task.sleep(for: .milliseconds(90))
                if !Task.isCancelled { stretch = 0 }
            }
    }
}

private struct TrackButtons: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let player = app.player
        let subtitles = player.tracks.filter { !$0.isAudio }, audio = player.tracks.filter(\.isAudio)
        HStack(spacing: 12) {
            menu("Subtitles", "captions.bubble", disabled: subtitles.isEmpty) {
                Picker("Subtitles", selection: .init(get: { player.subtitleID ?? 0 }, set: { player.selectSubtitle($0 == 0 ? nil : $0) })) {
                    Text("Off").tag(0)
                    ForEach(subtitles) { Text($0.label).tag($0.id) }
                }
            }
            menu("Audio", "waveform", disabled: audio.isEmpty) {
                Picker("Audio", selection: .init(get: { player.audioID ?? 0 }, set: { player.selectAudio($0) })) {
                    ForEach(audio) { Text($0.label).tag($0.id) }
                }
            }
            Button(player.fills ? "Fit to screen" : "Zoom to fill", systemImage: player.fills ? "rectangle.arrowtriangle.2.inward" : "rectangle.arrowtriangle.2.outward") { player.fills.toggle() }
                .buttonStyle(GlassCircle(size: 40)).help(player.fills ? "Fit: show the whole picture (Z)" : "Zoom: fill the window (Z)")
            Button("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") { app.toggleFullScreen() }.buttonStyle(GlassCircle(size: 40))
        }
    }

    private func menu(_ name: String, _ symbol: String, disabled: Bool, @ViewBuilder content: () -> some View) -> some View {
        Menu { content().pickerStyle(.inline) } label: { Label(name, systemImage: symbol) }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(GlassCircle(size: 40)).fixedSize()
            .opacity(disabled ? 0.4 : 1).disabled(disabled).help(name)
    }
}

private struct Scrubber: View {
    @Environment(AppModel.self) private var app
    @Binding var active: Bool
    let preview: ScrubPreview
    @State private var hover: Double?

    var body: some View {
        let player = app.player
        let shown = app.scrub.map { $0 * player.duration } ?? player.time
        let pointed = app.scrub ?? hover
        GeometryReader { area in
            let width = area.size.width
            let x = player.duration > 0 ? width * min(1, shown / player.duration) : 0
            let thick: CGFloat = active ? 11 : 7
            VStack(alignment: .leading, spacing: 3) {
                ZStack(alignment: .leading) {
                    Rectangle().fill(.ultraThinMaterial)
                    Rectangle().fill(.white.opacity(0.22))
                    Rectangle().fill(.white.opacity(0.92)).frame(width: x)
                }
                .frame(height: thick).clipShape(.capsule).frame(height: 18)
                .overlay(alignment: .leading) {
                    Bubble(held: app.scrub != nil, near: active, position: x).frame(width: 0).offset(x: min(max(9, x), width - 9))
                }
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let point = min(1, max(0, drag.location.x / width))
                        hover = point; app.scrub(to: point)
                    }
                    .onEnded { drag in
                        app.endScrub()
                        if !(0...18).contains(drag.location.y) || !(0...width).contains(drag.location.x) { hover = nil; active = false }
                    })
                .onContinuousHover { phase in
                    if case .active(let spot) = phase {
                        let point = min(1, max(0, spot.x / width))
                        hover = point; active = true; preview.request(point * player.duration)
                    } else if app.scrub == nil { hover = nil; active = false }
                }
                .overlay(alignment: .topLeading) {
                    if let pointed, player.duration > 0 {
                        VStack(spacing: 6) {
                            if let image = preview.image {
                                Image(decorative: image, scale: 2).resizable().scaledToFit().frame(width: 200).clipShape(.rect(cornerRadius: 10))
                                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.35)) }
                                    .shadow(color: .black.opacity(0.5), radius: 14, y: 6)
                            }
                            Text(Video.clock(pointed * player.duration)).font(.system(size: 13, weight: .semibold).monospacedDigit()).shadow(radius: 4)
                        }
                        .fixedSize().frame(width: 0, height: 0, alignment: .bottom)
                        .offset(x: min(max(100, width * pointed), width - 100), y: app.scrub == nil ? -4 : -12)
                        .allowsHitTesting(false)
                    }
                }
                ZStack(alignment: .topLeading) {
                    // Stays under the playhead, without running into the time left.
                    Text(Video.clock(shown)).frame(width: 80).offset(x: min(max(-40 + 18, x - 40), width - 150))
                        .opacity(app.scrub == nil ? 1 : 0)
                    Text("-" + Video.clock(player.duration - shown)).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .font(.system(size: 13, weight: .medium).monospacedDigit()).shadow(color: .black.opacity(0.4), radius: 4)
            }
            .animation(.easeOut(duration: 0.15), value: active)
        }
        .frame(height: 40)
        .onChange(of: app.scrub, initial: true) { _, point in
            // Also covers dragging on the video itself.
            if let point { active = true; preview.request(point * player.duration) } else if hover == nil { active = false }
        }
        .accessibilityElement()
        .accessibilityLabel("Position").accessibilityValue(Video.clock(shown))
        .accessibilityAdjustableAction { player.skip($0 == .increment ? 10 : -10) }
        .onDisappear { active = false }
    }
}

/// Small frames for the scrubber. Only the latest request matters, so older ones are skipped.
@MainActor @Observable
private final class ScrubPreview {
    private(set) var image: CGImage?
    @ObservationIgnored private var url: URL?
    @ObservationIgnored private var wanted: Double?
    @ObservationIgnored private var busy = false
    @ObservationIgnored private let worker = Worker()

    private final class Worker: @unchecked Sendable {
        let queue = DispatchQueue(label: "mkay.preview", qos: .userInitiated)
        var url: URL?
        var grabber: FrameGrabber?   // only touched on `queue`
    }

    func open(_ url: URL?) {
        self.url = url; image = nil; wanted = nil
        worker.queue.async { [worker] in worker.grabber = nil; worker.url = nil }
    }

    func request(_ seconds: Double) {
        guard url != nil else { return }
        wanted = seconds
        next()
    }

    private func next() {
        guard !busy, let seconds = wanted, let url else { return }
        busy = true; wanted = nil
        worker.queue.async { [worker] in
            if worker.url != url { worker.url = url; worker.grabber = FrameGrabber(url: url) }
            let frame = worker.grabber?.frame(at: seconds, maxWidth: 352)
            DispatchQueue.main.async {
                self.busy = false
                if url == self.url, let frame { self.image = frame }
                self.next()
            }
        }
    }
}
