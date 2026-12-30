import Foundation
import AVFoundation
import CoreGraphics
import CoreVideo

/// Ball flights matching the synthetic player's strokes. The player's shots leave the racket at the
/// scenario's ball speed and are slowed by the air like a real ball; balls coming in are simple arcs.
public struct SyntheticBall: Sendable {
    /// A piece of flight, sampled every millisecond.
    struct Segment {
        let t0: Double
        let points: [Vec3]
        var bounceAtStart = false
        var t1: Double { t0 + Double(points.count - 1) * SyntheticBall.step }
    }
    private var segments: [Segment] = []
    static let step = 0.001
    static let g = Vec3(0, -BallPhysics.gravity, 0)
    public static let radius = BallPhysics.radius

    public init(player: SyntheticPlayer) {
        let m = player.scenario.handedness.sign
        for s in player.scenario.strokes {
            let tc = s.contactTime
            let contact = player.pose(at: tc).racketHead
            switch s.type {
            case .serve:
                // Held in the palm, a little beyond the wrist, then thrown up.
                let side = player.scenario.handedness.opposite, H = player.scenario.heightMeters
                func palm(_ t: Double) -> Vec3 {
                    let p = player.pose(at: t)
                    return p[.wrist(side)] + (p[.wrist(side)] - p[.elbow(side)]).normalized * (0.08 * H)
                }
                let up = tc - s.tossTime, held = 1.2
                segments.append(Segment(t0: up - held, points: (0...Int(held / Self.step)).map { palm(up - held + Double($0) * Self.step) }))
                add(from: palm(up), at: up, to: contact, at: tc)
                let target = s.target ?? Vec2(-1.6, 18.2)
                shoot(from: contact, at: tc, toward: Vec3(target.x * m, Self.radius, target.y), speed: s.ballSpeed)
            case .overhead:
                add(from: Vec3(contact.x * 0.3, 1.0, 21.0), at: tc - 2.3, to: contact, at: tc)   // the lob
                shoot(from: contact, at: tc, toward: Vec3(2.0 * m, Self.radius, 17.5), speed: s.ballSpeed)
            default:
                let start = Vec3(contact.x * 0.3, 1.1, 21.5)
                let bounce = Vec3(contact.x * 0.8, Self.radius, contact.z + (s.type.isVolley ? 9 : 5.2))
                if s.type.isVolley {
                    add(from: start, at: tc - 0.85, to: contact, at: tc)
                } else {
                    add(from: start, at: tc - 1.25, to: bounce, at: tc - 0.40)
                    add(from: bounce, at: tc - 0.40, to: contact, at: tc, bounceAtStart: true)
                }
                shoot(from: contact, at: tc, toward: Vec3((s.type == .backhand ? 2.2 : -2.2) * m, Self.radius, 19.5), speed: s.ballSpeed)
            }
        }
        segments.sort { $0.t0 < $1.t0 }
    }

    /// A free arc between two points (no drag).
    private mutating func add(from p0: Vec3, at t0: Double, to p1: Vec3, at t1: Double, bounceAtStart: Bool = false) {
        let T = t1 - t0
        guard T > 0 else { return }
        let v0 = (p1 - p0) / T - Self.g * (0.5 * T)
        let n = max(1, Int((T / Self.step).rounded()))
        segments.append(Segment(t0: t0, points: (0...n).map { k in
            let tau = Double(k) * Self.step
            return p0 + v0 * tau + Self.g * (0.5 * tau * tau)
        }, bounceAtStart: bounceAtStart))
    }

    /// Flight with gravity and drag until the ball lands (or `limit` seconds pass).
    private static func fly(from p0: Vec3, velocity v0: Vec3, limit: Double) -> (points: [Vec3], velocity: Vec3) {
        var p = p0, v = v0, points = [p0]
        for _ in 0..<Int(limit / step) {
            let a = g - v * (BallPhysics.drag * v.length)
            let vm = v + a * (0.5 * step)
            p = p + vm * step
            v = v + (g - vm * (BallPhysics.drag * vm.length)) * step
            if p.y <= radius && v.y < 0 { p.y = radius; points.append(p); break }
            points.append(p)
        }
        return (points, v)
    }

    /// A shot at a given speed that lands on `target`, then bounces.
    private mutating func shoot(from p0: Vec3, at t0: Double, toward target: Vec3, speed: Double) {
        let flat = Vec3(target.x - p0.x, 0, target.z - p0.z), want = flat.length, dir = flat.normalized
        func shot(_ degrees: Double) -> (points: [Vec3], velocity: Vec3) {
            let a = Angle.radians(degrees)
            return Self.fly(from: p0, velocity: dir * (speed * cos(a)) + Vec3(0, speed * sin(a), 0), limit: 3)
        }
        var low = -25.0, high = 38.0                 // the flat solution lies between these
        for _ in 0..<24 {
            let mid = 0.5 * (low + high), end = shot(mid).points.last ?? p0
            if Vec3(end.x - p0.x, 0, end.z - p0.z).length < want { low = mid } else { high = mid }
        }
        let flight = shot(0.5 * (low + high))
        segments.append(Segment(t0: t0, points: flight.points))
        guard let landing = flight.points.last else { return }
        let v = flight.velocity
        let after = Self.fly(from: landing, velocity: Vec3(v.x * 0.65, -v.y * 0.75, v.z * 0.65), limit: 0.5)
        segments.append(Segment(t0: t0 + Double(flight.points.count - 1) * Self.step, points: after.points, bounceAtStart: true))
    }

    /// When the ball touches the ground.
    public var bounceTimes: [Double] { segments.filter(\.bounceAtStart).map(\.t0) }

    public func position(at t: Double) -> Vec3? {
        for s in segments where t >= s.t0 && t < s.t1 {
            let x = (t - s.t0) / Self.step, k = min(s.points.count - 2, Int(x))
            return Vec3.lerp(s.points[k], s.points[k + 1], x - Double(k))
        }
        return nil
    }
}

/// Pose provider that returns the synthetic player's (and opponent's) observed skeletons.
public final class SyntheticPoseProvider: PoseProvider {
    let player: SyntheticPlayer
    let opponent: SyntheticPlayer?

    public init(player: SyntheticPlayer) {
        self.player = player
        self.opponent = player.scenario.includeOpponent ? player.makeOpponent() : nil
    }

    public func poses(for frame: VideoFrame, displaySize: CGSize, orientation: CGImagePropertyOrientation) throws -> [Skeleton] {
        var out: [Skeleton] = []
        if let s = player.observedSkeleton(at: frame.time, frameIndex: frame.index) { out.append(s) }
        if let o = opponent, let s = o.observedSkeleton(at: frame.time, frameIndex: frame.index) { out.append(s) }
        return out
    }

    public func looks(at frames: [(frame: Int, time: Double)]) -> [BodyLook]? { frames.map { player.observedLook(at: $0.time, frameIndex: $0.frame) } }
}

/// Renders the synthetic scene (court, players, racket, ball) to an H.264 movie, then analyses
/// it with the real pipeline. The ball is found by the real ball detector in the rendered pixels.
public enum DemoSession {

    /// What a demo shows.
    public enum Kind: String, Codable, CaseIterable, Sendable, Identifiable {
        case serves, rally
        public var id: String { rawValue }
        public var displayName: String { self == .serves ? "Serve practice" : "Rally" }
        public func scenario(view: CameraView) -> SyntheticScenario {
            let view = view == .auto ? .back : view
            return self == .serves ? .servePractice(view: view) : .demoRally(view: view)
        }
    }

    public static func renderVideo(player: SyntheticPlayer, to url: URL, progress: ((Double) -> Void)? = nil) async throws {
        let sc = player.scenario
        let w = Int(sc.imageWidth), h = Int(sc.imageHeight)
        try? FileManager.default.removeItem(at: url)
        let writer: AVAssetWriter
        do { writer = try AVAssetWriter(outputURL: url, fileType: .mov) } catch { throw TennisKitError.cannotWrite(error.localizedDescription) }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w,
            kCVPixelBufferHeightKey as String: h,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw TennisKitError.cannotWrite(writer.error?.localizedDescription ?? "unknown") }
        writer.startSession(atSourceTime: .zero)

        let opponent = sc.includeOpponent ? player.makeOpponent() : nil
        let ball = SyntheticBall(player: player)
        let times = player.frameTimes
        for (i, t) in times.enumerated() {
            if Task.isCancelled { writer.cancelWriting(); throw TennisKitError.cancelled }
            try await writer.waitUntilReady(input)
            guard let pool = adaptor.pixelBufferPool else { throw TennisKitError.cannotWrite("no pixel buffer pool") }
            var pbOut: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pbOut)
            guard let pb = pbOut else { throw TennisKitError.cannotWrite("could not allocate a frame") }
            CVPixelBufferLockBaseAddress(pb, [])
            if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: w, height: h, bitsPerComponent: 8,
                                   bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                ctx.translateBy(x: 0, y: CGFloat(h))
                ctx.scaleBy(x: 1, y: -1)   // y-down drawing
                drawScene(ctx, camera: player.camera, width: w, height: h, t: t,
                          players: [player] + (opponent.map { [$0] } ?? []), ball: ball)
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            let time = CMTime(value: CMTimeValue(i * 100), timescale: CMTimeScale((sc.fps * 100).rounded()))
            if !adaptor.append(pb, withPresentationTime: time) {
                throw TennisKitError.cannotWrite(writer.error?.localizedDescription ?? "append failed")
            }
            if i % 30 == 0 { progress?(Double(i) / Double(times.count)) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw TennisKitError.cannotWrite(writer.error?.localizedDescription ?? "unknown") }
    }

    static func drawScene(_ ctx: CGContext, camera: SyntheticCamera, width: Int, height: Int, t: Double,
                          players: [SyntheticPlayer], ball: SyntheticBall) {
        // Surround and court.
        ctx.setFillColor(CGColor(red: 0.20, green: 0.42, blue: 0.33, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let corners = [Vec3(-CourtModel.doublesHalfWidth, 0, 0), Vec3(CourtModel.doublesHalfWidth, 0, 0),
                       Vec3(CourtModel.doublesHalfWidth, 0, CourtModel.length), Vec3(-CourtModel.doublesHalfWidth, 0, CourtModel.length)]
        if let poly = clippedPolygon(corners, camera: camera), poly.count >= 3 {
            ctx.setFillColor(CGColor(red: 0.16, green: 0.33, blue: 0.58, alpha: 1))
            ctx.beginPath(); ctx.addLines(between: poly.map(\.cgPoint)); ctx.closePath(); ctx.fillPath()
        }
        ctx.setStrokeColor(CGColor(red: 0.96, green: 0.96, blue: 0.96, alpha: 1))
        ctx.setLineWidth(3)
        for (a, b) in CourtModel.lines {
            drawSegment3D(ctx, Vec3(a.x, 0, a.y), Vec3(b.x, 0, b.y), camera: camera)
        }
        // Net.
        let netL = Vec3(-CourtModel.doublesHalfWidth - 0.9, 0, CourtModel.netY), netR = Vec3(CourtModel.doublesHalfWidth + 0.9, 0, CourtModel.netY)
        ctx.setStrokeColor(CGColor(red: 0.15, green: 0.15, blue: 0.17, alpha: 1))
        ctx.setLineWidth(2)
        for k in 0...6 {
            let y = 0.914 * Double(k) / 6
            drawSegment3D(ctx, netL + Vec3(0, y, 0), netR + Vec3(0, y, 0), camera: camera)
        }
        ctx.setStrokeColor(CGColor(red: 0.95, green: 0.95, blue: 0.95, alpha: 1))
        ctx.setLineWidth(3)
        drawSegment3D(ctx, netL + Vec3(0, 0.914, 0), netR + Vec3(0, 0.914, 0), camera: camera)

        // Players, far first.
        let sorted = players.sorted { camera.depth($0.pose(at: t)[.root]) > camera.depth($1.pose(at: t)[.root]) }
        for p in sorted { drawPlayer(ctx, player: p, t: t, camera: camera) }

        // Ball.
        if let b = ball.position(at: t), let c = camera.project(b) {
            let r = max(2.0, camera.focal * SyntheticBall.radius / max(0.5, camera.depth(b)))
            ctx.setFillColor(CGColor(red: 0.86, green: 0.95, blue: 0.20, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        }
    }

    private static func clippedPolygon(_ pts: [Vec3], camera: SyntheticCamera) -> [Vec2]? {
        // Clip against the camera's near plane, then project.
        var out: [Vec3] = []
        let near = 0.2
        for i in pts.indices {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            let da = camera.depth(a), db = camera.depth(b)
            if da >= near { out.append(a) }
            if (da >= near) != (db >= near) {
                let s = (near - da) / (db - da)
                out.append(Vec3.lerp(a, b, s))
            }
        }
        let proj = out.compactMap { camera.project($0) }
        return proj.count >= 3 ? proj : nil
    }

    private static func drawSegment3D(_ ctx: CGContext, _ a: Vec3, _ b: Vec3, camera: SyntheticCamera) {
        var p = a, q = b
        let near = 0.2
        let da = camera.depth(p), db = camera.depth(q)
        if da < near && db < near { return }
        if da < near { p = Vec3.lerp(p, q, (near - da) / (db - da)) }
        if db < near { q = Vec3.lerp(q, p, (near - db) / (da - db)) }
        guard let pa = camera.project(p), let pb = camera.project(q) else { return }
        ctx.beginPath(); ctx.move(to: pa.cgPoint); ctx.addLine(to: pb.cgPoint); ctx.strokePath()
    }

    private static func drawPlayer(_ ctx: CGContext, player: SyntheticPlayer, t: Double, camera: SyntheticCamera) {
        let pose = player.pose(at: t)
        func P(_ j: Joint) -> CGPoint? { camera.project(pose[j])?.cgPoint }
        let scale = camera.focal / max(1, camera.depth(pose[.root]))
        func line(_ a: Joint, _ b: Joint, width: Double, color: CGColor) {
            guard let pa = P(a), let pb = P(b) else { return }
            ctx.setStrokeColor(color); ctx.setLineWidth(CGFloat(max(1.5, width * scale))); ctx.setLineCap(.round)
            ctx.beginPath(); ctx.move(to: pa); ctx.addLine(to: pb); ctx.strokePath()
        }
        let skin = CGColor(red: 0.85, green: 0.66, blue: 0.55, alpha: 1)
        let shirt = player.isOpponent ? CGColor(red: 0.30, green: 0.30, blue: 0.75, alpha: 1) : CGColor(red: 0.82, green: 0.22, blue: 0.24, alpha: 1)
        let shorts = CGColor(red: 0.12, green: 0.12, blue: 0.16, alpha: 1)
        // Legs.
        for s in Side.allCases {
            line(.hip(s), .knee(s), width: 0.13, color: skin)
            line(.knee(s), .ankle(s), width: 0.11, color: skin)
        }
        line(.leftHip, .rightHip, width: 0.20, color: shorts)
        // Torso as a filled quad.
        if let a = P(.leftShoulder), let b = P(.rightShoulder), let c = P(.rightHip), let d = P(.leftHip) {
            ctx.setFillColor(shirt)
            ctx.beginPath(); ctx.addLines(between: [a, b, c, d]); ctx.closePath(); ctx.fillPath()
            ctx.setStrokeColor(shirt); ctx.setLineWidth(CGFloat(max(2, 0.10 * scale))); ctx.setLineJoin(.round)
            ctx.beginPath(); ctx.addLines(between: [a, b, c, d]); ctx.closePath(); ctx.strokePath()
        }
        for s in Side.allCases {
            line(.shoulder(s), .elbow(s), width: 0.10, color: shirt)
            line(.elbow(s), .wrist(s), width: 0.08, color: skin)
        }
        // Head.
        if let n = P(.neck), let top = camera.project(pose[.neck] + Vec3(0, 0.22, 0)) {
            let center = CGPoint(x: (n.x + top.x) / 2, y: (n.y + top.y) / 2 - 0.02 * scale)
            let r = CGFloat(0.11 * scale)
            ctx.setFillColor(skin)
            ctx.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
        }
        // Racket.
        let dom = player.scenario.handedness
        if !player.isOpponent, let wr = P(.wrist(dom)), let head = camera.project(pose.racketHead) {
            ctx.setStrokeColor(CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1)); ctx.setLineWidth(CGFloat(max(1.5, 0.025 * scale)))
            ctx.beginPath(); ctx.move(to: wr); ctx.addLine(to: head.cgPoint); ctx.strokePath()
            let r = CGFloat(0.13 * scale)
            ctx.setLineWidth(CGFloat(max(1.5, 0.02 * scale)))
            ctx.strokeEllipse(in: CGRect(x: head.x - Double(r), y: head.y - Double(r), width: Double(2 * r), height: Double(2 * r)))
        }
    }

    /// Where a court calibration's points are in the pictures of a simulated camera.
    public static func calibration(for camera: SyntheticCamera, preset: CourtCalibration.Preset = .nearHalfSingles) -> CourtCalibration? {
        let points = preset.courtPoints.compactMap { camera.project(Vec3($0.x, 0, $0.y)) }
        return points.count == 4 ? CourtCalibration(preset: preset, imagePoints: points) : nil
    }

    /// Renders a demo video for `view`, analyses it, and returns the results.
    public static func generate(_ kind: Kind = .rally, view: CameraView, to url: URL, settings: AnalysisSettings? = nil,
                                progress: AnalysisPipeline.ProgressHandler? = nil) async throws -> (ScanResult, AnalysisReport) {
        let scenario = kind.scenario(view: view)
        let player = SyntheticPlayer(scenario: scenario)
        try await renderVideo(player: player, to: url) { f in progress?(AnalysisProgress(stage: "Rendering demo video", fraction: 0.4 * f)) }
        var s = settings ?? AnalysisSettings()
        s.playerHeightCm = scenario.heightMeters * 100
        s.lensFieldOfViewDegrees = player.camera.fieldOfViewDegrees
        if settings == nil { s.handedness = .auto; s.cameraView = .auto; s.court = calibration(for: player.camera) }
        let provider = SyntheticPoseProvider(player: player)
        let scan = try await AnalysisPipeline.scan(url: url, settings: s, poseProvider: provider) { p in
            progress?(AnalysisProgress(stage: p.stage, fraction: 0.4 + 0.6 * p.fraction))
        }
        return try await AnalysisPipeline.complete(scan, url: url, settings: s, drawn: provider)
    }
}

/// Builds a `ScanResult` straight from the synthetic model (no video rendering), for fast tests.
public enum SyntheticScan {
    /// - Parameters:
    ///   - ballCandidates: project the true ball position into each frame as a detection.
    ///   - clutter: number of random false ball detections added per frame.
    ///   - court: as if the court's lines had been found in the picture.
    ///   - looks: close looks at the body before every stroke, as they are taken in a video.
    public static func make(player: SyntheticPlayer, ballCandidates: Bool = true, clutter: Int = 2, court: Bool = false, looks: Bool = true) -> ScanResult {
        let sc = player.scenario
        let opponent = sc.includeOpponent ? player.makeOpponent() : nil
        let ball = SyntheticBall(player: player)
        var rng = SeededRandom(seed: sc.seed &+ 4242)
        var people: [[Skeleton]] = []
        var balls: [[BallCandidate]] = []
        let times = player.frameTimes
        for (i, t) in times.enumerated() {
            var p: [Skeleton] = []
            if let s = player.observedSkeleton(at: t, frameIndex: i) { p.append(s) }
            if let o = opponent, let s = o.observedSkeleton(at: t, frameIndex: i) { p.append(s) }
            people.append(p)
            var b: [BallCandidate] = []
            if ballCandidates, let pos = ball.position(at: t), let q = player.camera.project(pos),
               q.x >= 0, q.y >= 0, q.x < sc.imageWidth, q.y < sc.imageHeight {
                b.append(BallCandidate(position: Vec2(q.x + rng.gaussian() * 0.7, q.y + rng.gaussian() * 0.7), radius: 4, score: 0.8))
            }
            for _ in 0..<clutter {
                b.append(BallCandidate(position: Vec2(rng.uniform() * sc.imageWidth, rng.uniform() * sc.imageHeight), radius: 3, score: 0.2))
            }
            balls.append(b)
        }
        let info = VideoInfo(fileName: "synthetic-\(sc.view.rawValue).mov", duration: sc.duration, frameRate: sc.fps,
                             naturalWidth: sc.imageWidth, naturalHeight: sc.imageHeight,
                             displayWidth: sc.imageWidth, displayHeight: sc.imageHeight, orientationRaw: 1)
        var scan = ScanResult(video: info, slowMotionFactor: 1, times: times, people: people, ballCandidates: balls, ballTracked: ballCandidates,
                              court: court ? CourtCamera(player.camera) : nil)
        if looks {
            let frames = Set(sc.strokes.filter { !$0.type.isOverhead }.flatMap { s in (0...13).compactMap { k in times.firstIndex { $0 >= s.contactTime - 1 + Double(k) / 13 } } })
            scan.looks = frames.sorted().map { player.observedLook(at: times[$0], frameIndex: $0) }
        }
        return scan
    }
}
