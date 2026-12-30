import Foundation
import CoreGraphics
import CoreText
import AVFoundation
import CoreVideo

/// Draws the analysis overlay (skeleton, ball trail, stroke label) into any CGContext whose
/// user space is the video's display coordinate system (pixels, y down).
public enum OverlayRenderer {

    public static let leftColor = CGColor(red: 0.30, green: 0.68, blue: 1.00, alpha: 1)
    public static let rightColor = CGColor(red: 1.00, green: 0.58, blue: 0.20, alpha: 1)
    public static let centerColor = CGColor(red: 0.95, green: 0.95, blue: 0.95, alpha: 1)
    public static let ballColor = CGColor(red: 0.85, green: 1.00, blue: 0.20, alpha: 1)

    public static func color(for a: Joint, _ b: Joint) -> CGColor {
        if a.isLeft && (b.isLeft || b.mirrored == b) || b.isLeft && a.mirrored == a { return leftColor }
        if a.isRight && (b.isRight || b.mirrored == b) || b.isRight && a.mirrored == a { return rightColor }
        return centerColor
    }

    /// - Parameter unit: line-width unit in pixels (scale with the video size).
    public static func drawSkeleton(_ ctx: CGContext, skeleton: Skeleton, unit: CGFloat, dominant: Side?) {
        ctx.saveGState()
        ctx.setLineCap(.round)
        for (a, b) in Joint.bones {
            guard let pa = skeleton[a], let pb = skeleton[b] else { continue }
            let hitting = dominant.map { [Joint.shoulder($0), .elbow($0), .wrist($0)].contains(a) && [Joint.elbow($0), .wrist($0)].contains(b) } ?? false
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.55))
            ctx.setLineWidth(unit * (hitting ? 4.2 : 3.2))
            ctx.beginPath(); ctx.move(to: pa.cgPoint); ctx.addLine(to: pb.cgPoint); ctx.strokePath()
            ctx.setStrokeColor(color(for: a, b))
            ctx.setLineWidth(unit * (hitting ? 3.0 : 2.0))
            ctx.beginPath(); ctx.move(to: pa.cgPoint); ctx.addLine(to: pb.cgPoint); ctx.strokePath()
        }
        for j in Joint.allCases {
            guard let p = skeleton[j] else { continue }
            let r = unit * ((j == .leftWrist || j == .rightWrist) ? 4.0 : 2.6)
            ctx.setFillColor(j.isLeft ? leftColor : (j.isRight ? rightColor : centerColor))
            ctx.fillEllipse(in: CGRect(x: p.x - Double(r), y: p.y - Double(r), width: Double(2 * r), height: Double(2 * r)))
        }
        ctx.restoreGState()
    }

    /// - Parameter isSeen: whether the last position is where the ball is now. Otherwise only its way there is drawn.
    public static func drawBallTrail(_ ctx: CGContext, trail: [Vec2], isSeen: Bool = true, unit: CGFloat) {
        guard !trail.isEmpty else { return }
        ctx.saveGState()
        for (i, p) in trail.enumerated() {
            let alpha = CGFloat(i + 1) / CGFloat(trail.count)
            let r = unit * (isSeen && i == trail.count - 1 ? 6 : 3.5)
            ctx.setFillColor(ballColor.copy(alpha: 0.35 + 0.65 * alpha) ?? ballColor)
            ctx.fillEllipse(in: CGRect(x: p.x - Double(r), y: p.y - Double(r), width: Double(2 * r), height: Double(2 * r)))
        }
        if isSeen, let last = trail.last {
            let r = unit * 9
            ctx.setStrokeColor(ballColor); ctx.setLineWidth(unit * 1.5)
            ctx.strokeEllipse(in: CGRect(x: last.x - Double(r), y: last.y - Double(r), width: Double(2 * r), height: Double(2 * r)))
        }
        ctx.restoreGState()
    }

    /// Draws a text label with a dark rounded background (context must be y-down).
    /// - Parameter edges: what can be seen of the picture. There the label moves away from an edge that would cut it, and gets smaller
    ///   if it is too long.
    public static func drawLabel(_ ctx: CGContext, text: String, at place: CGPoint, fontSize wanted: CGFloat, inside edges: CGRect? = nil) {
        func set(_ size: CGFloat) -> (line: CTLine, width: CGFloat) {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
            ]))
            return (line, CTLineGetImageBounds(line, ctx).width)
        }
        var fontSize = wanted, (line, width) = set(wanted)
        // With the dark ground around it, and as much space again to the edges.
        if let edges, width + 1.6 * wanted > edges.width {
            fontSize = wanted * max(0.3, edges.width / (width + 1.6 * wanted))
            (line, width) = set(fontSize)
        }
        let pad = fontSize * 0.4
        var p = place, box = CGRect(x: p.x - pad, y: p.y - fontSize - pad * 0.6, width: width + 2 * pad, height: fontSize + 1.4 * pad)
        if let room = edges?.insetBy(dx: pad, dy: pad), !room.isNull {
            let x = max(room.minX, min(box.minX, room.maxX - box.width)), y = max(room.minY, min(box.minY, room.maxY - box.height))
            p = CGPoint(x: p.x + x - box.minX, y: p.y + y - box.minY)
            box.origin = CGPoint(x: x, y: y)
        }
        ctx.saveGState()
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.6))
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: pad, cornerHeight: pad, transform: nil))
        ctx.fillPath()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: p.x, y: p.y)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    /// What to draw over the picture.
    public struct Layers: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        /// The body as a stick figure.
        public static let body = Layers(rawValue: 1)
        public static let ball = Layers(rawValue: 2)
        /// The way of the hitting hand through the swing.
        public static let swing = Layers(rawValue: 4)
        /// What stroke it is, its score and the ball's speed, next to the player.
        public static let label = Layers(rawValue: 8)
        /// The ball's way over the net, and where it came down.
        public static let flight = Layers(rawValue: 16)
        public static let all: Layers = [.body, .ball, .swing, .label, .flight]
    }

    /// The ball's way after the hit as far as it has got, and once it is down, a mark where that was: a tick if it was in,
    /// a cross if it was out.
    static func drawFlight(_ ctx: CGContext, stroke: StrokeResult, shot: ShotDetail, path: [Vec2], at time: Double, slowMotion: Double, unit: CGFloat) {
        let gone = time - stroke.contactTime, way = zip(path, shot.pathTimes).filter { $0.1 <= gone }.map(\.0)
        guard gone >= 0, way.count >= 2 else { return }
        let end = (shot.flightTime ?? 0) * slowMotion, isDown = gone >= end
        // It fades out a little after the bounce.
        let fade = CGFloat((1 - (gone - end - 0.5 * slowMotion) / (0.3 * slowMotion)).clamped(to: 0...1))
        guard fade > 0 else { return }
        ctx.saveGState()
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        for (color, width) in [(CGColor(gray: 0, alpha: 0.4 * fade), CGFloat(4)), (ballColor.copy(alpha: 0.9 * fade) ?? ballColor, CGFloat(2.2))] {
            ctx.setStrokeColor(color); ctx.setLineWidth(unit * width)
            ctx.beginPath(); ctx.addLines(between: way.map(\.cgPoint)); ctx.strokePath()
        }
        if isDown, let last = path.last {
            let inside = stroke.landedIn, r = unit * 8
            let color = inside == true ? CGColor(red: 0.16, green: 0.66, blue: 0.38, alpha: fade) : inside == false ? CGColor(red: 0.85, green: 0.27, blue: 0.18, alpha: fade) : CGColor(gray: 0.35, alpha: fade)
            let c = CGPoint(x: last.x, y: last.y - Double(r) * 1.9)
            // A pin that stands on the spot.
            ctx.setFillColor(CGColor(gray: 1, alpha: fade))
            ctx.beginPath(); ctx.move(to: last.cgPoint); ctx.addLine(to: CGPoint(x: c.x - r * 0.6, y: c.y)); ctx.addLine(to: CGPoint(x: c.x + r * 0.6, y: c.y)); ctx.closePath(); ctx.fillPath()
            ctx.fillEllipse(in: CGRect(x: c.x - r * 1.2, y: c.y - r * 1.2, width: 2.4 * r, height: 2.4 * r))
            ctx.setFillColor(color)
            ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            ctx.setStrokeColor(CGColor(gray: 1, alpha: fade)); ctx.setLineWidth(unit * 1.8)
            func mark(_ points: [(CGFloat, CGFloat)]) { ctx.beginPath(); ctx.addLines(between: points.map { CGPoint(x: c.x + $0.0 * r, y: c.y + $0.1 * r) }); ctx.strokePath() }
            switch inside {
            case true?: mark([(-0.42, 0.05), (-0.1, 0.36), (0.46, -0.34)])
            case false?: mark([(-0.35, -0.35), (0.35, 0.35)]); mark([(-0.35, 0.35), (0.35, -0.35)])
            case nil: mark([(-0.35, 0), (0.35, 0)])
            }
        }
        ctx.restoreGState()
    }

    /// The hitting hand's way through the swing: thin where it is slow, broad and bright where it is fast.
    public static func drawSwingPath(_ ctx: CGContext, path: [(point: Vec2, speed: Double)], unit: CGFloat) {
        guard path.count >= 2 else { return }
        ctx.saveGState()
        ctx.setLineCap(.round)
        for (a, b) in zip(path, path.dropFirst()) {
            let s = CGFloat(0.5 * (a.speed + b.speed))
            for (color, extra) in [(CGColor(gray: 0, alpha: 0.35), CGFloat(1.4)), (ballColor.copy(alpha: 0.35 + 0.6 * s) ?? ballColor, CGFloat(0))] {
                ctx.setStrokeColor(color)
                ctx.setLineWidth(unit * (1.2 + 4.3 * s + extra))
                ctx.beginPath(); ctx.move(to: a.point.cgPoint); ctx.addLine(to: b.point.cgPoint); ctx.strokePath()
            }
        }
        ctx.restoreGState()
    }

    /// Everything about one moment of the video.
    /// - Parameters:
    ///   - scale: how much larger than usual to draw, for pictures that show only a part of the frame.
    ///   - speed: the unit the ball's speed is written in.
    ///   - mark: a measurement to show on the body, and how: everything else then steps back.
    public static func draw(_ ctx: CGContext, report: AnalysisReport, time: Double, videoSize: CGSize, layers: Layers = .all, scale: CGFloat = 1,
                            speed: SpeedUnit = .kmh, mark: (highlight: BodyHighlight, text: String?, style: MarkStyle)? = nil) {
        if let mark {
            ctx.saveGState()
            ctx.setAlpha(0.42)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            draw(ctx, report: report, time: time, videoSize: videoSize, layers: layers.intersection([.body, .ball]), scale: scale, speed: speed)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
            drawHighlight(ctx, mark.highlight, text: mark.text, style: mark.style)
            return
        }
        let unit = CGFloat(max(1, min(videoSize.width, videoSize.height) / 540)) * scale
        let stroke = report.stroke(at: time)
        let flying = report.flight(at: time)
        if layers.contains(.flight), let flying, let shot = flying.shot {
            drawFlight(ctx, stroke: flying, shot: shot, path: report.path(of: shot, at: time), at: time, slowMotion: max(1, report.settings.slowMotionFactor), unit: unit)
        }
        if layers.contains(.swing), let stroke {
            drawSwingPath(ctx, path: report.swingPath(of: stroke, until: time), unit: unit)
        }
        if let f = report.timelineFrame(at: time), abs(f.t - time) < 0.1, let sk = f.skeleton {
            if layers.contains(.body) { drawSkeleton(ctx, skeleton: sk, unit: unit, dominant: report.handedness) }
            if layers.contains(.label), let s = stroke ?? flying, let box = sk.boundingBox {
                var text = "\(s.type.displayName)  \(Int(s.score.rounded()))/100"
                if s.id == flying?.id, let ball = s.ballSpeedText(speed) { text += "  \(ball)" }
                let picture = CGRect(origin: .zero, size: videoSize), seen = ctx.boundingBoxOfClipPath.intersection(picture)
                drawLabel(ctx, text: text, at: CGPoint(x: box.minX, y: max(30 * unit, box.minY - 14 * unit)), fontSize: 18 * unit, inside: seen.isEmpty ? picture : seen)
            }
        }
        if layers.contains(.ball) { drawBallTrail(ctx, trail: report.ballTrail(at: time), isSeen: report.isBallSeen(at: time), unit: unit) }
    }
}

/// Writes a copy of the video with the selected overlays burned in.
public enum OverlayVideoExporter {

    /// The app draws the same board as the player, once per change of score.
    /// Keep only the current image, even on a long, high-resolution match.
    public struct Scoreboard: Sendable {
        let match: MatchTimeline
        let render: @MainActor @Sendable (MatchCard, MatchScore, CGSize) -> CGImage?

        public init(match: MatchTimeline, render: @escaping @MainActor @Sendable (MatchCard, MatchScore, CGSize) -> CGImage?) {
            self.match = match
            self.render = render
        }
    }

    /// The sound of a video, decoded and written again (AAC), so that any kind of recording works.
    private final class SoundTrack {
        let input: AVAssetWriterInput
        private let reader: AVAssetReader
        private let output: AVAssetReaderTrackOutput
        private var next: CMSampleBuffer?
        private(set) var isFinished = false

        init?(url: URL) async {
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
                  let format = try? await track.load(.formatDescriptions).first,
                  let layout = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
                  let reader = try? AVAssetReader(asset: asset) else { return nil }
            let channels = min(2, max(1, Int(layout.mChannelsPerFrame)))
            let rate = layout.mSampleRate >= 8000 ? min(48_000, layout.mSampleRate) : 44_100
            output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: channels, AVSampleRateKey: rate,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
            ])
            input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: channels, AVSampleRateKey: rate,
            ])
            input.expectsMediaDataInRealTime = false
            self.reader = reader
            guard reader.canAdd(output) else { return nil }
            reader.add(output)
            guard reader.startReading() else { return nil }
            next = output.copyNextSampleBuffer()
        }

        /// Hands sound to the writer, as much as it takes right now. Returns whether that got it any further.
        @discardableResult
        func write() -> Bool {
            var wrote = false
            while let sample = next, input.isReadyForMoreMediaData {
                next = input.append(sample) ? output.copyNextSampleBuffer() : nil
                wrote = true
            }
            // Say so at once when there is no more: the writer holds back the picture while it expects sound.
            if next == nil, !isFinished { isFinished = true; input.markAsFinished(); wrote = true }
            return wrote
        }
    }

    /// What the written video contains.
    public struct Options: Sendable {
        /// The parts to keep, one after the other; empty = the whole video.
        public var parts: [ClosedRange<Double>] = []
        /// How many times slower the result plays.
        public var slowdown: Double = 1
        /// The part of the picture to keep, display pixels; nil = all of it.
        public var crop: CGRect? = nil
        public var layers: OverlayRenderer.Layers = .all
        /// The unit the ball's speed is written in.
        public var speedUnit: SpeedUnit = .kmh
        fileprivate var play: (cut: PlayCut?, scoreboard: Scoreboard?)?
        public init() {}

        /// Pass nil for an already edited movie. Its frames, audio and report
        /// already include the reviewed trims and transitions.
        public static func playOnly(cut: PlayCut? = nil, scoreboard: Scoreboard? = nil,
                                    layers: OverlayRenderer.Layers = []) -> Options {
            var o = Options()
            o.layers = layers
            o.play = (cut, scoreboard)
            return o
        }

        /// One stroke in slow motion, close up. The slower it plays, the more pictures a second it takes: at least
        /// half speed, and as slow as leaves about 30 pictures a second.
        public static func clip(of stroke: StrokeResult, in report: AnalysisReport) -> Options {
            var o = Options()
            o.parts = [max(0, stroke.startTime - 0.25)...min(report.video.duration, stroke.endTime + 0.35)]
            o.slowdown = max(1, (report.video.frameRate / 30).rounded(.down).clamped(to: 2...8) / max(1, report.settings.slowMotionFactor))
            o.crop = report.closeUp(of: stroke, aspect: stroke.type.isOverhead ? 9.0 / 16 : 4.0 / 5)
            return o
        }

        /// All strokes one after the other, without the waiting in between.
        public static func strokesOnly(_ strokes: [StrokeResult], in report: AnalysisReport) -> Options {
            var o = Options()
            o.parts = report.strokeParts(strokes, before: 0.7, after: 0.9)
            return o
        }
    }

    public static func export(videoURL: URL, report: AnalysisReport, to outURL: URL, options: Options = Options(),
                              progress: ((Double) -> Void)? = nil) async throws {
        guard videoURL.resolvingSymlinksInPath().standardizedFileURL != outURL.resolvingSymlinksInPath().standardizedFileURL else {
            throw TennisKitError.cannotWrite("that would replace the original video")
        }
        if let play = options.play {
            guard options.parts.isEmpty, options.crop == nil, options.slowdown == 1 else {
                throw TennisKitError.cannotWrite("Play only requires the full frame at normal speed.")
            }
            try Task.checkCancellation()
            if options.layers.isEmpty && play.scoreboard == nil {
                if let cut = play.cut {
                    try await cut.export(from: videoURL, to: outURL, progress: progress)
                } else {
                    try FileManager.default.copyItem(at: videoURL, to: outURL)
                }
                try Task.checkCancellation()
                progress?(1)
                return
            }
            if let cut = play.cut {
                // Join first so the score stays sharp through each dissolve.
                let joined = outURL.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mov")
                defer { try? FileManager.default.removeItem(at: joined) }
                try await cut.export(from: videoURL, to: joined) { progress?($0 * 0.4) }
                try Task.checkCancellation()
                return try await write(videoURL: joined, report: report, to: outURL, options: options) { progress?(0.4 + 0.6 * $0) }
            }
        }
        try await write(videoURL: videoURL, report: report, to: outURL, options: options, progress: progress)
    }

    private static func write(videoURL: URL, report: AnalysisReport, to outURL: URL, options: Options,
                              progress: ((Double) -> Void)?) async throws {
        let info = try await VideoFrameReader.info(for: videoURL)
        let whole = options.parts.isEmpty
        let parts: [ClosedRange<Double>?] = whole ? [nil] : options.parts
        let slow = max(0.05, options.slowdown)
        let rawW = Int(info.naturalWidth), rawH = Int(info.naturalHeight)
        // A close-up is drawn into a new, upright picture; small ones are enlarged so that the drawing stays crisp.
        let crop = options.crop.map { $0.intersection(CGRect(origin: .zero, size: info.displaySize)) }.flatMap { $0.width > 16 && $0.height > 16 ? $0 : nil }
        let zoom = crop.map { (1080 / min($0.width, $0.height)).clamped(to: 1...2.5) } ?? 1
        let outW = crop.map { Int(($0.width * zoom / 2).rounded()) * 2 } ?? rawW, outH = crop.map { Int(($0.height * zoom / 2).rounded()) * 2 } ?? rawH

        try? FileManager.default.removeItem(at: outURL)
        // The writer puts a second file next to the video while it moves the index to its front, and removes it some time
        // after it has finished: too late for a program that ends right away.
        let folder = outURL.deletingLastPathComponent()
        func besides() -> Set<String> {
            Set(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix(outURL.lastPathComponent + ".sb-") })
        }
        let others = besides()
        defer { for name in besides().subtracting(others) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) } }
        let writer: AVAssetWriter
        do { writer = try AVAssetWriter(outputURL: outURL, fileType: .mov) } catch { throw TennisKitError.cannotWrite(error.localizedDescription) }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: outW,
            AVVideoHeightKey: outH,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: crop == nil ? nil : [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: outW, kCVPixelBufferHeightKey as String: outH,
        ])
        // Parts and slow motion are silent; a copy of the whole video keeps its sound.
        var sound = whole && slow == 1 ? await SoundTrack(url: videoURL) : nil
        let mapper = OrientationMapper(orientation: info.orientation, rawWidth: Double(rawW), rawHeight: Double(rawH))
        let total = max(1, whole ? Double(info.estimatedFrameCount) : options.parts.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) } * info.frameRate)
        var started = false, written = 0, offset = 0.0, latest = CMTime.invalid
        let spans = options.play?.cut?.segments ?? []
        var span = 0
        let board = options.play?.scoreboard
        var cached: (score: MatchScore, image: CGImage)?
        writer.shouldOptimizeForNetworkUse = true

        for part in parts {
            // Parts often begin where a picture begins, give or take a rounding error. Without the half millisecond
            // the picture before it would be read as well.
            let range = part.map { min($0.lowerBound + 0.0005, $0.upperBound)...$0.upperBound }
            let reader = try await VideoFrameReader.open(url: videoURL, changingFrames: true, range: range)
            if !started {
                if crop == nil { input.transform = reader.preferredTransform }
                writer.add(input)
                if let s = sound { if writer.canAdd(s.input) { writer.add(s.input) } else { sound = nil } }
                guard writer.startWriting() else { throw TennisKitError.cannotWrite(writer.problem ?? "unknown") }
            }
            while let frame = reader.nextFrame() {
                if Task.isCancelled { writer.cancelWriting(); throw TennisKitError.cancelled }
                // A picture that begins where the part ends would have no time to be shown, which the writer refuses.
                if let part, frame.time > part.upperBound - 0.25 / info.frameRate { continue }
                let time = CMTime(seconds: part.map { offset + max(0, frame.time - $0.lowerBound) * slow } ?? frame.time * slow, preferredTimescale: 6000)
                // Two pictures at the same moment would end the writing.
                if latest.isValid, time <= latest { continue }
                latest = time
                if !started { writer.startSession(atSourceTime: whole ? time : .zero); started = true }
                reader.hdrColors?.convert(frame.pixelBuffer)
                let picture: CVPixelBuffer
                if let crop {
                    guard let pool = adaptor.pixelBufferPool, let close = closeUp(frame.pixelBuffer, crop: crop, zoom: zoom, mapper: mapper, pool: pool, draw: {
                        OverlayRenderer.draw($0, report: report, time: frame.time, videoSize: info.displaySize, layers: options.layers, scale: max(0.5, 1.6 / zoom), speed: options.speedUnit)
                    }) else { throw TennisKitError.cannotWrite("could not allocate a frame") }
                    picture = close
                } else {
                    picture = frame.pixelBuffer
                    if let board {
                        let score = board.match.rally(at: frame.time).score(at: frame.time)
                        if cached?.score != score {
                            guard let image = await board.render(board.match.card, score, info.displaySize) else {
                                writer.cancelWriting()
                                throw TennisKitError.cannotWrite("Could not draw the scoreboard.")
                            }
                            cached = (score, image)
                        }
                    }
                    // Only a quick cut still has its analysis on the original clock.
                    while span + 1 < spans.count && frame.time >= spans[span + 1].start + spans[span + 1].offset { span += 1 }
                    let analysisTime = spans.isEmpty ? frame.time : frame.time - spans[span].offset
                    let drawn = withContext(picture) { ctx in
                        ctx.concatenate(mapper.displayToRaw)
                        if !options.layers.isEmpty {
                            OverlayRenderer.draw(ctx, report: report, time: analysisTime, videoSize: info.displaySize, layers: options.layers, speed: options.speedUnit)
                        }
                        if let image = cached?.image {
                            let inset = (min(info.displaySize.width, info.displaySize.height) * 0.03).rounded()
                            ctx.translateBy(x: inset, y: info.displaySize.height - inset)
                            ctx.scaleBy(x: 1, y: -1)
                            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                        }
                    }
                    guard drawn else {
                        writer.cancelWriting()
                        throw TennisKitError.cannotWrite("Could not draw the video overlays.")
                    }
                }
                sound?.write()
                try await writer.waitUntilReady(input) { sound?.write() ?? false }
                if !adaptor.append(picture, withPresentationTime: time) { throw TennisKitError.cannotWrite(writer.problem ?? "append failed") }
                written += 1
                if written % 15 == 0 { progress?(min(1, Double(written) / total)) }
            }
            if let error = reader.failed { writer.cancelWriting(); throw TennisKitError.cannotRead(error.localizedDescription) }
            if let part { offset += (part.upperBound - part.lowerBound) * slow }
        }
        guard started else { writer.cancelWriting(); throw TennisKitError.cannotRead("no frames could be decoded") }
        input.markAsFinished()
        while let s = sound, !s.isFinished {
            try await writer.waitUntilReady(s.input)
            s.write()
        }
        if !whole { writer.endSession(atSourceTime: CMTime(seconds: offset, preferredTimescale: 6000)) }
        await writer.finishWriting()
        if writer.status != .completed { throw TennisKitError.cannotWrite(writer.problem ?? "unknown") }
        progress?(1)
    }

    /// Gives access to a picture for drawing, with the origin at the top left.
    private static func withContext(_ pb: CVPixelBuffer, _ draw: (CGContext) -> Void) -> Bool {
        guard CVPixelBufferLockBaseAddress(pb, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        let height = CVPixelBufferGetHeight(pb)
        guard let base = CVPixelBufferGetBaseAddress(pb),
              let ctx = CGContext(data: base, width: CVPixelBufferGetWidth(pb), height: height, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return false }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        draw(ctx)
        return true
    }

    /// Cuts a part out of a frame, turned upright. `draw` adds to it in display coordinates.
    private static func closeUp(_ source: CVPixelBuffer, crop: CGRect, zoom: CGFloat, mapper: OrientationMapper, pool: CVPixelBufferPool,
                                draw: (CGContext) -> Void) -> CVPixelBuffer? {
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let out = made else { return nil }
        var image: CGImage?
        CVPixelBufferLockBaseAddress(source, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
        let w = CVPixelBufferGetWidth(source), h = CVPixelBufferGetHeight(source), row = CVPixelBufferGetBytesPerRow(source)
        if let base = CVPixelBufferGetBaseAddress(source), let provider = CGDataProvider(dataInfo: nil, data: base, size: row * h, releaseData: { _, _, _ in }) {
            image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
        guard let image else { return nil }
        let drawn = withContext(out) { ctx in
            ctx.interpolationQuality = .high
            ctx.scaleBy(x: zoom, y: zoom)
            ctx.translateBy(x: -crop.minX, y: -crop.minY)
            ctx.saveGState()
            ctx.concatenate(mapper.displayToRaw.inverted())
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            ctx.restoreGState()
            draw(ctx)
        }
        return drawn ? out : nil
    }
}
