import Foundation

/// The ball's free flight in a serve, from the tossing hand up and down to the racket.
///
/// Between hand and racket only gravity acts on the ball, so in the picture its height follows a parabola.
/// Fitting that curve gives the highest point and the moment of release more precisely than any single
/// sighting, and bridges the frames in which the ball hangs almost still (and is hard to see) or is higher
/// than the picture. It also carries a rough ruler with it: everything falls at 9.81 m/s², so how fast the ball
/// falls in pixels tells how many pixels a metre has.
public struct TossFlight: Sendable, Hashable {
    public var hand: Side
    /// Real times, s.
    public var releaseTime: Double
    /// False if the video begins with the ball already in the air: `releaseTime` is then only when it was first seen.
    public var releaseSeen = true
    public var peakTime: Double
    /// When the ball leaves the curve, because it was hit.
    public var contactTime: Double
    /// How fast the ball falls in the picture, px/s², and the standard error of that number.
    public var gravity: Double
    public var gravityError: Double
    /// Highest point, px.
    public var peak: Vec2
    /// Sideways speed in the picture, px/s.
    public var drift: Double
    /// Typical distance of the sightings from the curve, px, and the time they span, s.
    public var scatter: Double
    public var seenFor: Double
    /// Both the rise and the fall were seen.
    public var complete: Bool

    public func position(at t: Double) -> Vec2 {
        let dt = t - peakTime
        return Vec2(peak.x + drift * dt, peak.y + 0.5 * gravity * dt * dt)
    }

    /// The player's height in metres, if the ball falls at 9.81 m/s². A camera tilted up or down distorts this by
    /// about 1% per degree, so it can only tell whether the assumed height and playback speed are plausible.
    /// - Parameters:
    ///   - heightPx: the player's height in the picture, px.
    ///   - nearer: how many times nearer to the camera the player is than the ball (≈ 0.95 from behind).
    public func playerHeight(heightPx: Double, nearer: Double) -> Double {
        // Air slows the ball on the way up and carries it on the way down; on balance it falls 1% faster.
        1.01 * BallPhysics.gravity * heightPx * nearer / gravity
    }
    /// Good enough to measure the player with.
    public var isRuler: Bool { complete && seenFor >= 0.45 && gravity > 0 && gravityError < 0.025 * gravity }
}

extension BallContacts {

    /// Follows the toss of a serve that is hit at `contact` (real time, s).
    ///
    /// Many videos don't show the top of the toss, because it is higher than the picture. The ball then
    /// disappears and comes back, but both halves lie on one parabola that starts at the hand and ends at the racket.
    /// - Parameters:
    ///   - contact: when it was hit. Without `hit` a rough idea (from the hand) is enough: the ball itself then shows it.
    ///   - hit: where the racket met the ball, if its flight after the hit showed that.
    public static func tossFlight(before contact: Double, hit: Vec2? = nil, tracks: [BallTrack], kin: Kinematics) -> TossFlight? {
        // A ball that rises and falls on one curve which ends at the racket was tossed, even if the hand is found a little off.
        for (reach, needsFall) in [(0.2, false), (0.35, true)] {
            var best: TossFlight? = nil
            for (k, t) in tracks.enumerated() {
                guard let rise = rise(of: t, before: contact, kin: kin, reach: reach),
                      let flight = follow(track: k, rise: rise, contact: contact, hit: hit, tracks: tracks, kin: kin),
                      flight.complete || !needsFall else { continue }
                if best == nil || flight.seenFor > best!.seenFor { best = flight }
            }
            if let best { return best }
        }
        return nil
    }

    /// Finds the part of a ball track that leaves a hand and rises above the head.
    /// - Parameter reach: how far (body heights) the hand may be from where the ball seems to come from.
    static func rise(of t: BallTrack, before contact: Double, kin: Kinematics, reach: Double = 0.2) -> (hand: Side, start: Int, top: Int, peakHeight: Double)? {
        guard let first = t.times.first, first < contact else { return nil }
        let idx = t.times.indices.filter { t.times[$0] >= contact - 2.0 && t.times[$0] <= contact + 0.02 }
        guard idx.count >= 5, let top = idx.min(by: { t.points[$0].y < t.points[$1].y }) else { return nil }
        guard let ft = nearestFrame(kin, t.times[top]), kin.heightPx[ft] > 1, kin.groundY[ft].isFinite else { return nil }
        let peak = (kin.groundY[ft] - t.points[top].y) / kin.heightPx[ft]
        guard peak > 1.1 else { return nil }
        // Follow the rise back to where it started: near a hand, clearly lower than the peak.
        for i in idx.reversed() where i <= top {
            guard let f = nearestFrame(kin, t.times[i]), kin.heightPx[f] > 1, kin.groundY[f].isFinite else { continue }
            let h = kin.heightPx[f]
            guard (t.points[i].y - t.points[top].y) / h > 0.3 else { continue }
            var near: (Side, Double)? = nil
            for side in Side.allCases {
                guard let w = kin.series.point(.wrist(side), f) else { continue }
                let d = w.distance(to: t.points[i]) / h
                if d < 0.3, near == nil || d < near!.1 { near = (side, d) }
            }
            if let near { return (near.0, i, top, peak) }
        }
        // In front of a busy background the ball is often made out only a moment after it has left the hand. Its way back
        // leads there all the same.
        guard top - idx[0] >= 3, let f0 = nearestFrame(kin, t.times[idx[0]]), kin.heightPx[f0] > 1 else { return nil }
        let h = kin.heightPx[f0], start = idx[0], dt = t.times[start + 3] - t.times[start]
        let gravity = Vec2(0, BallPhysics.gravity * h / BodyModel.defaultHeightMeters)
        let speed = (t.points[start + 3] - t.points[start]) / max(1e-3, dt) - gravity * (dt / 2)
        guard speed.y < -h else { return nil }
        var nearest: (side: Side, distance: Double)? = nil
        for back in stride(from: 0, through: 0.25, by: 1 / kin.sampleRate) {
            let ball = t.points[start] - speed * back + gravity * (back * back / 2)
            // If the video begins with the ball in the air, the hand is still about where it let go.
            let f = kin.series.frame(at: max(kin.times[0], t.times[start] - back))
            for side in Side.allCases {
                guard let palm = palm(side, f, kin: kin) ?? (f < 2 ? palm(side, f + 1, kin: kin) : nil) else { continue }
                let d = palm.distance(to: ball) / h
                if d < reach, d < nearest?.distance ?? .infinity { nearest = (side, d) }
            }
        }
        return nearest.map { ($0.side, start, top, peak) }
    }

    private static func follow(track k: Int, rise: (hand: Side, start: Int, top: Int, peakHeight: Double), contact: Double, hit: Vec2?,
                               tracks: [BallTrack], kin: Kinematics) -> TossFlight? {
        let origin = tracks[k].times[rise.start]
        let f0 = kin.series.frame(at: origin), h = kin.heightPx[f0]
        guard h.isFinite, h > 1, contact - origin > 0.15 else { return nil }
        // What is known beforehand: roughly how fast things fall in this picture (for an adult), and where the
        // toss ends: at the racket, about 0.27 body heights above the higher hand.
        let usual = BallPhysics.gravity * h / BodyModel.defaultHeightMeters
        let fc = kin.series.frame(at: contact)
        let reach = Side.allCases.compactMap { kin.series.point(.wrist($0), fc) }.min { $0.y < $1.y }.map { Vec2($0.x, $0.y - 0.27 * h) }
        let end: (p: Vec2, spread: Double)? = hit.map { ($0, 0.05 * h) } ?? reach.map { ($0, 0.15 * h) }

        /// Least squares for x = a + b·t and y = c + d·t + e·t², t counted from `origin`; optionally with what is known beforehand.
        typealias Curve = (x: [Double], y: [Double], scatter: Double, error: Double)
        func fit(_ p: [(t: Double, p: Vec2)], known: Bool) -> Curve? {
            guard p.count >= 5 else { return nil }
            var m = [[Double]](repeating: [Double](repeating: 0, count: 3), count: 3), ry = [0.0, 0, 0]
            var s0 = 0.0, s1 = 0.0, s2 = 0.0, x0 = 0.0, x1 = 0.0
            func add(_ t: Double, _ q: Vec2, _ w: Double) {
                let row = [1, t, t * t]
                for a in 0..<3 { for b in 0..<3 { m[a][b] += w * row[a] * row[b] }; ry[a] += w * row[a] * q.y }
                s0 += w; s1 += w * t; s2 += w * t * t; x0 += w * q.x; x1 += w * t * q.x
            }
            let spread = 0.008 * h                                  // of a single sighting
            for q in p { add(q.t - origin, q.p, 1) }
            if known {
                if let end { add(contact - origin, end.p, pow(spread / end.spread, 2)) }
                let w = pow(spread / (0.25 * usual / 2), 2)
                m[2][2] += w; ry[2] += w * usual / 2
            }
            let det = s0 * s2 - s1 * s1
            guard let y = LinearAlgebra.solve(m, ry), let unit = LinearAlgebra.solve(m, [0, 0, 1]), abs(det) > 1e-12 else { return nil }
            let x = [(s2 * x0 - s1 * x1) / det, (s0 * x1 - s1 * x0) / det]
            let sum = p.reduce(0.0) { $0 + pow($1.p.y - (y[0] + y[1] * ($1.t - origin) + y[2] * pow($1.t - origin, 2)), 2) }
            let scatter = (sum / Double(max(1, p.count - 3))).squareRoot()
            return (x, y, scatter, 2 * scatter * max(0, unit[2]).squareRoot())
        }
        func distance(_ f: Curve, _ t: Double, _ p: Vec2) -> Double {
            let t = t - origin
            return Vec2(f.x[0] + f.x[1] * t, f.y[0] + f.y[1] * t + f.y[2] * t * t).distance(to: p)
        }

        // Start with the rise that was seen, then take in every sighting on the same curve.
        let until = hit == nil ? contact - 0.05 : contact - 0.01
        let all = tracks.flatMap { t in t.times.indices.map { (t: t.times[$0], p: t.points[$0]) } }.sorted { $0.t < $1.t }
        let sightings = all.filter { $0.t >= origin - 0.3 && $0.t <= until }
        let own = tracks[k]
        var used = own.times.indices.filter { $0 >= rise.start && own.times[$0] <= until }.map { (t: own.times[$0], p: own.points[$0]) }
        guard var curve = fit(used, known: true) else { return nil }
        // The fall may be a track of its own. From the rise alone it can't be said exactly where the ball comes down again,
        // but both lie on one parabola, with the ball falling about as fast as things do.
        let risen = used
        var scatter = 0.012 * h
        for (j, t) in tracks.enumerated() where j != k {
            let fall = t.times.indices.filter { t.times[$0] > risen[risen.count - 1].t && t.times[$0] <= until }.map { (t: t.times[$0], p: t.points[$0]) }
            guard fall.count >= 4, let whole = fit(risen + fall, known: false), whole.scatter < scatter,
                  2 * whole.y[2] > 0.75 * usual, 2 * whole.y[2] < 1.4 * usual,
                  (risen + fall).allSatisfy({ distance(whole, $0.t, $0.p) < 0.05 * h }) else { continue }
            (curve, scatter, used) = (whole, whole.scatter, risen + fall)
        }
        for round in 0..<5 {
            let tolerance = round == 0 ? 0.08 * h : max(0.015 * h, 3 * curve.scatter)
            used = sightings.filter { distance(curve, $0.t, $0.p) <= tolerance }
            // Once both the rise and the fall have been seen, they speak for themselves.
            let turn = origin - curve.y[1] / (2 * curve.y[2])
            let complete = used.filter { $0.t < turn - 0.08 }.count >= 4 && used.filter { $0.t > turn + 0.08 }.count >= 4
            guard let next = fit(used, known: !complete) else { return nil }
            curve = next
        }
        let g = 2 * curve.y[2]
        guard g > 0.7 * usual, g < 1.6 * usual, curve.scatter < 0.03 * h else { return nil }
        let peakAt = -curve.y[1] / g
        let peak = Vec2(curve.x[0] + curve.x[1] * peakAt, curve.y[0] + curve.y[1] * peakAt + 0.5 * g * peakAt * peakAt)
        let turn = origin + peakAt
        // The hit is where the ball stops following the curve.
        var struck = contact
        if hit == nil {
            let off = max(0.02 * h, 3 * curve.scatter)
            var last = until
            for q in all where q.t > until && q.t < contact + 0.1 {
                let d = distance(curve, q.t, q.p)
                if d <= off { last = q.t } else if d < 0.6 * h {
                    if q.t > last, !all.contains(where: { $0.t == q.t && distance(curve, $0.t, $0.p) <= off }) { struck = 0.5 * (last + min(q.t, last + 0.04)); break }
                }
            }
            if struck == contact, last > contact { struck = last }
        }
        var flight = TossFlight(hand: rise.hand, releaseTime: origin, peakTime: turn, contactTime: struck, gravity: g,
                                gravityError: curve.error, peak: peak, drift: curve.x[1], scatter: curve.scatter,
                                seenFor: (used.map(\.t).max() ?? 0) - (used.map(\.t).min() ?? 0),
                                complete: used.contains { $0.t < turn - 0.1 } && used.contains { $0.t > turn + 0.1 })
        guard turn > origin - 0.1, turn < contact + 0.1 else { return nil }
        if let hit, flight.position(at: contact).distance(to: hit) > 0.3 * h { return nil }

        // Release: where the curve, followed back in time, meets the hand. (The ball rests in the palm, a
        // little beyond the wrist. Before the release the hand is slower than the curve, after it too.)
        let firstSeen = used.map(\.t).min() ?? origin
        var best: (t: Double, d: Double)? = nil
        for f in kin.series.frames(from: max(firstSeen - 0.25, contact - 1.9), to: min(turn - 0.08, origin + 0.05)) {
            guard let palm = palm(rise.hand, f, kin: kin) else { continue }
            let d = palm.distance(to: flight.position(at: kin.times[f])) / h
            if best == nil || d < best!.d { best = (kin.times[f], d) }
        }
        if let best, best.d < 0.2 { flight.releaseTime = best.t } else {
            flight.releaseTime = min(firstSeen, origin)
            flight.releaseSeen = flight.releaseTime - kin.times[0] > 0.3
        }
        return flight
    }

    /// Where a hand holds a ball: a little beyond the wrist, in line with the forearm.
    static func palm(_ side: Side, _ f: Int, kin: Kinematics) -> Vec2? {
        guard let w = kin.series.point(.wrist(side), f), kin.heightPx[f].isFinite else { return nil }
        guard let e = kin.series.point(.elbow(side), f) else { return w }
        return w + (w - e) * (0.08 / BodyModel.forearmRatio)
    }
}
