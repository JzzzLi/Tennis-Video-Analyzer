import Foundation
import Vision
import CoreVideo
import CoreGraphics
import ImageIO

/// Supplies 2D body poses for a frame. The default implementation uses Apple's on-device
/// Vision body-pose model; the synthetic/demo pipeline injects ground-truth poses instead.
/// Frames are passed in playback order, so an implementation may follow people between frames.
public protocol PoseProvider: AnyObject {
    /// All people detected in the frame, in display-oriented pixel coordinates.
    func poses(for frame: VideoFrame, displaySize: CGSize, orientation: CGImagePropertyOrientation) throws -> [Skeleton]
    /// How the player's trunk lies in space in some of the frames; nil if that isn't known (then nobody looks at the video instead).
    func looks(at frames: [(frame: Int, time: Double)]) -> [BodyLook]?
}

extension PoseProvider {
    public func looks(at frames: [(frame: Int, time: Double)]) -> [BodyLook]? { nil }
}

/// Wraps `VNDetectHumanBodyPoseRequest`, zooming in on each player.
///
/// The body-pose model looks at a small, scaled-down copy of whatever it is given. On a typical tennis
/// video a player fills only a tenth to a third of the picture, so in the full frame their hands are a
/// few pixels wide and get lost. This provider therefore searches the whole picture (and enlarged
/// tiles of it) only a few times per second to find people, follows each of them, and runs the
/// detector on a close-up square around every followed person in every frame.
public final class VisionPoseProvider: PoseProvider {

    /// A person being followed so the detector can zoom in on them.
    private struct Follow {
        var center: Vec2            // torso centre, px
        var height: Double          // smoothed head-to-feet size, px
        var velocity: Vec2 = .zero  // px / s
        var time: Double            // last time seen
        var strength: Double        // decides who gets the close-ups: big and persistent people first
    }

    /// How many people get a close-up in every frame.
    public var maxFollowed = 3
    /// Seconds between searches of the whole picture, and of its enlarged tiles.
    public var searchInterval = 0.25
    public var tileInterval = 1.0
    /// Where the user said the player is (display pixels) and when; that person always gets a close-up.
    public var hint: (point: Vec2, time: Double)?

    private var follows: [Follow] = []
    private var lastSearch = -Double.infinity
    private var lastTiles = -Double.infinity
    private var hintUsed = false

    public init(hint: (point: Vec2, time: Double)? = nil) { self.hint = hint }

    private static let jointMap: [VNHumanBodyPoseObservation.JointName: Joint] = [
        .nose: .nose, .leftEye: .leftEye, .rightEye: .rightEye, .leftEar: .leftEar, .rightEar: .rightEar,
        .neck: .neck, .leftShoulder: .leftShoulder, .rightShoulder: .rightShoulder,
        .leftElbow: .leftElbow, .rightElbow: .rightElbow, .leftWrist: .leftWrist, .rightWrist: .rightWrist,
        .root: .root, .leftHip: .leftHip, .rightHip: .rightHip, .leftKnee: .leftKnee, .rightKnee: .rightKnee,
        .leftAnkle: .leftAnkle, .rightAnkle: .rightAnkle,
    ]

    /// Who is being followed at the moment (for diagnostics).
    var followed: [String] { follows.map { String(format: "%.0f,%.0f h%.0f s%.0f t%.2f", $0.center.x, $0.center.y, $0.height, $0.strength, $0.time) } }

    // MARK: Detection

    /// Runs the detector on several regions (display pixels, y down) of one frame.
    private func detect(_ frame: VideoFrame, regions: [CGRect], displaySize: CGSize, orientation: CGImagePropertyOrientation) throws -> [[Skeleton]] {
        guard !regions.isEmpty else { return [] }
        let w = Double(displaySize.width), h = Double(displaySize.height)
        var requests: [VNDetectHumanBodyPoseRequest] = [], used: [CGRect] = []
        for r in regions {
            let request = VNDetectHumanBodyPoseRequest()
            let c = r.intersection(CGRect(x: 0, y: 0, width: w, height: h))
            // Vision's regions are normalised with the origin at the bottom left.
            let n = CGRect(x: c.minX / w, y: 1 - c.maxY / h, width: c.width / w, height: c.height / h)
                .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            if n.width < 0.999 || n.height < 0.999 { request.regionOfInterest = n }
            requests.append(request); used.append(n)
        }
        let handler = VNImageRequestHandler(cvPixelBuffer: frame.pixelBuffer, orientation: orientation, options: [:])
        try handler.perform(requests)
        return zip(requests, used).map { request, n in
            (request.results ?? []).compactMap { obs -> Skeleton? in
                guard let points = try? obs.recognizedPoints(.all) else { return nil }
                var sk = Skeleton()
                for (name, p) in points {
                    guard let j = Self.jointMap[name], p.confidence > 0 else { continue }
                    // Results are normalised to the region, origin bottom left. Ours: pixels, origin top left.
                    let x = Double(n.minX) + Double(p.location.x) * Double(n.width)
                    let y = Double(n.minY) + Double(p.location.y) * Double(n.height)
                    sk.set(j, Vec2(x * w, (1 - y) * h), confidence: p.confidence)
                }
                return sk.detectedCount >= 5 ? sk : nil
            }
        }
    }

    private static func describe(_ s: Skeleton) -> (center: Vec2, height: Double)? {
        guard let box = s.boundingBox else { return nil }
        let c = s.rootPoint.flatMap { r in s.neckPoint.map { Vec2.midpoint($0, r) } } ?? Vec2(box.center)
        return (c, max(Double(box.height), Double(box.width) * 0.8))
    }

    /// Mean distance between two skeletons' shared joints, relative to their size.
    private static func difference(_ a: Skeleton, _ b: Skeleton) -> Double {
        var sum = 0.0, n = 0.0
        for j in Joint.allCases { if let p = a[j], let q = b[j] { sum += p.distance(to: q); n += 1 } }
        guard n >= 4, let ha = describe(a)?.height, let hb = describe(b)?.height else {
            guard let da = describe(a), let db = describe(b) else { return .infinity }
            return da.center.distance(to: db.center) / max(da.height, db.height)
        }
        return sum / n / max(ha, hb)
    }

    /// A square around a followed person, big enough for raised arms, kept inside the picture.
    private static func closeUp(_ f: Follow, at t: Double, scale: Double, in size: CGSize) -> CGRect {
        let w = Double(size.width), h = Double(size.height)
        let dt = max(0, min(0.3, t - f.time))
        let c = f.center + f.velocity * dt
        let side = min(max(scale * f.height, 0.06 * max(w, h)), max(w, h))
        let sw = min(side, w), sh = min(side, h)
        let x = (c.x - sw / 2).clamped(to: 0...(w - sw))
        let y = (c.y - 0.05 * f.height - sh / 2).clamped(to: 0...(h - sh))
        return CGRect(x: x, y: y, width: sw, height: sh)
    }

    public func poses(for frame: VideoFrame, displaySize: CGSize, orientation: CGImagePropertyOrientation) throws -> [Skeleton] {
        let t = frame.time
        let w = Double(displaySize.width), h = Double(displaySize.height)
        follows.removeAll { t - $0.time > 1.0 }

        // Regions to look at in this frame: close-ups, plus a search of the picture now and then.
        follows.sort { $0.strength > $1.strength }
        let zoomed = Array(follows.indices.prefix(maxFollowed))
        var regions = zoomed.map { Self.closeUp(follows[$0], at: t, scale: 2.0, in: displaySize) }
        let nobody = follows.isEmpty
        let search = nobody || t - lastSearch >= searchInterval
        let tiles = t - lastTiles >= (nobody ? searchInterval : tileInterval)
        if search { regions.append(CGRect(x: 0, y: 0, width: w, height: h)); lastSearch = t }
        if tiles {
            // Overlapping half-size tiles: a player cut by one tile is whole in its neighbour.
            for ty in [0.0, 0.25, 0.5] { for tx in [0.0, 0.25, 0.5] {
                regions.append(CGRect(x: tx * w, y: ty * h, width: 0.5 * w, height: 0.5 * h))
            } }
            lastTiles = t
        }
        var results = try detect(frame, regions: regions, displaySize: displaySize, orientation: orientation)

        // Second look for followed people the first close-up missed: a wider one.
        func match(_ list: [Skeleton], _ f: Follow) -> Skeleton? {
            let predicted = f.center + f.velocity * max(0, min(0.3, t - f.time))
            var best: (Skeleton, Double)? = nil
            for s in list {
                guard let d = Self.describe(s) else { continue }
                let ratio = d.height / f.height
                let dist = min(d.center.distance(to: predicted), d.center.distance(to: f.center)) / f.height
                guard dist < 0.6 + 1.5 * (t - f.time), ratio > 0.45, ratio < 1.9 else { continue }
                let cost = dist + 0.5 * abs(log(ratio)) - 0.3 * s.meanConfidence
                if best == nil || cost < best!.1 { best = (s, cost) }
            }
            return best?.0
        }
        let missing = zoomed.filter { match(results[$0], follows[$0]) == nil }
        if !missing.isEmpty {
            let wider = try detect(frame, regions: missing.map { Self.closeUp(follows[$0], at: t, scale: 3.2, in: displaySize) },
                                   displaySize: displaySize, orientation: orientation)
            for (i, list) in zip(missing, wider) { results[i] += list }
        }

        // Followed people first (their close-up is the most detailed view), then anyone else found.
        var out: [Skeleton] = []
        for i in zoomed {
            guard let s = match(results[i], follows[i]), let d = Self.describe(s) else { continue }
            if out.contains(where: { Self.difference($0, s) < 0.2 }) { continue }
            out.append(s)
            update(&follows[i], center: d.center, height: d.height, time: t, confidence: s.meanConfidence)
        }
        let others = results.flatMap { $0 }.sorted { $0.meanConfidence > $1.meanConfidence }
        for s in others where !out.contains(where: { Self.difference($0, s) < 0.2 }) {
            guard let d = Self.describe(s) else { continue }
            out.append(s)
            if let i = follows.indices.first(where: { follows[$0].time < t && match([s], follows[$0]) != nil }) {
                update(&follows[i], center: d.center, height: d.height, time: t, confidence: s.meanConfidence)
            } else if !follows.contains(where: { $0.time == t && $0.center.distance(to: d.center) < 0.3 * d.height }), follows.count < 12 {
                follows.append(Follow(center: d.center, height: d.height, time: t, strength: d.height * s.meanConfidence))
            }
        }

        // The person the user pointed at always gets a close-up.
        if let hint, !hintUsed, abs(t - hint.time) < 0.3,
           let i = follows.indices.min(by: { follows[$0].center.distance(to: hint.point) < follows[$1].center.distance(to: hint.point) }),
           follows[i].center.distance(to: hint.point) < follows[i].height {
            follows[i].strength += 1e6
            hintUsed = true
        }
        return out
    }

    private func update(_ f: inout Follow, center: Vec2, height: Double, time: Double, confidence: Double) {
        let dt = time - f.time
        if dt > 0 {
            let v = (center - f.center) / dt
            f.velocity = f.velocity * 0.6 + v * 0.4
        }
        // Crouching or a partly detected body looks smaller for a moment: shrink slowly, grow quickly.
        f.height = height > f.height ? 0.7 * f.height + 0.3 * height : 0.97 * f.height + 0.03 * height
        f.strength = f.strength * (f.strength > 1e5 ? 1 : 0.98) + height * confidence * 0.02 * (f.strength > 1e5 ? 0 : 1)
        f.center = center
        f.time = time
    }
}
