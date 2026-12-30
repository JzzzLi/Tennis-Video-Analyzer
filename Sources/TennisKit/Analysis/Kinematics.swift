import Foundation

/// Per-frame body measurements derived from the smoothed pose series.
///
/// Everything is expressed in *body heights* (H) so it is independent of how far the player is
/// from the camera: 1 H/s ≈ 1.75 m/s for a 1.75 m player. Vertical quantities (heights above the
/// ground, hip drop) are nearly camera-angle independent, which is why they are used heavily.
public struct Kinematics: Sendable {
    public let series: PoseSeries
    /// Estimated standing height of the player in pixels at each frame.
    public let heightPx: [Double]
    /// Image row of the ground under the player (y down).
    public let groundY: [Double]
    /// Speed of the hips' centre in H/s (image plane).
    public let rootSpeed: [Double]
    /// Wrist speed relative to the hips (swing speed) and absolute, in H/s. Index 0 = left, 1 = right.
    public let wristSpeedRel: [[Double]]
    public let wristSpeedAbs: [[Double]]
    /// Projected shoulder / hip width divided by the expected torso length.
    public let shoulderWidth: [Double]
    public let hipWidth: [Double]
    /// Calibrated "square-on" widths (same units).
    public let trueShoulderWidth: Double
    /// The widest the shoulders really looked, if that is less: then the player may never have been seen square-on.
    let widestShoulders: Double
    public let trueHipWidth: Double
    /// Hip height above the feet relative to standing (1 = straight legs).
    public let legExtension: [Double]
    /// Trunk angle from vertical in the image (degrees, signed).
    public let trunkTilt: [Double]
    /// Calibrated segment lengths (H). Index 0 = left, 1 = right.
    public let upperArm: [Double]
    public let forearm: [Double]

    public var times: [Double] { series.times }
    public var frameCount: Int { series.frameCount }
    public var sampleRate: Double { series.sampleRate }

    /// Two feet on the ground, one a wide step nearer to the camera, are hardly further apart in height than this (body heights).
    static let stepInPicture = 0.11

    @inlinable static func idx(_ s: Side) -> Int { s == .left ? 0 : 1 }

    public func wristSpeed(_ s: Side, relative: Bool = true) -> [Double] {
        relative ? wristSpeedRel[Self.idx(s)] : wristSpeedAbs[Self.idx(s)]
    }
    public func armLength(_ s: Side) -> Double { upperArm[Self.idx(s)] + forearm[Self.idx(s)] }

    /// Height of a joint above the ground, in body heights.
    public func height(_ j: Joint, _ f: Int) -> Double? {
        guard let p = series.point(j, f), heightPx[f].isFinite, groundY[f].isFinite, heightPx[f] > 1 else { return nil }
        return (groundY[f] - p.y) / heightPx[f]
    }

    /// Share of frames in which the detector really saw a joint (rather than it being filled in).
    public func observed(_ j: Joint, _ range: ClosedRange<Int>) -> Double {
        let r = max(0, range.lowerBound)...max(0, min(frameCount - 1, range.upperBound))
        guard frameCount > 0, r.lowerBound <= r.upperBound else { return 0 }
        return Double(r.filter { series.rawConfidence[j.rawValue][$0] > 0 }.count) / Double(r.count)
    }

    /// How sure the detector was of a joint on average, 0 where it saw none.
    func confidence(_ j: Joint, _ range: ClosedRange<Int>) -> Double {
        Stats.mean(range.filter { $0 >= 0 && $0 < frameCount }.map { Double(series.rawConfidence[j.rawValue][$0]) }) ?? 0
    }

    /// Distance between two joints in body heights.
    public func distance(_ a: Joint, _ b: Joint, _ f: Int) -> Double? {
        guard let p = series.point(a, f), let q = series.point(b, f), heightPx[f] > 1 else { return nil }
        return p.distance(to: q) / heightPx[f]
    }

    /// Bend of a knee in degrees (180 = straight leg). Nil if the leg was not seen, or looks far too short to be right.
    ///
    /// The angle in the picture is only right for a leg seen in profile: one that bends towards the camera looks straight.
    /// How much shorter thigh and shin look than they are tells how far each points out of the picture. The foot stays
    /// about under the body, so the knee sticks out: from hip to knee it goes towards the camera, from knee to foot back again.
    /// Only what is too short for any straight leg counts, see `straightLeg`.
    public func kneeAngle(_ side: Side, _ f: Int, seenFrom view: CameraView) -> Double? {
        let joints = [Joint.hip(side), .knee(side), .ankle(side)]
        guard joints.allSatisfy({ series.rawConfidence[$0.rawValue][f] > 0 }), let h = series.point(joints[0], f), let k = series.point(joints[1], f),
              let a = series.point(joints[2], f), heightPx[f] > 1 else { return nil }
        let thigh = h.distance(to: k) / heightPx[f], shin = k.distance(to: a) / heightPx[f]
        guard thigh + shin > 0.7 * BodyModel.legRatio, let seen = Angle.interior(h, k, a) else { return nil }
        // Both as shares of what a straight one shows at least.
        let half = Self.straightLeg(seenFrom: view) * BodyModel.legRatio / 2, t = min(1, thigh / half), s = min(1, shin / half)
        let direct = max(0, t * t + s * s - 2 * t * s * cos(Angle.radians(seen))).squareRoot()
        let depth = max(0, 1 - t * t).squareRoot() - max(0, 1 - s * s).squareRoot()
        return min(seen, 2 * Angle.degrees(asin(((direct * direct + depth * depth).squareRoot() / 2).clamped(to: 0...1))))
    }

    /// How short a straight leg can look, as a share of its length. During a stroke the feet are far apart. Seen from the side they
    /// are so towards the camera, too, and both legs lean out of the picture; from behind they stand apart in the picture, and a
    /// player who has turned for the stroke bends the knees to the side, where the picture shows it. The scale isn't exact either.
    /// Found on 1100 legs in videos of three cameras against a pose estimate in space: without this the knees seemed bent by 28° more.
    static func straightLeg(seenFrom view: CameraView) -> Double { view == .side ? 0.86 : 0.8 }

    /// Both knees averaged over a few frames, leaving out a leg in the air: that one carries nothing.
    public func kneeAngle(_ frames: [Int], seenFrom view: CameraView) -> Double? {
        let found = frames.compactMap { f -> Double? in
            let rows = Side.allCases.map { series.point(.ankle($0), f)?.y ?? -.infinity }
            let legs = zip(Side.allCases, rows).filter { rows.max()! - $1 < Self.stepInPicture * heightPx[f] }
            return Stats.mean(legs.compactMap { kneeAngle($0.0, f, seenFrom: view) })
        }
        return found.count * 3 >= frames.count ? Stats.median(found) : nil
    }

    /// Position of a joint relative to the middle of the trunk, in body heights (image orientation, y down).
    public func fromTrunk(_ j: Joint, _ f: Int) -> Vec2? {
        guard let p = series.point(j, f), let r = series.point(.root, f), heightPx[f] > 1 else { return nil }
        let middle = series.point(.neck, f).map { Vec2.midpoint($0, r) } ?? r
        return (p - middle) / heightPx[f]
    }

    /// Vector between two joints in body heights (image orientation, y down).
    public func vector(from a: Joint, to b: Joint, _ f: Int) -> Vec2? {
        guard let p = series.point(a, f), let q = series.point(b, f), heightPx[f] > 1 else { return nil }
        return (q - p) / heightPx[f]
    }

    public init(series s: PoseSeries) {
        series = s
        let n = s.frameCount
        let fs = s.sampleRate

        // --- Ground line: lowest ankle, robust over a short window (survives jumps / split steps).
        var lowAnkle = [Double](repeating: .nan, count: n)
        for f in 0..<n {
            let ys = Side.allCases.compactMap { s.point(.ankle($0), f)?.y }
            if let m = ys.max() { lowAnkle[f] = m }
        }
        let feet = Signal.runningPercentile(lowAnkle, halfWindow: max(2, Int((0.4 * fs).rounded())), percentile: 85)

        // --- Body scale.
        let h = BodyScale.standingHeight(s, feetRow: Signal.fillGaps(feet, maxGap: Int(fs)))
        heightPx = h
        var g = feet
        for f in 0..<n where g[f].isFinite && h[f].isFinite { g[f] += BodyModel.ankleHeightRatio * h[f] }
        groundY = Signal.fillGaps(g, maxGap: Int(fs))

        // --- Speeds.
        var rootSpeed = [Double](repeating: .nan, count: n)
        var rel = [[Double]](repeating: [Double](repeating: .nan, count: n), count: 2)
        var abs_ = rel
        for f in 0..<n where h[f].isFinite && h[f] > 1 {
            let vr = s.velocity(.root, f)
            if let vr { rootSpeed[f] = vr.length / h[f] }
            for side in Side.allCases {
                guard let vw = s.velocity(.wrist(side), f) else { continue }
                abs_[Self.idx(side)][f] = vw.length / h[f]
                if let vr { rel[Self.idx(side)][f] = (vw - vr).length / h[f] }
            }
        }
        self.rootSpeed = rootSpeed
        wristSpeedRel = rel
        wristSpeedAbs = abs_

        // --- Widths (relative to the expected torso length at this scale).
        var sw = [Double](repeating: .nan, count: n), hw = sw, tilt = sw
        for f in 0..<n where h[f].isFinite && h[f] > 1 {
            let torso = h[f] * BodyModel.torsoRatio
            // Horizontal extent only: turning about the vertical axis shortens the line sideways,
            // while perspective (a raised camera) tilts it, which should not count as width.
            if let a = s.point(.leftShoulder, f), let b = s.point(.rightShoulder, f) { sw[f] = abs(a.x - b.x) / torso }
            if let a = s.point(.leftHip, f), let b = s.point(.rightHip, f) { hw[f] = abs(a.x - b.x) / torso }
            if let a = s.point(.root, f), let b = s.point(.neck, f) { tilt[f] = Angle.fromVertical(b - a) }
        }
        shoulderWidth = sw
        hipWidth = hw
        trunkTilt = tilt
        let widest = Stats.percentile(sw, 97) ?? BodyModel.shoulderToTorso
        trueShoulderWidth = max(widest, 0.85 * BodyModel.shoulderToTorso)
        widestShoulders = widest
        trueHipWidth = max(Stats.percentile(hw, 97) ?? BodyModel.hipToTorso, 0.95 * BodyModel.hipToTorso)      // hardly differs between people

        // --- Leg extension: how high the hips are above the feet, relative to standing upright. A foot nearer to the
        // camera is lower in the picture and one further away higher, so with both on the ground the middle counts; a foot
        // much higher than the other is in the air.
        var rootH = [Double](repeating: .nan, count: n)
        for f in 0..<n where h[f] > 1 {
            guard let p = s.point(.root, f) else { continue }
            let ankles = Side.allCases.compactMap { s.point(.ankle($0), f)?.y }
            guard let low = ankles.max(), let high = ankles.min() else { continue }
            rootH[f] = ((low - high < Self.stepInPicture * h[f] ? (low + high) / 2 : low) - p.y) / h[f] + BodyModel.ankleHeightRatio
        }
        let standing = (Stats.percentile(rootH, 90) ?? BodyModel.standingHips).clamped(to: 0.94 * BodyModel.standingHips...1.04 * BodyModel.standingHips)
        legExtension = rootH.map { $0 / standing }

        // --- Segment lengths: the longest projection seen is close to the true length.
        var ua: [Double] = [], fa: [Double] = []
        for side in Side.allCases {
            var u: [Double] = [], l: [Double] = []
            for f in 0..<n where h[f].isFinite && h[f] > 1 {
                if let a = s.point(.shoulder(side), f), let b = s.point(.elbow(side), f) { u.append(a.distance(to: b) / h[f]) }
                if let a = s.point(.elbow(side), f), let b = s.point(.wrist(side), f) { l.append(a.distance(to: b) / h[f]) }
            }
            ua.append(min(1.3 * BodyModel.upperArmRatio, max(Stats.percentile(u, 95) ?? BodyModel.upperArmRatio, 0.8 * BodyModel.upperArmRatio)))
            fa.append(min(1.3 * BodyModel.forearmRatio, max(Stats.percentile(l, 95) ?? BodyModel.forearmRatio, 0.8 * BodyModel.forearmRatio)))
        }
        upperArm = ua
        forearm = fa
    }
}
