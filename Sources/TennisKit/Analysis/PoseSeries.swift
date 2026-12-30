import Foundation

/// The main player's landmarks over time, cleaned (outliers removed, short gaps interpolated),
/// smoothed with a zero-lag Butterworth filter, and differentiated to velocities.
public struct PoseSeries: Sendable {
    public let times: [Double]
    public let sampleRate: Double
    /// [joint][frame] pixel coordinates, NaN where unknown.
    public private(set) var px: [[Double]]
    public private(set) var py: [[Double]]
    public private(set) var vx: [[Double]]
    public private(set) var vy: [[Double]]
    /// Per-frame raw confidence (0 when the joint was missing in the raw detection).
    public let rawConfidence: [[Float]]
    /// The first pictures after each cut in the video: nothing is smoothed or measured across one.
    public let breaks: [Int]

    public var frameCount: Int { times.count }

    public init(frames: [Skeleton?], times: [Double], sampleRate: Double, editFrames: [Int] = []) {
        precondition(frames.count == times.count)
        self.times = times
        self.sampleRate = sampleRate
        let n = frames.count
        var px = [[Double]](repeating: [Double](repeating: .nan, count: n), count: Joint.count)
        var py = px
        var conf = [[Float]](repeating: [Float](repeating: 0, count: n), count: Joint.count)

        for (f, sk) in frames.enumerated() {
            guard let sk else { continue }
            for j in Joint.allCases {
                if let p = sk[j] {
                    px[j.rawValue][f] = p.x; py[j.rawValue][f] = p.y
                    conf[j.rawValue][f] = sk.confidence(j)
                }
            }
            // Derive neck/root when the detector omitted them.
            if sk[.neck] == nil, let n = sk.neckPoint { px[Joint.neck.rawValue][f] = n.x; py[Joint.neck.rawValue][f] = n.y }
            if sk[.root] == nil, let r = sk.rootPoint { px[Joint.root.rawValue][f] = r.x; py[Joint.root.rawValue][f] = r.y }
        }
        // Typical body size (px) for scale-aware outlier thresholds.
        var torso: [Double] = []
        for f in 0..<n {
            let nx = px[Joint.neck.rawValue][f], ny = py[Joint.neck.rawValue][f]
            let rx = px[Joint.root.rawValue][f], ry = py[Joint.root.rawValue][f]
            if nx.isFinite, rx.isFinite { torso.append(Vec2(nx, ny).distance(to: Vec2(rx, ry))) }
        }
        let bodyPx = (Stats.median(torso) ?? 100) / BodyModel.torsoRatio

        breaks = Set(Self.cuts(px: px, py: py, times: times, bodyPx: bodyPx)).union(editFrames.filter { $0 > 0 && $0 < n }).sorted()
        let parts = zip([0] + breaks, breaks + [n]).map { $0..<$1 }.filter { !$0.isEmpty }
        Self.joinHands(&px, &py, &conf, parts: parts, longest: Int((0.4 * sampleRate).rounded()), near: 0.15 * bodyPx)
        rawConfidence = conf

        let maxGap = max(2, Int((0.25 * sampleRate).rounded()))
        let fastJoints: Set<Joint> = [.leftWrist, .rightWrist, .leftElbow, .rightElbow]
        let fastCut = min(12, 0.3 * sampleRate), slowCut = min(7, 0.22 * sampleRate)

        // The joints don't depend on each other: all of them at the same time.
        let rawX = px, rawY = py
        var done = [(x: [Double], y: [Double], vx: [Double], vy: [Double])](repeating: ([], [], [], []), count: Joint.count)
        done.withUnsafeMutableBufferPointer { done in
            nonisolated(unsafe) let done = done
            DispatchQueue.concurrentPerform(iterations: Joint.count) { i in
                let isFast = Joint(rawValue: i).map(fastJoints.contains) ?? false
                var out = (x: [Double](), y: [Double](), vx: [Double](), vy: [Double]())
                for part in parts {
                    var x = Array(rawX[i][part]), y = Array(rawY[i][part])
                    let t = Array(times[part])
                    Self.removeOutliers(&x, &y, halfWindow: 3, minTolerance: (isFast ? 0.12 : 0.07) * bodyPx)
                    x = Signal.fillGaps(x, maxGap: maxGap)
                    y = Signal.fillGaps(y, maxGap: maxGap)
                    x = Signal.lowPass(x, cutoff: isFast ? fastCut : slowCut, sampleRate: sampleRate)
                    y = Signal.lowPass(y, cutoff: isFast ? fastCut : slowCut, sampleRate: sampleRate)
                    out.x += x; out.y += y; out.vx += Signal.derivative(x, times: t); out.vy += Signal.derivative(y, times: t)
                }
                done[i] = out
            }
        }
        self.px = done.map(\.x); self.py = done.map(\.y); self.vx = done.map(\.vx); self.vy = done.map(\.vy)
    }

    /// On a two-handed stroke both hands are on one racket, right beside each other. In the fast part of the swing often only one of
    /// them is told apart: the other one is still beside it, if it was there before and is there again afterwards.
    static func joinHands(_ x: inout [[Double]], _ y: inout [[Double]], _ confidence: inout [[Float]], parts: [Range<Int>], longest: Int, near: Double) {
        for (lost, seen) in [(Joint.leftWrist.rawValue, Joint.rightWrist.rawValue), (Joint.rightWrist.rawValue, Joint.leftWrist.rawValue)] {
            func apart(_ f: Int) -> Vec2 { Vec2(x[lost][f] - x[seen][f], y[lost][f] - y[seen][f]) }
            for part in parts {
                var f = part.lowerBound + 1
                while f < part.upperBound {
                    guard x[lost][f].isNaN, x[lost][f - 1].isFinite else { f += 1; continue }
                    let first = f
                    while f < part.upperBound, x[lost][f].isNaN { f += 1 }
                    guard f < part.upperBound, f - first <= longest else { continue }
                    let before = apart(first - 1), after = apart(f), there = (first..<f).filter { x[seen][$0].isFinite }
                    guard before.isFinite, after.isFinite, before.length < near, after.length < near, 2 * there.count > f - first else { continue }
                    for k in there {
                        let q = Double(k - first + 1) / Double(f - first + 1), off = before * (1 - q) + after * q
                        x[lost][k] = x[seen][k] + off.x; y[lost][k] = y[seen][k] + off.y
                        confidence[lost][k] = 0.6 * confidence[seen][k]
                    }
                }
            }
        }
    }

    /// Where the video was cut: from one picture to the next the whole trunk is somewhere else, and it stays there.
    static func cuts(px: [[Double]], py: [[Double]], times: [Double], bodyPx: Double) -> [Int] {
        let n = times.count
        guard bodyPx > 1, n > 8 else { return [] }
        func trunk(_ f: Int) -> Vec2? {
            let a = Vec2(px[Joint.neck.rawValue][f], py[Joint.neck.rawValue][f]), b = Vec2(px[Joint.root.rawValue][f], py[Joint.root.rawValue][f])
            return a.isFinite && b.isFinite ? Vec2.midpoint(a, b) : nil
        }
        func middle(_ range: Range<Int>) -> Vec2? {
            let p = range.clamped(to: 0..<n).compactMap(trunk)
            guard p.count >= 2, let x = Stats.median(p.map(\.x)), let y = Stats.median(p.map(\.y)) else { return nil }
            return Vec2(x, y)
        }
        var out: [Int] = [], last: (frame: Int, place: Vec2)? = nil
        for f in 0..<n {
            guard let p = trunk(f) else { continue }
            defer { last = (f, p) }
            // Nobody runs faster than about 5 body heights a second.
            guard let l = last, case let dt = times[f] - times[l.frame], dt <= 0.15, p.distance(to: l.place) > (0.2 + 5 * dt) * bodyPx,
                  let before = middle((l.frame - 4)..<(l.frame + 1)), let after = middle(f..<(f + 5)), after.distance(to: before) > 0.2 * bodyPx else { continue }
            out.append(f)
        }
        return out
    }

    /// 2D Hampel filter: drops samples that jump away from the median of their neighbours.
    static func removeOutliers(_ x: inout [Double], _ y: inout [Double], halfWindow k: Int, minTolerance: Double) {
        let n = x.count
        let ox = x, oy = y
        var nx: [Double] = [], ny: [Double] = []
        for i in 0..<n where ox[i].isFinite && oy[i].isFinite {
            nx.removeAll(keepingCapacity: true); ny.removeAll(keepingCapacity: true)
            for j in max(0, i - k)...min(n - 1, i + k) where j != i && ox[j].isFinite && oy[j].isFinite {
                nx.append(ox[j]); ny.append(oy[j])
            }
            guard nx.count >= 3, let mx = Stats.median(nx), let my = Stats.median(ny) else { continue }
            let center = Vec2(mx, my)
            let spread = zip(nx, ny).map { Vec2($0, $1).distance(to: center) }
            let sigma = Stats.median(spread) ?? 0
            let tol = max(3.5 * sigma, minTolerance)
            if Vec2(ox[i], oy[i]).distance(to: center) > tol { x[i] = .nan; y[i] = .nan }
        }
    }

    @inlinable public func point(_ j: Joint, _ f: Int) -> Vec2? {
        guard f >= 0, f < times.count else { return nil }
        let x = px[j.rawValue][f], y = py[j.rawValue][f]
        return (x.isFinite && y.isFinite) ? Vec2(x, y) : nil
    }

    @inlinable public func velocity(_ j: Joint, _ f: Int) -> Vec2? {
        guard f >= 0, f < times.count else { return nil }
        let x = vx[j.rawValue][f], y = vy[j.rawValue][f]
        return (x.isFinite && y.isFinite) ? Vec2(x, y) : nil
    }

    /// The smoothed skeleton at a frame (confidence 0 where unknown).
    public func skeleton(at f: Int) -> Skeleton {
        var s = Skeleton()
        for j in Joint.allCases {
            if let p = point(j, f) {
                let c = rawConfidence[j.rawValue][f]
                s.set(j, p, confidence: c > 0 ? c : 0.3)   // interpolated points get a modest confidence
            }
        }
        return s
    }

    /// Nearest frame index for a time (binary search).
    public func frame(at time: Double) -> Int {
        guard !times.isEmpty else { return 0 }
        var lo = 0, hi = times.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if times[mid] < time { lo = mid + 1 } else { hi = mid }
        }
        if lo > 0 && abs(times[lo - 1] - time) < abs(times[lo] - time) { return lo - 1 }
        return lo
    }

    public func frames(from t0: Double, to t1: Double) -> ClosedRange<Int> {
        let a = frame(at: t0), b = frame(at: t1)
        return min(a, b)...max(a, b)
    }
}

/// Average adult body proportions (fractions of standing height), after Drillis & Contini / Winter.
/// Used to convert pixels into body heights and, with the player's height, into metres.
public enum BodyModel {
    /// Neck (mid-shoulder) to root (mid-hip) distance.
    public static let torsoRatio = 0.29
    /// Thigh + shank (hip joint to ankle joint).
    public static let legRatio = 0.49
    public static let upperArmRatio = 0.186
    public static let forearmRatio = 0.146
    /// Shoulder-joint width relative to torso length when seen square-on.
    public static let shoulderToTorso = 0.72
    /// Hip-joint width relative to torso length when seen square-on.
    public static let hipToTorso = 0.40
    /// Height of the hips' centre above the ground, standing upright.
    public static let standingHips = 0.53
    /// Ankle joint height above the ground.
    public static let ankleHeightRatio = 0.039
    public static let defaultHeightMeters = 1.75
}

/// The player's apparent standing height in pixels, from raw skeletons.
public enum BodyScale {
    /// Per frame: the larger of the torso-based and leg-based estimates (each can only look too short,
    /// never too long), smoothed over a second. NaN where nothing usable was detected.
    public static func estimate(_ frames: [Skeleton?], sampleRate: Double) -> [Double] {
        var est = frames.map { sk -> Double in
            guard let sk else { return .nan }
            var e = -Double.infinity
            if let a = sk.neckPoint, let b = sk.rootPoint { e = max(e, a.distance(to: b) / BodyModel.torsoRatio) }
            for side in Side.allCases {
                if let h = sk[.hip(side)], let k = sk[.knee(side)], let a = sk[.ankle(side)] {
                    e = max(e, (h.distance(to: k) + k.distance(to: a)) / BodyModel.legRatio)
                }
            }
            return e.isFinite && e > 0 ? e : .nan
        }
        est = Signal.runningPercentile(est, halfWindow: max(2, Int((0.5 * sampleRate).rounded())), percentile: 75)
        return Signal.fillGaps(est, maxGap: Int(2 * sampleRate))
    }

    /// The player's standing height in the picture for every frame of a smoothed series: the ruler that
    /// turns pixels into metres, so everything measured in metres depends on it.
    ///
    /// Torso and legs each give an estimate that is too short when they lean towards or away from the
    /// camera, and the torso looks too long while an arm is raised (the shoulders come up). But with the
    /// camera standing still, a person's height in the picture depends only on how far away they are,
    /// and so does the row their feet are in: height = a + b · row. Fitting that line over the whole clip
    /// averages the postures out. If the points don't lie on a line (the camera pans or zooms), a local
    /// estimate is used instead.
    static func standingHeight(_ s: PoseSeries, feetRow: [Double]) -> [Double] {
        let n = s.frameCount, fs = s.sampleRate
        var est = [Double](repeating: .nan, count: n)
        for f in 0..<n {
            var e = -Double.infinity
            for side in Side.allCases {
                if let h = s.point(.hip(side), f), let k = s.point(.knee(side), f), let a = s.point(.ankle(side), f) {
                    e = max(e, (h.distance(to: k) + k.distance(to: a)) / BodyModel.legRatio)
                }
            }
            if let a = s.point(.neck, f), let b = s.point(.root, f) {
                let armUp = Side.allCases.contains { side in
                    [Joint.elbow(side), .wrist(side)].contains { (s.point($0, f)?.y ?? .infinity) < a.y }
                }
                // Even with the arms down the shoulder points wander more than the leg joints do, and
                // people's torsos differ more than their legs: trust them a little less.
                if !armUp || !e.isFinite { e = max(e, (e.isFinite ? 0.97 : 1) * a.distance(to: b) / BodyModel.torsoRatio) }
            }
            if e.isFinite && e > 0 { est[f] = e }
        }
        var local = Signal.runningPercentile(est, halfWindow: max(2, Int((0.5 * fs).rounded())), percentile: 75)
        local = Signal.fillGaps(local, maxGap: Int(2 * fs))
        local = Signal.lowPass(local, cutoff: 1.0, sampleRate: fs)

        let usable = (0..<n).filter { est[$0].isFinite && feetRow[$0].isFinite }
        guard usable.count >= 30, Double(usable.count) >= 0.5 * Double(est.filter(\.isFinite).count) else { return local }
        let sample = stride(from: 0, to: usable.count, by: max(1, usable.count / 1500)).map { usable[$0] }
        guard let typical = Stats.median(sample.map { est[$0] }), let line = heightLine(rows: sample.map { feetRow[$0] }, heights: sample.map { est[$0] }),
              let misfit = Stats.median(sample.map { abs(est[$0] - line.a - line.b * feetRow[$0]) }), misfit < 0.10 * typical else { return local }
        return (0..<n).map { f in
            guard local[f].isFinite else { return .nan }
            let h = line.a + line.b * feetRow[f]
            return h.isFinite && abs(h - local[f]) < 0.35 * local[f] ? h : local[f]
        }
    }

    /// Fits height = a + b · row through the upper middle of the points (most postures look too short).
    /// b is the player's height divided by the camera's (≈ 1 for a camera held at head height), which
    /// helps when the player hardly changes distance.
    static func heightLine(rows: [Double], heights: [Double]) -> (a: Double, b: Double)? {
        guard rows.count == heights.count, rows.count >= 10, let center = Stats.mean(rows), let typical = Stats.median(heights), typical > 1 else { return nil }
        let quantile = 0.65, usualSlope = 1.0, slopeSpread = 1.0
        // Neighbouring frames are not independent evidence: count about 1 in 20.
        let trust = 0.05 / (0.04 * typical)
        var a = typical, b = usualSlope
        for _ in 0..<40 {
            var sw = 0.0, sx = 0.0, sxx = 0.0, sy = 0.0, sxy = 0.0
            for (row, h) in zip(rows, heights) {
                let x = row - center, r = h - a - b * x
                let w = trust * (r > 0 ? quantile : 1 - quantile) / max(abs(r), 0.002 * typical)
                sw += w; sx += w * x; sxx += w * x * x; sy += w * h; sxy += w * x * h
            }
            let prior = 0.5 / (slopeSpread * slopeSpread)
            sxx += prior; sxy += prior * usualSlope
            let det = sw * sxx - sx * sx
            guard abs(det) > 1e-12 else { return nil }
            let na = (sxx * sy - sx * sxy) / det, nb = (sw * sxy - sx * sy) / det
            let moved = abs(na - a) + abs(nb - b)
            a = na; b = nb
            if moved < 1e-4 * typical { break }
        }
        return (a - b * center, b)
    }
}
