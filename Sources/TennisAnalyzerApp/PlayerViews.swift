import SwiftUI
import AVFoundation
import TennisKit

/// Owns the AVPlayer and publishes the playback time (for the overlay and the timeline).
@MainActor
@Observable
final class PlaybackModel {
    let player = AVPlayer()
    var time: Double = 0
    var duration: Double = 0
    var isPlaying = false
    var rate: Float = 1 { didSet { if isPlaying, player.currentItem != nil { player.rate = rate } } }
    /// What is drawn over the video.
    var layers: OverlayRenderer.Layers = [.body, .ball, .swing, .flight]
    /// A measurement shown on the body.
    var mark: BodyMark?
    /// When set, playback loops over this range (one stroke).
    var loopRange: ClosedRange<Double>?
    /// When set, playing skips everything outside these parts (the waiting between strokes).
    var parts: [ClosedRange<Double>]?
    var frameRate: Double = 30

    @ObservationIgnored private var observer: Any?
    @ObservationIgnored private var scrubbing = false
    @ObservationIgnored private var clock: Task<Void, Never>?

    /// - Parameter item: nil = the video is gone. Then the time runs by itself, for the body that is drawn without it.
    func load(_ item: AVPlayerItem?, duration: Double, frameRate: Double) {
        self.duration = duration
        self.frameRate = max(1, frameRate)
        player.replaceCurrentItem(with: item)
        player.actionAtItemEnd = .pause
        if let observer { player.removeTimeObserver(observer) }
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
    }

    func unload() {
        pause()
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
    }

    private func run() {
        isPlaying = true
        guard player.currentItem == nil else { player.rate = rate; return }
        clock?.cancel()
        clock = Task { [weak self] in
            var last = Date()
            while true {
                try? await Task.sleep(nanoseconds: 16_000_000)
                guard let self, !Task.isCancelled, self.isPlaying else { return }
                let now = Date()
                self.tick(self.time + now.timeIntervalSince(last) * Double(self.rate))
                last = now
            }
        }
    }

    private func tick(_ t: Double) {
        guard t.isFinite else { return }
        if !scrubbing { time = t }
        if player.currentItem != nil { isPlaying = player.rate != 0 }
        guard isPlaying else { return }
        if let loop = loopRange {
            if t >= loop.upperBound { seek(to: loop.lowerBound) }
        } else if let parts, !parts.contains(where: { $0.contains(t) }) {
            if let next = parts.first(where: { $0.lowerBound > t }) { seek(to: next.lowerBound) } else { pause() }
        } else if duration > 0, t >= duration - 0.02 {
            pause()
        }
    }

    func togglePlay() {
        if isPlaying { return pause() }
        if let loop = loopRange {
            if !loop.contains(time) || time > loop.upperBound - 0.05 { seek(to: loop.lowerBound) }
        } else if let parts, let last = parts.last, time >= last.upperBound - 0.05 {
            seek(to: parts[0].lowerBound)
        } else if duration > 0, time >= duration - 0.05 {
            seek(to: 0)
        }
        run()
    }

    /// Plays one part of the video over and over.
    func loop(_ range: ClosedRange<Double>, rate: Float) {
        loopRange = range
        self.rate = rate
        seek(to: range.lowerBound)
        run()
    }

    func pause() {
        player.pause()
        clock?.cancel()
        isPlaying = false
    }

    func seek(to t: Double) {
        let clamped = max(0, min(duration, t))
        time = clamped
        player.seek(to: .video(clamped), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func scrub(to t: Double, done: Bool) {
        scrubbing = !done
        seek(to: t)
    }

    func step(_ frames: Int) {
        pause()
        seek(to: time + Double(frames) / frameRate)
    }
}

extension CMTime {
    /// A moment in a video. A little later than asked for: a time that is rounded to just before a picture
    /// begins would show the one before it.
    static func video(_ seconds: Double) -> CMTime { CMTime(seconds: max(0, seconds) + 0.0003, preferredTimescale: 60_000) }
}

// MARK: - The video surface

#if os(macOS)
import AppKit

/// Only shows the picture. On a close-up the video is much larger than the part that can be seen, and its invisible rest lies
/// over everything around it: it must never take a click. Use it with `allowsHitTesting(false)`, too.
struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> PlayerNSView {
        let v = PlayerNSView()
        v.playerLayer.player = player
        return v
    }
    func updateNSView(_ v: PlayerNSView, context: Context) {
        if v.playerLayer.player !== player { v.playerLayer.player = player }
    }
}

final class PlayerNSView: NSView {
    let playerLayer = AVPlayerLayer()
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        playerLayer.videoGravity = .resizeAspect
        layer?.addSublayer(playerLayer)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }
}
#else
import UIKit

struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> PlayerUIView {
        let v = PlayerUIView()
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspect
        v.backgroundColor = .clear
        v.isUserInteractionEnabled = false
        return v
    }
    func updateUIView(_ v: PlayerUIView, context: Context) {
        if v.playerLayer.player !== player { v.playerLayer.player = player }
    }
}

final class PlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
#endif

/// Fits a picture of `size` into `bounds` (aspect fit, centred).
func aspectFitRect(_ size: CGSize, in bounds: CGRect) -> CGRect {
    guard size.width > 0, size.height > 0 else { return bounds }
    let s = min(bounds.width / size.width, bounds.height / size.height)
    let w = size.width * s, h = size.height * s
    return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
}

/// A measurement of a stroke that is shown on the body.
struct BodyMark: Equatable {
    var stroke: Int
    var key: MetricKey
}

extension AnalysisReport {
    /// What to draw of a mark at a moment of the video, and the value if it belongs to this very picture. Joints and angles follow
    /// the body through the stroke. Distances from one moment to another are true in one picture only, and nothing that belongs to a
    /// single picture is drawn while the video plays: it would flash by.
    func highlight(_ mark: BodyMark, at time: Double, isPlaying: Bool, speed: SpeedUnit) -> (highlight: BodyHighlight, text: String?)? {
        guard let stroke = strokes.first(where: { $0.id == mark.stroke }), range(of: stroke).contains(time), var h = highlight(mark.key, of: stroke, at: time) else { return nil }
        guard isPlaying else { return (h, h.isMeasured ? stroke.metric(mark.key)?.text(height: heightMeters, speed: speed) : nil) }
        guard mark.key.followsTheBody else { return nil }
        h.diagram = nil
        return (h, nil)
    }
}

/// The analysis of the current moment, drawn over the video. A view of its own: it is redrawn for every
/// frame, and what it depends on has to be read here, outside the drawing closure.
struct OverlayCanvas: View {
    let report: AnalysisReport
    let time: () -> Double
    let layers: OverlayRenderer.Layers
    /// The part of the picture that is shown; nil = all of it.
    var crop: CGRect?
    var mark: BodyMark?
    var isPlaying = false
    /// The picture is shown in a mirror.
    var isMirrored = false
    /// Room at the top and at the bottom where other things are written, points.
    var margin: CGFloat = 0
    @Environment(\.speedUnit) private var speed

    var body: some View {
        let t = time(), marked = mark.flatMap { report.highlight($0, at: t, isPlaying: isPlaying, speed: speed) }
        Canvas { ctx, size in
            let video = report.video.displaySize, part = crop ?? CGRect(origin: .zero, size: video)
            let rect = aspectFitRect(part.size, in: CGRect(origin: .zero, size: size)), k = rect.width / max(1, part.width)
            ctx.withCGContext { cg in
                cg.clip(to: rect)
                cg.translateBy(x: rect.minX, y: rect.minY)
                cg.scaleBy(x: k, y: k)
                cg.translateBy(x: -part.minX, y: -part.minY)
                let unit = max(1, min(video.width, video.height) / 540)
                // On a close-up lines are as thick as usual, not enlarged with the picture.
                let style = OverlayRenderer.MarkStyle(point: 1 / k, visible: part.insetBy(dx: 0, dy: min(margin / k, part.height / 4)), size: OverlayRenderer.MarkStyle.size(for: rect.size),
                                                      corners: [.topRight, .topLeft, .bottomRight, .bottomLeft], isMirrored: isMirrored)
                OverlayRenderer.draw(cg, report: report, time: t, videoSize: video, layers: layers, scale: crop == nil ? 1 : max(0.35, 0.9 / (k * unit)), speed: speed,
                                     mark: marked.map { ($0.highlight, $0.text, style) })
            }
        }
        .allowsHitTesting(false)
    }
}

/// The video with the analysis drawn on top, and what is happening right now.
struct AnnotatedPlayer: View {
    let report: AnalysisReport
    let playback: PlaybackModel
    let showsAnalysis: Bool
    /// Nil = the video was removed; what was measured is drawn without it.
    let videoURL: URL?
    @State private var poster: CGImage?

    var body: some View {
        ZStack {
            Color.black
            // Until the player has its first picture.
            if let poster { Image(decorative: poster, scale: 1).resizable().aspectRatio(contentMode: .fit) }
            PlayerSurface(player: playback.player).allowsHitTesting(false)
            if showsAnalysis {
                OverlayCanvas(report: report, time: { playback.time }, layers: playback.layers, mark: playback.mark, isPlaying: playback.isPlaying, margin: 46)
                PlayerStatus(report: report, playback: playback)
            }
            if videoURL == nil, playback.mark == nil {
                Text("Drawn from the measurements, the video was removed").font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.7)
                    .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).allowsHitTesting(false)
            }
        }
        .aspectRatio(report.video.displaySize.width / max(1, report.video.displaySize.height), contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { playback.togglePlay() }
        .task(id: videoURL) { if let videoURL { poster = await Stills.shared.image(videoURL, at: playback.time, longSide: 1280) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(showsAnalysis ? "The video with the analysis drawn on it" : "Video")
        .accessibilityAddTraits(.isButton)
    }
}

/// Stroke, phase and speeds at the current moment. A view of its own because it changes with every frame.
private struct PlayerStatus: View {
    let report: AnalysisReport
    let playback: PlaybackModel
    @Environment(\.speedUnit) private var unit

    var body: some View {
        let t = playback.time, flying = report.flight(at: t)
        if let stroke = report.stroke(at: t) ?? flying {
            VStack {
                HStack(alignment: .top, spacing: 8) {
                    HStack(spacing: 6) {
                        Circle().fill(Theme.color(for: stroke.type)).frame(width: 8, height: 8)
                        Text("\(stroke.type.displayName) \(report.number(of: stroke))").fontWeight(.semibold)
                        if let phase = stroke.phase(at: t) { Text(phase).foregroundStyle(.white.opacity(0.8)) }
                    }
                    .statusBox()
                    Spacer()
                    // From the hit on, what counts is the ball.
                    if let flying, flying.ballSpeed != nil {
                        ball(flying, isDown: (flying.shot?.flightTime).map { t >= flying.contactTime + $0 * max(1, report.settings.slowMotionFactor) } ?? false)
                    } else if stroke.peakHandSpeed > 0, let v = report.handSpeed(at: t), v > 1 {
                        Text("Hand \(unit.format(v))").monospacedDigit().statusBox()
                    }
                }
                Spacer()
            }
            .font(.callout)
            .foregroundStyle(.white)
            .padding(10)
            .allowsHitTesting(false)
        }
    }

    private func ball(_ s: StrokeResult, isDown: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if s.ballSpeedIsRough == true { Text("≈").font(.title3) }
                Text(unit.number(s.ballSpeed ?? 0)).font(.figure(34)).foregroundStyle(Theme.ball)
                Text(unit.symbol).font(.callout.weight(.medium))
            }
            if isDown, let text = s.landingText(unit) {
                HStack(spacing: 4) { LandingIcon(inside: s.landedIn); Text(text) }.font(.callout.weight(.semibold))
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 12).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.black.opacity(0.6)))
    }
}

/// Which measurement is marked on the video. Leads back to the moment it was made, or takes the mark away.
struct MarkChip: View {
    let report: AnalysisReport
    let playback: PlaybackModel
    @Environment(\.speedUnit) private var unit

    var body: some View {
        if let mark = playback.mark, let stroke = report.strokes.first(where: { $0.id == mark.stroke }), let metric = stroke.metric(mark.key), let time = report.sightTime(mark.key, of: stroke) {
            HStack(spacing: 2) {
                Button {
                    playback.pause()
                    playback.seek(to: time)
                } label: {
                    HStack(spacing: 7) {
                        Circle().fill(Theme.mark).frame(width: 9, height: 9)
                        Text(metric.name).lineLimit(1)
                        Text(metric.text(height: report.heightMeters, speed: unit)).fontWeight(.semibold).monospacedDigit().fixedSize()
                    }
                    .padding(.leading, 11).frame(height: 30).contentShape(Rectangle())
                }
                .help("Back to the moment in which this was measured")
                Button { playback.mark = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.8)).frame(width: 28, height: 30).contentShape(Rectangle())
                }
                .help("Take the mark off the video")
                .accessibilityLabel("Take the mark off the video")
            }
            .buttonStyle(.plain)
            .font(.callout)
            .foregroundStyle(.white)
            .background(Capsule(style: .circular).fill(.black.opacity(0.62)))
            .overlay(Capsule(style: .circular).strokeBorder(Theme.mark.opacity(0.8), lineWidth: 1))
            .padding(8)
        }
    }
}

private extension View {
    func statusBox() -> some View {
        lineLimit(1).padding(.horizontal, 10).padding(.vertical, 5).background(Capsule().fill(.black.opacity(0.55)))
    }
}

extension AnalysisReport {
    /// The how-manieth stroke of its kind it is.
    func number(of stroke: StrokeResult) -> Int { (strokes.filter { $0.type == stroke.type }.firstIndex { $0.id == stroke.id } ?? 0) + 1 }

    /// The hand's speed as the camera sees it, m/s.
    func handSpeed(at time: Double) -> Double? {
        let s = handSpeedSeries
        guard let first = s.first, let last = s.last, time >= first.t, time <= last.t, s.count > 1 else { return nil }
        var lo = 0, hi = s.count - 1
        while hi - lo > 1 { let mid = (lo + hi) / 2; if s[mid].t <= time { lo = mid } else { hi = mid } }
        let a = s[lo], b = s[hi], f = b.t > a.t ? (time - a.t) / (b.t - a.t) : 0
        return a.v + (b.v - a.v) * f
    }

    /// A stroke with a little before and after it.
    func range(of stroke: StrokeResult) -> ClosedRange<Double> {
        let from = max(0, stroke.startTime - 0.3)
        return from...max(from + 0.1, min(video.duration, stroke.endTime + 0.4))
    }
}

/// Transport controls: play, frame step, stroke jumps, speed, what is drawn.
struct PlayerControls: View {
    let report: AnalysisReport
    @Bindable var playback: PlaybackModel
    @Binding var selectedStroke: Int?
    @Binding var showsAnalysis: Bool
    let hasVideo: Bool

    var body: some View {
        // With little room the timeline has to do for going from stroke to stroke.
        ViewThatFits(in: .horizontal) {
            row(jumps: true, steps: true, compact: false)
            row(jumps: false, steps: true, compact: false)
            row(jumps: false, steps: true, compact: true)
            row(jumps: false, steps: false, compact: true)
        }
        .foregroundStyle(.primary)
        .onChange(of: selectedStroke) { _, _ in if playback.loopRange != nil { setLoop(true) } }
    }

    private func row(jumps: Bool, steps: Bool, compact: Bool) -> some View {
        HStack(spacing: 4) {
            if jumps && showsAnalysis { icon("backward.end.fill", "Previous stroke") { jumpStroke(-1) } }
            if steps {
                icon("chevron.left", "Previous picture") { playback.step(-1) }
                #if os(macOS)
                .keyboardShortcut(.leftArrow, modifiers: [])
                #endif
            }
            Button { playback.togglePlay() } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(Theme.ball))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Play or pause")
            .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
            #if os(macOS)
            .keyboardShortcut(.space, modifiers: [])
            #endif
            if steps {
                icon("chevron.right", "Next picture") { playback.step(1) }
                #if os(macOS)
                .keyboardShortcut(.rightArrow, modifiers: [])
                #endif
            }
            if jumps && showsAnalysis { icon("forward.end.fill", "Next stroke") { jumpStroke(1) } }
            PlayerClock(playback: playback).padding(.leading, 6)
            Spacer(minLength: 4)
            Menu {
                Picker("Speed", selection: $playback.rate) {
                    Text("⅛ speed").tag(Float(0.125))
                    Text("¼ speed").tag(Float(0.25))
                    Text("½ speed").tag(Float(0.5))
                    Text("Normal speed").tag(Float(1))
                }
                .pickerStyle(.inline)
            } label: {
                Text(rateLabel).font(.callout.weight(.semibold)).frame(minWidth: 26)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .padding(.horizontal, 6)
            .help("Playback speed")
            if showsAnalysis {
                if !compact {
                    toggle("repeat", "Repeat this stroke", isOn: playback.loopRange != nil) { setLoop(playback.loopRange == nil) }
                        .disabled(selectedStroke == nil)
                }
                Menu {
                    Toggle("Body", isOn: layer(.body))
                    Toggle("Ball", isOn: layer(.ball))
                    Toggle("Path of the hand", isOn: layer(.swing))
                    Toggle("Flight and landing of the ball", isOn: layer(.flight))
                    Divider()
                    if !steps {
                        Button("Previous picture") { playback.step(-1) }
                        Button("Next picture") { playback.step(1) }
                    }
                    if compact {
                        Toggle("Repeat this stroke", isOn: Binding(get: { playback.loopRange != nil }, set: setLoop))
                            .disabled(selectedStroke == nil)
                    }
                    Toggle("Skip the time between strokes", isOn: Binding(get: { playback.parts != nil }, set: { skip($0) }))
                        .disabled(report.strokes.isEmpty)
                } label: {
                    Image(systemName: "eye").font(.system(size: 15, weight: .medium)).frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("What is shown")
                .accessibilityLabel("What is shown")
            }
            if hasVideo {
                Toggle("Analysis", isOn: $showsAnalysis)
                    .toggleStyle(.switch).controlSize(.small).tint(Theme.accent)
                    .font(.callout.weight(.medium)).fixedSize()
                    .help("Show or hide the drawings, stroke markers and analysis panel")
                    .findable("analysis")
            }
        }
    }

    private func icon(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).frame(width: 30, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }

    private func toggle(_ symbol: String, _ name: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isOn ? AnyShapeStyle(.black) : AnyShapeStyle(.primary))
                .frame(width: 32, height: 28)
                .background(Capsule().fill(isOn ? AnyShapeStyle(Theme.ball) : AnyShapeStyle(.clear)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var rateLabel: String {
        switch playback.rate {
        case 0.125: return "⅛×"
        case 0.25: return "¼×"
        case 0.5: return "½×"
        default: return "1×"
        }
    }

    private func layer(_ l: OverlayRenderer.Layers) -> Binding<Bool> {
        Binding(get: { playback.layers.contains(l) }, set: { if $0 { playback.layers.insert(l) } else { playback.layers.remove(l) } })
    }

    private func skip(_ on: Bool) {
        playback.parts = on ? report.strokeParts(report.strokes, before: 0.5, after: 0.6) : nil
        if on { playback.loopRange = nil }
    }

    private func setLoop(_ on: Bool) {
        guard on, let id = selectedStroke, let s = report.strokes.first(where: { $0.id == id }) else {
            playback.loopRange = nil
            return
        }
        playback.loopRange = report.range(of: s)
    }

    private func jumpStroke(_ dir: Int) {
        let t = playback.time
        let target = dir > 0 ? report.strokes.first { $0.startTime - 0.3 > t + 0.05 } : report.strokes.last { $0.startTime - 0.3 < t - 0.35 }
        guard let s = target else { return }
        selectedStroke = s.id
        playback.pause()
        playback.seek(to: max(0, s.startTime - 0.3))
    }
}

private struct PlayerClock: View {
    let playback: PlaybackModel
    var body: some View {
        Text(Format.clock(playback.time)).monospacedDigit().font(.callout)
            .lineLimit(1).fixedSize()
            .accessibilityLabel("Time \(Format.clock(playback.time)) of \(Format.clock(playback.duration))")
    }
}

/// The whole video as a strip: strokes, their key moments, and the current moment. Drag to move through it.
struct StrokeTimeline: View {
    let report: AnalysisReport
    let playback: PlaybackModel
    @Binding var selectedStroke: Int?
    let showsAnalysis: Bool

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, d = max(0.1, report.video.duration)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.14)).frame(height: 6).frame(maxHeight: .infinity)
                ForEach(showsAnalysis ? report.strokes : []) { s in
                    let x0 = CGFloat(s.startTime / d) * w, x1 = CGFloat(s.endTime / d) * w, on = selectedStroke == s.id, width = max(7, x1 - x0 - 2)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Theme.color(for: s.type).opacity(on ? 1 : 0.55))
                        .overlay { if width >= 20 { Text(s.type.shortName).font(.system(size: 10, weight: .bold)).foregroundStyle(.white) } }
                        .overlay { if on { RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.white, lineWidth: 1.5) } }
                        .frame(width: width, height: on ? 26 : 20)
                        .position(x: (x0 + x1) / 2, y: geo.size.height / 2)
                        .help("\(s.type.displayName) at \(Format.clock(s.contactTime)), score \(Int(s.score.rounded()))")
                }
                TimelineHand(playback: playback, duration: d, width: w, height: geo.size.height)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                if v.translation.width.magnitude > 2 || v.translation.height.magnitude > 2 {
                    playback.pause()
                    playback.scrub(to: Double(max(0, min(w, v.location.x)) / w) * d, done: false)
                }
            }.onEnded { v in
                let t = Double(max(0, min(w, v.location.x)) / w) * d
                guard v.translation.width.magnitude <= 2, v.translation.height.magnitude <= 2 else { return playback.scrub(to: t, done: true) }
                playback.pause()
                // A stroke is chosen; elsewhere the video jumps to that place.
                if showsAnalysis, let s = report.strokes.first(where: { t >= $0.startTime - 0.1 && t <= $0.endTime + 0.1 }) {
                    selectedStroke = s.id
                    playback.scrub(to: max(0, s.startTime - 0.3), done: true)
                } else { playback.scrub(to: t, done: true) }
            })
        }
        .frame(height: 32)
        .accessibilityElement()
        .accessibilityLabel(showsAnalysis ? "Timeline with \(Format.count(report.strokes.count, "stroke"))" : "Video timeline")
        .accessibilityValue(Format.clock(playback.time))
        .accessibilityAdjustableAction { direction in playback.seek(to: playback.time + (direction == .increment ? 1 : -1)) }
    }
}

private struct TimelineHand: View {
    let playback: PlaybackModel
    let duration: Double, width: CGFloat, height: CGFloat
    var body: some View {
        Capsule().fill(.white)
            .shadow(color: .black.opacity(0.5), radius: 1)
            .frame(width: 3, height: height)
            .position(x: (CGFloat(playback.time / duration) * width).clamped(to: 1.5...max(1.5, width - 1.5)), y: height / 2)
            .allowsHitTesting(false)
    }
}
