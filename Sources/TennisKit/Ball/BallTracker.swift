import Foundation

/// A linked sequence of ball detections.
public struct BallTrack: Codable, Sendable, Hashable {
    public var frames: [Int]
    public var points: [Vec2]
    public var times: [Double]
    /// How large the ball looked across its direction of flight (px; a ball flying away shrinks), and how clearly
    /// it stood out. Empty where that is not known.
    public var widths: [Double]
    public var scores: [Double]
    /// Where pieces of flight were put together (index of the first position after each joint): at bounces, at soft
    /// hits, and where the ball was hidden for a moment.
    public var joints: [Int] = []

    public init(frames: [Int], points: [Vec2], times: [Double], widths: [Double] = [], scores: [Double] = []) {
        self.frames = frames
        self.points = points
        self.times = times
        self.widths = widths.count == frames.count ? widths : []
        self.scores = scores.count == frames.count ? scores : []
    }

    public var count: Int { frames.count }
    public var pathLength: Double {
        zip(points, points.dropFirst()).map { $0.distance(to: $1) }.reduce(0, +)
    }

    /// The positions with these indices as a track of their own.
    func part(_ idx: some Sequence<Int>) -> BallTrack {
        let idx = Array(idx)
        return BallTrack(frames: idx.map { frames[$0] }, points: idx.map { points[$0] }, times: idx.map { times[$0] },
                         widths: widths.isEmpty ? [] : idx.map { widths[$0] }, scores: scores.isEmpty ? [] : idx.map { scores[$0] })
    }

    static func + (a: BallTrack, b: BallTrack) -> BallTrack {
        var sum = BallTrack(frames: a.frames + b.frames, points: a.points + b.points, times: a.times + b.times,
                            widths: a.widths.isEmpty || b.widths.isEmpty ? [] : a.widths + b.widths,
                            scores: a.scores.isEmpty || b.scores.isEmpty ? [] : a.scores + b.scores)
        sum.joints = a.joints + [a.count] + b.joints.map { $0 + a.count }
        return sum
    }

    /// How fast the ball seems to grow (> 0: it comes closer) or shrink over some of its positions, as a share of its size per second.
    func growth(_ idx: some Sequence<Int>) -> Double? {
        guard !widths.isEmpty else { return nil }
        let idx = Array(idx).filter { widths[$0] > 0 }
        guard idx.count >= 4 else { return nil }
        return Stats.linearFit(x: idx.map { times[$0] }, y: idx.map { log(widths[$0]) })?.slope
    }
}

/// Turns per-frame ball candidates into flights.
///
/// Most candidates in a real video are not the ball, so nothing is decided from one frame to the next.
/// Every three detections that could be one ball in free flight start a trajectory, which is grown in
/// both directions as long as detections turn up where a ball would be. How well each one fits is weighed
/// against how likely something else would have been there by chance: next to a moving player, full of
/// false spots, a ball has to follow its path far more closely than in front of an empty fence. The
/// trajectories then compete for the detections, best supported first, and pieces that meet at a bounce
/// (or on both sides of a short gap) are joined. All limits are physical (seconds, share of the picture
/// per second), so a clip gives the same result at 60, 120 or 240 frames per second.
public enum BallTracker {

    /// Fastest ball worth following, in picture diagonals per second (a hard serve close to the camera).
    static let maxSpeed = 7.2

    static func frameRate(of times: [Double]) -> Double {
        let dts = zip(times, times.dropFirst()).map { $1 - $0 }.filter { $0 > 0 }
        return 1 / (Stats.median(dts) ?? (1.0 / 60))
    }

    /// - Parameters:
    ///   - player: the player, if known: spots that stay on the body (yellow shorts, a shoe, skin in
    ///     warm light) move smoothly too, but they are not the ball.
    ///   - motion: how the camera moved, if it did (the candidates are then given in the fixed picture), and the size of the picture.
    public static func track(candidates: [[BallCandidate]], times: [Double], frameDiagonal: Double, player: Kinematics? = nil,
                             motion: CameraMotion? = nil, picture: CGSize? = nil) -> [BallTrack] {
        let fps = frameRate(of: times)
        var all = select(grow(candidates: candidates, times: times, frameDiagonal: frameDiagonal, fps: fps))
        if let player { all.removeAll { isOnBody($0, kin: player) } }
        let flights = clearest(all.filter {
            isBallLike($0, frameDiagonal: frameDiagonal, fps: fps)
                && !isFixture($0, candidates: candidates, frameDiagonal: frameDiagonal, fps: fps, motion: motion, picture: picture)
        })
        // Too short to be trusted alone, but good enough to continue a flight (say, the last moments
        // after a bounce at the edge of the picture).
        let scraps = all.filter { t in
            !isBallLike(t, frameDiagonal: frameDiagonal, fps: fps) && t.count >= max(4, Int((0.06 * fps).rounded()))
                && Double(t.count) >= 0.8 * Double(t.frames[t.count - 1] - t.frames[0] + 1)
        }
        return join(flights, scraps: scraps, frameDiagonal: frameDiagonal, fps: fps)
    }

    /// A ball stands out about equally clearly throughout a video. Whatever is much paler than the best flights is
    /// something else: skin, a reflection, a leaf.
    static func clearest(_ tracks: [BallTrack]) -> [BallTrack] {
        let clarity = tracks.map { Stats.median($0.scores) }
        // The usual clarity, long ways counting more: what flickers somewhere doesn't get far.
        let ranked = zip(tracks, clarity).compactMap { t, c in c.map { (clarity: $0, weight: t.pathLength) } }.sorted { $0.clarity > $1.clarity }
        let total = ranked.reduce(0) { $0 + $1.weight }
        var sum = 0.0, usual: Double? = nil
        for r in ranked { sum += r.weight; if sum >= 0.25 * total { usual = r.clarity; break } }
        guard let usual else { return tracks }
        return zip(tracks, clarity).filter { $1 == nil || $1! >= 0.4 * usual }.map(\.0)
    }

    /// Does this track stay on the player's body all the time?
    static func isOnBody(_ t: BallTrack, kin: Kinematics) -> Bool {
        let distances = zip(t.times, t.points).compactMap { time, p -> Double? in
            let f = kin.series.frame(at: time)
            guard abs(kin.times[f] - time) < 0.1 else { return nil }
            return bodyDistance(p, f, kin: kin)
        }
        guard distances.count >= max(3, t.count / 2), let far = Stats.percentile(distances, 90) else { return false }
        return far < 0.13
    }

    /// Distance of a point from the player's trunk, arms, legs or head, in body heights.
    static func bodyDistance(_ p: Vec2, _ f: Int, kin: Kinematics) -> Double? {
        guard kin.heightPx[f].isFinite, kin.heightPx[f] > 1 else { return nil }
        var best = Double.infinity
        for (a, b) in limbs {
            guard let a = kin.series.point(a, f), let b = kin.series.point(b, f) else { continue }
            let ab = b - a, l = ab.dot(ab)
            let t = l > 0 ? ((p - a).dot(ab) / l).clamped(to: 0...1) : 0
            best = min(best, p.distance(to: a + ab * t))
        }
        return best.isFinite ? best / kin.heightPx[f] : nil
    }
    private static let limbs = Joint.bones + [(.neck, .root)]

    // MARK: Growing

    /// Where a ball in free flight will be, from its last few sightings: least squares for place, speed and
    /// acceleration, with a rough idea of how strongly a ball in flight can speed up or slow down in the picture.
    struct Prediction {
        var x: (Double, Double, Double) = (0, 0, 0), y: (Double, Double, Double) = (0, 0, 0)
        /// Covariance of (place, speed, acceleration).
        var c: (pp: Double, pv: Double, pa: Double, vv: Double, va: Double, aa: Double) = (0, 0, 0, 0, 0, 0)

        func position(after t: Double) -> Vec2 {
            Vec2(x.0 + x.1 * t + x.2 * t * t / 2, y.0 + y.1 * t + y.2 * t * t / 2)
        }
        func variance(after t: Double) -> Double {
            let a = t * t / 2
            return c.pp + 2 * t * c.pv + 2 * a * c.pa + t * t * c.vv + 2 * t * a * c.va + a * a * c.aa
        }
        var speed: Double { (x.1 * x.1 + y.1 * y.1).squareRoot() }

        /// - Parameters:
        ///   - noise: standard error of a sighting, px.
        ///   - bend: standard deviation of the acceleration expected beforehand, px/s².
        init?(_ points: [(t: Double, p: Vec2)], noise: Double, topSpeed: Double, bend: Double) {
            let w = 1 / (noise * noise)
            var m = (0.0, 0.0, 0.0, 0.0, 0.0, 0.0)          // pp pv pa vv va aa
            var rx = (0.0, 0.0, 0.0), ry = rx
            for (t, p) in points {
                let a = t * t / 2
                m.0 += w; m.1 += w * t; m.2 += w * a; m.3 += w * t * t; m.4 += w * t * a; m.5 += w * a * a
                rx.0 += w * p.x; rx.1 += w * t * p.x; rx.2 += w * a * p.x
                ry.0 += w * p.y; ry.1 += w * t * p.y; ry.2 += w * a * p.y
            }
            m.3 += 1 / (topSpeed * topSpeed); m.5 += 1 / (bend * bend)
            // Inverse of the symmetric matrix.
            let c0 = m.3 * m.5 - m.4 * m.4, c1 = m.2 * m.4 - m.1 * m.5, c2 = m.1 * m.4 - m.2 * m.3
            let det = m.0 * c0 + m.1 * c1 + m.2 * c2
            guard det.isFinite, abs(det) > 1e-30 else { return nil }
            c = (c0 / det, c1 / det, c2 / det, (m.0 * m.5 - m.2 * m.2) / det, (m.1 * m.2 - m.0 * m.4) / det, (m.0 * m.3 - m.1 * m.1) / det)
            func solve(_ r: (Double, Double, Double)) -> (Double, Double, Double) {
                (c.pp * r.0 + c.pv * r.1 + c.pa * r.2, c.pv * r.0 + c.vv * r.1 + c.va * r.2, c.pa * r.0 + c.va * r.1 + c.aa * r.2)
            }
            x = solve(rx); y = solve(ry)
        }
    }

    /// How far off a sighting can be: the detector's precision, plus a share of the way flown per frame (motion blur).
    static func noise(speed: Double, frameTime: Double, frameDiagonal: Double) -> Double {
        let still = max(0.8, 0.00055 * frameDiagonal), blur = 0.035 * speed * frameTime
        return (still * still + blur * blur).squareRoot()
    }

    /// How strongly the flight can bend in the picture: gravity close to the camera, and flying away a ball seems to
    /// slow down by a tenth or more in every frame.
    static func bend(speed: Double, frameDiagonal: Double) -> Double { 1.2 * frameDiagonal + 4.5 * speed }

    /// All smooth trajectories through the candidates (they may share detections), with how well supported each is.
    static func grow(candidates: [[BallCandidate]], times: [Double], frameDiagonal: Double, fps: Double) -> [(track: BallTrack, support: Double)] {
        let n = min(candidates.count, times.count)
        let step = max(1, Int((fps / 60).rounded()))           // starting detections are ~1/60 s apart
        let maxGap = max(3, Int((0.05 * fps).rounded()))       // frames a ball may go unseen
        guard n > 2 * step else { return [] }
        let topSpeed = maxSpeed * frameDiagonal
        let apart = max(4, 0.0035 * frameDiagonal)             // a start has to go somewhere

        struct Node: Hashable { var f: Int, c: Int }
        func point(_ k: Node) -> Vec2 { candidates[k.f][k.c].position }

        // How many candidates there usually are around each one (per px²): what chance alone would put there.
        let around = 0.05 * frameDiagonal, span = max(4, Int(0.12 * fps))
        let usual = Double(candidates.reduce(0) { $0 + $1.count }) / Double(n)
        let least = max(0.5, usual) / (0.43 * frameDiagonal * frameDiagonal)
        var density = candidates.map { [Double](repeating: 0, count: $0.count) }
        density.withUnsafeMutableBufferPointer { density in
            nonisolated(unsafe) let density = density
            DispatchQueue.concurrentPerform(iterations: n) { f in
                let window = max(0, f - span)...min(n - 1, f + span)
                for (i, c) in candidates[f].enumerated() {
                    var found = 0
                    for g in window where g != f { for o in candidates[g] where o.position.distance(to: c.position) < around { found += 1 } }
                    density[f][i] = max(least, Double(found) / Double(window.count - 1) / (.pi * around * around))
                }
            }
        }

        /// The last (or first) sightings of a trajectory as input for a prediction.
        func recent(_ nodes: [Node], forward: Bool) -> [(t: Double, p: Vec2)] {
            let end = forward ? nodes[nodes.count - 1] : nodes[0]
            var out: [(t: Double, p: Vec2)] = []
            var i = forward ? nodes.count - 1 : 0
            while i >= 0, i < nodes.count {
                let t = times[nodes[i].f] - times[end.f]
                if out.count >= 4, abs(t) > 0.13 { break }
                out.append((t, point(nodes[i])))
                i += forward ? -1 : 1
            }
            return out
        }
        func predict(_ nodes: [Node], forward: Bool) -> (next: Prediction, noise: Double)? {
            let seen = recent(nodes, forward: forward)
            guard seen.count >= 2 else { return nil }
            let speed = seen[0].p.distance(to: seen[1].p) / max(1e-4, abs(seen[1].t - seen[0].t))
            let e = noise(speed: speed, frameTime: 1 / fps, frameDiagonal: frameDiagonal)
            guard let p = Prediction(seen, noise: e, topSpeed: topSpeed, bend: bend(speed: speed, frameDiagonal: frameDiagonal)) else { return nil }
            return (p, e)
        }
        /// How usual the look of a candidate is for this ball: it keeps its colour and changes its size only slowly.
        func likeness(_ c: BallCandidate, _ nodes: [Node], forward: Bool) -> Double {
            let last = (forward ? nodes.suffix(5) : nodes.prefix(5)).map { candidates[$0.f][$0.c] }
            guard let score = Stats.median(last.map(\.score)), score > 0, c.score > 0 else { return 0 }
            var out = -0.5 * pow(log(c.score / score) / 0.6, 2)
            let sizes = last.compactMap(\.width)
            if let width = c.width, let usual = Stats.median(sizes), usual > 0 { out -= 0.5 * pow(log(width / usual) / 0.4, 2) }
            return max(-6, out)
        }
        /// What finding this candidate here says for a ball on this path, compared with chance (log odds).
        func gain(_ c: BallCandidate, density: Double, distance d: Double, variance: Double) -> Double {
            -d * d / (2 * variance) - log(2 * .pi * variance * density)
        }

        func extend(_ nodes: inout [Node], forward: Bool) -> Double {
            var missed = 0, total = 0.0, pending = 0.0
            guard var state = predict(nodes, forward: forward) else { return 0 }
            var from = forward ? nodes[nodes.count - 1].f : nodes[0].f
            var f = from
            while missed <= maxGap {
                f += forward ? 1 : -1
                guard f >= 0, f < n else { break }
                let dt = times[f] - times[from]
                let expected = state.next.position(after: dt), variance = state.next.variance(after: dt) + state.noise * state.noise
                let limit = 3.5 * variance.squareRoot()
                var best: (c: Int, gain: Double)? = nil
                for (c, cand) in candidates[f].enumerated() {
                    let d = cand.position.distance(to: expected)
                    guard d <= limit else { continue }
                    let g = gain(cand, density: density[f][c], distance: d, variance: variance) + likeness(cand, nodes, forward: forward)
                    // The longer nothing was seen, the clearer the next sighting has to be.
                    if g + pending > 0, best == nil || g > best!.gain { best = (c, g) }
                }
                if let best {
                    let node = Node(f: f, c: best.c)
                    if forward { nodes.append(node) } else { nodes.insert(node, at: 0) }
                    guard let next = predict(nodes, forward: forward) else { break }
                    state = next
                    from = f
                    missed = 0
                    total += best.gain + pending
                    pending = 0
                } else {
                    missed += 1
                    pending -= 1.5
                }
            }
            return total
        }

        var tracks: [(track: BallTrack, support: Double)] = []
        var memberships: [Node: [Int]] = [:]                   // detection -> trajectories through it

        // Starting triples: three detections in a row, or with one frame missed in between.
        for f in 0..<(n - 2 * step) {
            for (i, a) in candidates[f].enumerated() {
                for (g, h) in [(f + step, f + 2 * step), (f + step, f + 3 * step), (f + 2 * step, f + 3 * step)] where h < n {
                    let dt1 = times[g] - times[f], dt2 = times[h] - times[g]
                    guard dt1 > 0, dt2 > 0 else { continue }
                    for (j, b) in candidates[g].enumerated() {
                        let v = (b.position - a.position) / dt1
                        guard v.length <= topSpeed else { continue }
                        let expected = b.position + v * dt2
                        let e = noise(speed: v.length, frameTime: 1 / fps, frameDiagonal: frameDiagonal), r = dt2 / dt1
                        let accel = bend(speed: v.length, frameDiagonal: frameDiagonal) * dt2 * (dt1 + dt2) / 2
                        let variance = e * e * (1 + (1 + r) * (1 + r) + r * r) + accel * accel
                        for (k, c) in candidates[h].enumerated() {
                            let d = c.position.distance(to: expected)
                            guard d <= 3 * variance.squareRoot(), c.position.distance(to: a.position) >= 2 * apart else { continue }
                            let seed = [Node(f: f, c: i), Node(f: g, c: j), Node(f: h, c: k)]
                            // Already part of a trajectory: growing it again would give the same one.
                            if let m0 = memberships[seed[0]], let m1 = memberships[seed[1]], let m2 = memberships[seed[2]],
                               m0.contains(where: { m1.contains($0) && m2.contains($0) }) { continue }
                            var nodes = seed
                            if step > 1 { nodes = fill(seed) }
                            var support = gain(c, density: density[h][k], distance: d, variance: variance) + likeness(c, Array(seed.prefix(2)), forward: true)
                            support += extend(&nodes, forward: true)
                            support += extend(&nodes, forward: false)
                            guard nodes.count >= 3 else { continue }
                            for node in nodes { memberships[node, default: []].append(tracks.count) }
                            let found = nodes.map { candidates[$0.f][$0.c] }
                            tracks.append((BallTrack(frames: nodes.map(\.f), points: found.map(\.position), times: nodes.map { times[$0.f] },
                                                     widths: found.compactMap(\.width), scores: found.map(\.score)), support))
                        }
                    }
                }
            }
        }

        /// At high frame rates, adds the detections between the starting ones.
        func fill(_ seed: [Node]) -> [Node] {
            var out: [Node] = []
            for (a, b) in zip(seed, seed.dropFirst()) {
                out.append(a)
                let pa = point(a), pb = point(b), span = times[b.f] - times[a.f]
                for f in (a.f + 1)..<b.f {
                    let expected = pa + (pb - pa) * ((times[f] - times[a.f]) / span)
                    let near = candidates[f].enumerated().map { ($0.offset, $0.element.position.distance(to: expected)) }.min { $0.1 < $1.1 }
                    if let near, near.1 <= 0.003 * frameDiagonal { out.append(Node(f: f, c: near.0)) }
                }
            }
            out.append(seed[2])
            return out
        }
        return tracks
    }

    // MARK: Choosing

    /// Lets trajectories compete for detections: the best-supported one gets them, the others keep
    /// what is left of theirs if that is still most of it.
    static func select(_ tracks: [(track: BallTrack, support: Double)]) -> [BallTrack] {
        struct Spot: Hashable { var f: Int; var x: Double; var y: Double }
        var taken = Set<Spot>()
        var out: [BallTrack] = []
        for (t, _) in tracks.filter({ $0.support > 6 }).sorted(by: { $0.support > $1.support }) {
            let free = t.frames.indices.filter { !taken.contains(Spot(f: t.frames[$0], x: t.points[$0].x, y: t.points[$0].y)) }
            guard free.count >= 3, Double(free.count) >= 0.6 * Double(t.count) else { continue }
            for i in free { taken.insert(Spot(f: t.frames[i], x: t.points[i].x, y: t.points[i].y)) }
            out.append(free.count == t.count ? t : t.part(free))
        }
        return out
    }

    static func isBallLike(_ t: BallTrack, frameDiagonal: Double, fps: Double) -> Bool {
        guard t.count >= 3, let first = t.frames.first, let last = t.frames.last else { return false }
        // A ball in flight is found in most frames; stray detections that happen to line up are not.
        let seen = Double(t.count) / Double(last - first + 1)
        guard seen >= 0.6 else { return false }
        // A hard-hit ball can leave the picture within a few frames: accept a short track if it is fast,
        // straight and steady.
        if t.count < max(5, Int((0.07 * fps).rounded())) {
            return seen >= 0.75 && t.count >= max(3, Int((0.033 * fps).rounded(.up)))
                && isFastAndStraight(t, frameDiagonal: frameDiagonal, fps: fps)
        }
        // It has to get somewhere: a flickering spot does not, or it jumps to and fro.
        let box = extent(t)
        return t.pathLength >= 0.025 * frameDiagonal && box >= 0.02 * frameDiagonal && (box >= 0.03 * frameDiagonal || t.pathLength < 1.8 * box)
    }

    /// Is this something that is always there: a yellow shirt, a flower? It is only noticed now and then, when it or the camera
    /// moves a little, but then something ball-like turns up at the same places at other times too. A ball passes through
    /// places that are empty before and after. (A toss may start from a hand that has held the ball for long, but it goes far.)
    static func isFixture(_ t: BallTrack, candidates: [[BallCandidate]], frameDiagonal: Double, fps: Double, motion: CameraMotion? = nil, picture: CGSize? = nil) -> Bool {
        guard let first = t.frames.first, let last = t.frames.last else { return false }
        let apart = Int((0.4 * fps).rounded()), around = Int(15 * fps), n = candidates.count
        let others = Array(max(0, first - around)..<max(0, first - apart)) + Array(min(n, last + apart + 1)..<max(min(n, last + apart + 1), min(n, last + around)))
        // A sample is enough: some places along the way, and some hundred pictures.
        let looked = stride(from: 0, to: others.count, by: max(1, others.count / 400)).map { others[$0] }
        let places = stride(from: 0, to: t.count, by: max(1, t.count / 12)).map { t.points[$0] }
        let maps = motion.map { m in looked.map { m.fromFixed($0) } }
        let near = 0.008 * frameDiagonal
        let open = places.filter { p in
            var shown = 0, seen = 0
            for (i, f) in looked.enumerated() {
                if let maps, let picture {
                    guard let q = maps[i].apply(p), q.x > 0, q.y > 0, q.x < picture.width, q.y < picture.height else { continue }
                }
                shown += 1
                if candidates[f].contains(where: { $0.position.distance(to: p) < near }) { seen += 1 }
            }
            return seen < 2 || Double(seen) <= 0.08 * Double(shown)
        }
        return Double(open.count) < 0.5 * Double(places.count) && extent(open) < 0.05 * frameDiagonal
    }

    /// Diagonal of the box around a track.
    private static func extent(_ t: BallTrack) -> Double { extent(t.points) }
    private static func extent(_ points: [Vec2]) -> Double {
        let xs = points.map(\.x), ys = points.map(\.y)
        return Vec2((xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0)).length
    }

    static func isFastAndStraight(_ t: BallTrack, frameDiagonal: Double, fps: Double) -> Bool {
        let steps = zip(t.points, t.points.dropFirst()).map { $1 - $0 }
        let frames = zip(t.frames, t.frames.dropFirst()).map { Double(max(1, $1 - $0)) }
        let speeds = zip(steps, frames).map { $0.length / $1 }
        guard let slow = speeds.min(), let fast = speeds.max(), slow > 0.72 / fps * frameDiagonal, fast < 1.7 * slow else { return false }
        for (a, b) in zip(steps, steps.dropFirst()) {
            let cosine = (a.x * b.x + a.y * b.y) / (a.length * b.length)
            if cosine < 0.985 { return false }       // within 10° of a straight line
        }
        return true
    }

    // MARK: Joining

    /// Velocity at one end of a track, from its first / last 0.055 s.
    static func velocity(_ t: BallTrack, atEnd: Bool) -> Vec2 {
        let n = t.count
        if atEnd {
            let a = t.times[..<(n - 1)].firstIndex { t.times[n - 1] - $0 <= 0.055 } ?? n - 2
            return (t.points[n - 1] - t.points[a]) / max(1e-6, t.times[n - 1] - t.times[a])
        }
        let b = t.times[1...].lastIndex { $0 - t.times[0] <= 0.055 } ?? 1
        return (t.points[b] - t.points[0]) / max(1e-6, t.times[b] - t.times[0])
    }

    /// Joins flights that continue each other: the same flight after a short gap, or before and after a
    /// bounce. Hits are left as separate flights. Scraps only count where they carry on a flight directly.
    static func join(_ flights: [BallTrack], scraps: [BallTrack], frameDiagonal: Double, fps: Double) -> [BallTrack] {
        let loose = Set(scraps)
        var tracks = (flights + scraps).sorted { $0.times[0] < $1.times[0] }
        var i = 0
        while i < tracks.count {
            let a = tracks[i]
            let va = velocity(a, atEnd: true), ta = a.times[a.count - 1], pa = a.points[a.count - 1]
            var best: (index: Int, distance: Double)? = nil
            for j in tracks.indices where j != i {
                let b = tracks[j]
                let gap = b.times[0] - ta
                guard gap > 0, gap <= 0.12 else { continue }
                if loose.contains(a) || loose.contains(b) {
                    guard gap <= 2.5 / fps, !(loose.contains(a) && loose.contains(b)) else { continue }
                }
                let vb = velocity(b, atEnd: false)
                // Where do the two paths come closest between the last and the first sighting?
                let distance = (0...8).map { k -> Double in
                    let t = ta + gap * Double(k) / 8
                    return (pa + va * (t - ta)).distance(to: b.points[0] + vb * (t - b.times[0]))
                }.min() ?? .infinity
                guard distance <= 0.006 * frameDiagonal + 0.15 * max(va.length, vb.length) * gap else { continue }
                // The same flight: same direction, not faster, perhaps slower (it may be flying away).
                let same = va.dot(vb) > 0.94 * va.length * vb.length && vb.length < 1.25 * va.length && vb.length > 0.45 * va.length
                let continues = same || (vb - va).length < 0.12 * frameDiagonal
                // The last sighting may already be on its way up again, which makes the fall look slower than it was.
                let bounced = bounceBend(from: va, to: vb, frameDiagonal: frameDiagonal) != nil || a.count > 5
                    && bounceBend(from: velocity(a.part(0..<(a.count - 1)), atEnd: true), to: vb, frameDiagonal: frameDiagonal) != nil
                guard continues || bounced else { continue }
                if best == nil || distance < best!.distance { best = (j, distance) }
            }
            if let best {
                let b = tracks[best.index]
                tracks[i] = a + b
                tracks.remove(at: best.index)
                if best.index < i { i -= 1 }
            } else {
                i += 1
            }
        }
        return tracks.filter { !loose.contains($0) }
    }

    /// Ball position per analysed frame (from the longest track covering it).
    public static func positions(tracks: [BallTrack], frameCount: Int) -> [Vec2?] {
        var out = [Vec2?](repeating: nil, count: frameCount)
        var owner = [Int](repeating: 0, count: frameCount)
        for t in tracks {
            for (f, p) in zip(t.frames, t.points) where f < frameCount && t.count > owner[f] {
                out[f] = p; owner[f] = t.count
            }
        }
        return out
    }

    /// The same for showing it: single pictures in which the ball was missed in the middle of its flight get a place too.
    static func filled(_ positions: [Vec2?], tracks: [BallTrack]) -> [Vec2?] {
        var out = positions
        for t in tracks {
            let joints = Set(t.joints)
            for i in t.frames.indices.dropFirst() where !joints.contains(i) && t.frames[i] - t.frames[i - 1] > 1 && t.times[i] - t.times[i - 1] < 0.1 {
                for f in (t.frames[i - 1] + 1)..<t.frames[i] where out.indices.contains(f) && out[f] == nil {
                    let k = Double(f - t.frames[i - 1]) / Double(t.frames[i] - t.frames[i - 1])
                    out[f] = t.points[i - 1] + (t.points[i] - t.points[i - 1]) * k
                }
            }
        }
        return out
    }

    /// Outgoing ball velocity (display px / s) right after a contact at `time`, if a track starts
    /// near the hitting hand. Returns the velocity, the track's index and where in it the flight starts.
    public static func outgoingVelocity(tracks: [BallTrack], contactTime: Double, hand: Vec2, maxDistance: Double)
        -> (velocity: Vec2, track: Int, start: Int)? {
        var best: (velocity: Vec2, track: Int, start: Int, distance: Double)? = nil
        for (ti, t) in tracks.enumerated() {
            // Points after contact (allow a tiny lead for timing error).
            let idx = t.times.indices.filter { t.times[$0] >= contactTime - 0.02 && t.times[$0] <= contactTime + 0.4 }
            guard idx.count >= 4 else { continue }
            let firstP = t.points[idx[0]]
            let d = firstP.distance(to: hand)
            guard d <= maxDistance, t.times[idx[0]] - contactTime <= 0.15 else { continue }
            let use = idx.filter { t.times[$0] - t.times[idx[0]] <= 0.125 }
            guard use.count >= 3 else { continue }
            let ts = use.map { t.times[$0] }, xs = use.map { t.points[$0].x }, ys = use.map { t.points[$0].y }
            guard let fx = Stats.linearFit(x: ts, y: xs), let fy = Stats.linearFit(x: ts, y: ys) else { continue }
            let v = Vec2(fx.slope, fy.slope)
            if best == nil || d < best!.distance { best = (v, ti, idx[0], d) }
        }
        return best.map { ($0.velocity, $0.track, $0.start) }
    }

    /// Bounces: the ball's path suddenly bends upwards while it keeps going the same way. In free flight
    /// gravity only ever bends the path down, so nothing but the ground (or a racket) does this. It does
    /// not have to look like "down, then up": seen from behind, a ball dropping on the far side of the net
    /// keeps climbing in the picture.
    public static func bounces(in t: BallTrack, frameDiagonal: Double) -> [(index: Int, position: Vec2)] {
        let k = max(3, Int((0.05 * frameRate(of: t.times)).rounded()))      // compare over ±0.05 s
        guard t.count > 2 * k else { return [] }
        func bend(_ i: Int) -> Double? {
            let vin = (t.points[i] - t.points[i - k]) / max(1e-3, t.times[i] - t.times[i - k])
            let vout = (t.points[i + k] - t.points[i]) / max(1e-3, t.times[i + k] - t.times[i])
            return bounceBend(from: vin, to: vout, frameDiagonal: frameDiagonal)
        }
        var out: [(index: Int, position: Vec2)] = []
        var i = k
        while i < t.count - k {
            guard bend(i) != nil else { i += 1; continue }
            // The sharpest bend of this stretch.
            var best = (index: i, value: bend(i) ?? 0)
            var j = i + 1
            while j < t.count - k, j <= i + 2 * k, let b = bend(j) {
                if b > best.value { best = (j, b) }
                j += 1
            }
            out.append((best.index, t.points[best.index]))
            i = max(j, best.index + k) + 1
        }
        return out
    }

    /// Size of the upward bend if this change of velocity (px / s) is a bounce, else nil.
    ///
    /// Flying away from the camera a ball seems to slow down, but it keeps its direction in the picture;
    /// that part of the change is taken out first. What is left must point up, and not back (a hit).
    static func bounceBend(from vin: Vec2, to vout: Vec2, frameDiagonal: Double) -> Double? {
        // The ball must arrive with some speed and not be rising already (a hand lifting it does that).
        guard vin.length > 0.08 * frameDiagonal, vin.y > -0.6 * vin.length else { return nil }
        let slowing = (vin.dot(vout) / vin.dot(vin)).clamped(to: 0.3...1.1)
        let turn = vout - vin * slowing
        guard -turn.y > 0.06 * frameDiagonal, abs(turn.x) <= abs(turn.y) + 0.4 * abs(vin.x),
              vin.x * vout.x >= -pow(0.03 * frameDiagonal, 2),
              // From behind, flying away lifts a ball in the picture: that slows its fall and speeds up its rise.
              vout.length <= 1.15 * vin.length + 0.16 * frameDiagonal else { return nil }
        return -turn.y
    }
}
