import Foundation
import CoreGraphics

/// The ball leaving the player's racket, reconstructed from the ball's flight.
public struct BallLaunch: Sendable, Hashable {
    /// Moment of contact (real time, s) and nearest analysis frame.
    public var time: Double
    public var frame: Int
    /// Where the ball was hit (display px).
    public var position: Vec2
    /// Velocity right after contact (px / s) and its size in body heights / s (image plane).
    public var velocity: Vec2
    public var speed: Double
    /// Contact height above the ground in body heights (NaN when the ground is unknown).
    public var height: Double
    /// An incoming (or tossed) ball was seen arriving at the same place.
    public var hasIncoming: Bool
    /// The flight that follows: index of the ball track, and of the first position after the hit.
    public var track: Int
    public var start: Int
    /// How much speaks for a hit (see `BallContacts.launches`; from 2.5 on it counts).
    public var evidence = 0.0
}

/// A ball thrown up by hand before a serve.
public struct BallToss: Sendable, Hashable {
    public var hand: Side
    /// About when it left the hand (see `BallContacts.tossFlight` for the exact moment), real time, s.
    public var releaseTime: Double
    /// When the serve was hit, or about to be.
    public var contactTime: Double
    public var peakHeight: Double        // body heights above the ground
    /// Its way up and its way down were both seen, on one curve.
    public var isComplete: Bool
}

/// Finds racket contacts from the ball. When the ball is visible this is the best evidence there is:
/// contact lasts 5 ms and the hand is usually a blur, but the ball's path before and after is clear,
/// and the two paths meet exactly where and when it was hit.
///
/// Two stretches of flight also meet at a bounce, at the opponent's racket (which from behind the player can be
/// right next to them in the picture) and where the ball was hidden for a moment. Each meeting is therefore judged
/// by everything that tells a hit from those: a bounce only turns the ball's fall around, it never sends it back or
/// speeds it up; a ball that comes towards the camera grows, and one that was hit away shrinks; at the other end of
/// the court it is much smaller, and right in front of the camera much bigger; and a hit has a hand near it, swinging.
public enum BallContacts {

    /// Furthest a ball can be hit from the base of the neck: arm plus racket plus a margin.
    static let reach = 1.05
    /// How much has to speak for a hit.
    static let threshold = 2.5
    /// Diameter of a ball, as a share of the player's height.
    static let ballSize = 0.067 / 1.75

    /// A stretch of free flight: part of a track.
    struct Piece {
        var track: Int
        var range: Range<Int>
        /// The way it is moving at its start and at its end.
        var first: End
        var last: End
    }

    /// How the ball moves at one end of a stretch of flight.
    struct End {
        var time: Double
        var path: BallTracker.Prediction
        /// Relative change of its size per second, with standard error; > 0: coming closer.
        var growth: (value: Double, error: Double)?
        var width: Double?

        func position(at t: Double) -> Vec2 { path.position(after: t - time) }
        func velocity(at t: Double) -> Vec2 {
            Vec2(path.x.1 + path.x.2 * (t - time), path.y.1 + path.y.2 * (t - time))
        }

        init?(_ t: BallTrack, _ range: Range<Int>, atEnd: Bool, diagonal: Double, frameTime: Double) {
            guard range.count >= 2 else { return nil }
            let origin = atEnd ? range.upperBound - 1 : range.lowerBound
            time = t.times[origin]
            let time = time
            func near(_ span: Double, atLeast n: Int) -> [Int] {
                let idx = atEnd ? Array(range.reversed()) : Array(range)
                return idx.enumerated().prefix { $0.offset < n || abs(t.times[$0.element] - time) <= span }.map(\.element)
            }
            let idx = near(0.15, atLeast: 4)
            let speed = t.points[idx[0]].distance(to: t.points[idx[1]]) / max(1e-4, abs(t.times[idx[0]] - t.times[idx[1]]))
            guard let path = BallTracker.Prediction(idx.map { (t.times[$0] - time, t.points[$0]) },
                                                    noise: BallTracker.noise(speed: speed, frameTime: frameTime, frameDiagonal: diagonal),
                                                    topSpeed: BallTracker.maxSpeed * diagonal, bend: BallTracker.bend(speed: speed, frameDiagonal: diagonal)) else { return nil }
            self.path = path
            guard !t.widths.isEmpty else { return }
            width = Stats.median(near(0, atLeast: 5).map { t.widths[$0] })
            // The size of a small, blurred spot is a rough measure: only a fit over a while tells which way it goes.
            let wide = near(0.25, atLeast: 4).filter { t.widths[$0] > 0 }
            guard wide.count >= 4, let fit = Stats.linearFit(x: wide.map { t.times[$0] }, y: wide.map { log(t.widths[$0]) }) else { return }
            let middle = wide.reduce(0) { $0 + t.times[$1] } / Double(wide.count)
            let spread = wide.reduce(0) { $0 + pow(t.times[$1] - middle, 2) }
            let misfit = wide.reduce(0) { $0 + pow(log(t.widths[$1]) - fit.intercept - fit.slope * t.times[$1], 2) } / Double(max(1, wide.count - 2))
            growth = (fit.slope, (max(0.01, misfit) / max(1e-6, spread)).squareRoot())
        }
    }

    /// - Parameters:
    ///   - sideness: how side-on the camera is (0 = behind / in front, 1 = square to the court's length).
    ///   - rear: whether the camera is behind the player (nil = not known).
    ///   - picture: size of the video picture, px (to know when a ball flew out of it).
    ///   - motion: how the camera moved, if it did: then all places are those in its fixed picture.
    public static func launches(tracks: [BallTrack], kin: Kinematics, sideness: Double, rear: Bool? = nil, picture: CGSize, motion: CameraMotion? = nil) -> [BallLaunch] {
        merge(judged(tracks: tracks, kin: kin, sideness: sideness, rear: rear, picture: picture, motion: motion).filter { $0.evidence >= threshold }, [])
    }

    /// Contacts the ball alone leaves in doubt: too little for a hit, unless the player swings at that very moment.
    static func possible(tracks: [BallTrack], kin: Kinematics, sideness: Double, rear: Bool? = nil, picture: CGSize, motion: CameraMotion? = nil) -> [BallLaunch] {
        merge(judged(tracks: tracks, kin: kin, sideness: sideness, rear: rear, picture: picture, motion: motion).filter { $0.evidence >= 1.5 && $0.evidence < threshold }, [])
    }

    /// Moments (real time, s) when a ball arrived at the player, or left them, and what became of it was not seen: too
    /// little for a hit on its own, but it confirms a swing.
    static func arrivalsAndDepartures(tracks: [BallTrack], kin: Kinematics, picture: CGSize) -> [Double] {
        let diagonal = Double(picture.width * picture.width + picture.height * picture.height).squareRoot()
        func near(_ p: Vec2, _ time: Double) -> Bool {
            guard let f = nearestFrame(kin, time), kin.heightPx[f] > 1, let neck = kin.series.point(.neck, f) ?? kin.series.point(.root, f) else { return false }
            return p.distance(to: neck) < reach * kin.heightPx[f]
        }
        func isBigEnough(_ e: End) -> Bool {
            guard let width = e.width, let f = nearestFrame(kin, e.time) else { return true }
            return width > 0.4 * ballSize * kin.heightPx[f]
        }
        return tracks.indices.flatMap { ti -> [Double] in
            let pieces = pieces(of: ti, tracks, kin: kin, diagonal: diagonal), t = tracks[ti]
            var out: [Double] = []
            if let last = pieces.last, last.range.upperBound == t.count, near(t.points[t.count - 1], last.last.time), isBigEnough(last.last) { out.append(last.last.time) }
            if let first = pieces.first, first.range.lowerBound == 0, near(t.points[0], first.first.time), isBigEnough(first.first) { out.append(first.first.time) }
            return out
        }
    }

    /// Moments (real time, s) when a ball that had been elsewhere came right up to a hand and got away again: seen from in
    /// front its path through the hit can look perfectly smooth. (A ball bounced before a serve never gets away.)
    static func visits(tracks: [BallTrack], kin: Kinematics) -> [Double] {
        tracks.flatMap { t -> [Double] in
            guard t.count >= 6, t.widths.count == t.count else { return [] }
            let frames = t.times.map { nearestFrame(kin, $0) }
            /// From the nearer hand, and from the neck, body heights; and the ball's size against that of one at the player's distance.
            func place(_ i: Int) -> (hand: Double, neck: Double, size: Double)? {
                guard let f = frames[i], kin.heightPx[f] > 1, let neck = kin.series.point(.neck, f),
                      let hand = Side.allCases.compactMap({ kin.series.point(.wrist($0), f)?.distance(to: t.points[i]) }).min() else { return nil }
                return (hand / kin.heightPx[f], neck.distance(to: t.points[i]) / kin.heightPx[f], t.widths[i] / (ballSize * kin.heightPx[f]))
            }
            let places = (0..<t.count).map(place)
            var out: [Double] = []
            for i in 1..<(t.count - 1) {
                guard let here = places[i], here.hand < 0.55, (0.3...tooBig).contains(here.size),
                      !(max(0, i - 6)...min(t.count - 1, i + 6)).contains(where: { places[$0].map { $0.hand < here.hand } ?? false }) else { continue }
                func isElsewhere(_ k: Int) -> Bool { places[k].map { $0.neck > 1.05 || $0.size > 1.5 * here.size || $0.size < 0.65 * here.size } ?? false }
                func isThere(_ range: [Int]) -> Bool { range.filter { abs(t.times[$0] - t.times[i]) < 0.7 && isElsewhere($0) }.count >= 3 }
                if isThere(Array(0..<i)), isThere(Array((i + 1)..<t.count)) { out.append(t.times[i]) }
            }
            return out
        }
    }

    /// A ball that looks this much bigger than it would at the player's distance is on its way past the camera.
    static let tooBig = 1.9

    /// Every stretch of flight that may have started at the racket, with how much speaks for that.
    static func judged(tracks: [BallTrack], kin: Kinematics, sideness: Double, rear: Bool?, picture: CGSize, motion: CameraMotion? = nil) -> [BallLaunch] {
        let diagonal = Double(picture.width * picture.width + picture.height * picture.height).squareRoot()
        let pieces = tracks.indices.flatMap { self.pieces(of: $0, tracks, kin: kin, diagonal: diagonal) }
        var found: [BallLaunch] = []
        for out in pieces {
            var best: BallLaunch? = nil
            for arriving in pieces where arriving.last.time < out.first.time && out.first.time - arriving.last.time <= 0.27 {
                guard let l = launch(from: arriving, to: out, tracks: tracks, kin: kin, sideness: sideness, rear: rear, picture: picture, motion: motion) else { continue }
                if best == nil || l.evidence > best!.evidence { best = l }
            }
            if best == nil || best!.evidence < threshold,
               let l = launch(from: nil, to: out, tracks: tracks, kin: kin, sideness: sideness, rear: rear, picture: picture, motion: motion),
               best == nil || l.evidence > best!.evidence { best = l }
            if let best { found.append(best) }
        }
        return found
    }

    /// Nobody hits twice within half a second: keeps the best-supported one of those that are too close.
    static func merge(_ a: [BallLaunch], _ b: [BallLaunch]) -> [BallLaunch] {
        var kept: [BallLaunch] = []
        for l in (a + b).sorted(by: { $0.evidence > $1.evidence }) where !kept.contains(where: { abs($0.time - l.time) < 0.55 }) { kept.append(l) }
        return kept.sorted { $0.time < $1.time }
    }

    /// Cuts a track where something may have happened to the ball: where flights were joined, and at sharp bends.
    static func pieces(of ti: Int, _ tracks: [BallTrack], kin: Kinematics, diagonal: Double) -> [Piece] {
        let t = tracks[ti], k = max(2, Int((0.04 * kin.sampleRate).rounded()))      // compare over ±0.04 s
        guard t.count >= 3 else { return [] }
        var cuts = Set(t.joints.filter { $0 > 0 && $0 < t.count })
        if t.count >= 2 * k + 3 {
            func bend(_ i: Int) -> Double {
                guard let f = nearestFrame(kin, t.times[i]), kin.heightPx[f] > 1 else { return 0 }
                let before = (t.points[i] - t.points[i - k]) / max(1e-3, t.times[i] - t.times[i - k])
                let after = (t.points[i + k] - t.points[i]) / max(1e-3, t.times[i + k] - t.times[i])
                // Flying away from the camera a ball seems to slow down quickly: that is no event.
                let slowing = before.length > 0 ? (before.dot(after) / before.dot(before)).clamped(to: 0.35...1.1) : 1
                return (after - before * slowing).length / kin.heightPx[f]
            }
            let bends = (0..<t.count).map { $0 >= k && $0 < t.count - k ? bend($0) : 0 }
            // From far behind the player even a serve hardly turns in the picture: where a hand swings at the ball right then,
            // a small bend will do.
            func isSwungAt(_ i: Int) -> Bool {
                guard let f = nearestFrame(kin, t.times[i]), let neck = kin.series.point(.neck, f), t.points[i].distance(to: neck) < reach * kin.heightPx[f] else { return false }
                let around = kin.series.frames(from: t.times[i] - 0.08, to: t.times[i] + 0.08)
                return Side.allCases.contains { side in
                    around.contains { kin.wristSpeed(side)[$0] > 2.2 } && (kin.series.point(.wrist(side), f)?.distance(to: t.points[i]) ?? .infinity) < 0.5 * kin.heightPx[f]
                }
            }
            for i in k..<(t.count - k) where bends[i] > 0.9 && bends[i] == bends[max(0, i - k)...min(t.count - 1, i + k)].max() && (bends[i] > 2.2 || isSwungAt(i)) {
                if !cuts.contains(where: { abs($0 - i) <= k }) { cuts.insert(i + 1) }
            }
        }
        let limits = [0] + cuts.sorted() + [t.count]
        return zip(limits, limits.dropFirst()).compactMap { a, b in
            guard b - a >= 3, let first = End(t, a..<b, atEnd: false, diagonal: diagonal, frameTime: 1 / kin.sampleRate),
                  let last = End(t, a..<b, atEnd: true, diagonal: diagonal, frameTime: 1 / kin.sampleRate) else { return nil }
            return Piece(track: ti, range: a..<b, first: first, last: last)
        }
    }

    static func nearestFrame(_ kin: Kinematics, _ time: Double) -> Int? {
        guard kin.frameCount > 0 else { return nil }
        let f = kin.series.frame(at: time)
        return abs(kin.times[f] - time) < 0.2 ? f : nil
    }

    /// How far this change of velocity (body heights / s) is from anything that happens without a racket: the ball
    /// flying on, or bouncing off the ground.
    static func unlikeBounce(_ vin: Vec2, _ vout: Vec2) -> Double {
        func outside(_ x: Double, _ a: Double, _ b: Double) -> Double { max(0, min(a, b) - x, x - max(a, b)) }
        let bounce = vin.y > 0 ? Vec2(outside(vout.x, 0.4 * vin.x, 1.05 * vin.x), outside(vout.y, -0.2 * vin.y, -0.95 * vin.y)).length : .infinity
        let slowing = vin.length > 0 ? (vin.dot(vout) / vin.dot(vin)).clamped(to: 0.6...1.1) : 1
        return min(bounce, (vout - vin * slowing).length)
    }

    /// Judges whether the ball was hit between these two stretches of flight; without `arriving`, whether the second
    /// one starts at the racket.
    private static func launch(from arriving: Piece?, to out: Piece, tracks: [BallTrack], kin: Kinematics, sideness: Double, rear: Bool?, picture: CGSize, motion: CameraMotion?) -> BallLaunch? {
        let t = tracks[out.track], start = out.range.lowerBound, lastTime = t.times[out.range.upperBound - 1]
        guard let f0 = nearestFrame(kin, out.first.time) else { return nil }
        let h = kin.heightPx[f0], frame = 1 / kin.sampleRate
        guard h.isFinite, h > 1 else { return nil }

        // When: where the two paths meet. The ball that arrives is large and clear until the racket gets it, the one that
        // leaves is a streak at first: long after the last sighting before it the hit was only if the paths say so clearly.
        var time = out.first.time, position = out.first.position(at: time), apart = 0.0
        if let arriving {
            var best = Double.infinity
            for step in 0...16 {
                let at = arriving.last.time + (out.first.time - arriving.last.time) * Double(step) / 16
                let a = arriving.last.position(at: at), b = out.first.position(at: at), d = a.distance(to: b) / h
                let cost = d + 1.5 * max(0, at - arriving.last.time - 0.05)
                if cost < best { best = cost; time = at; apart = d; position = d > 0.1 ? a : (a + b) / 2 }
            }
            guard apart < 0.7 else { return nil }
        } else {
            // Without an arriving ball: where the path, followed back, passes closest to a hand.
            var best = Double.infinity
            for step in 0...12 {
                let at = out.first.time - 0.1 * Double(step) / 12, q = out.first.position(at: at)
                guard let f = nearestFrame(kin, at) else { continue }
                let d = Side.allCases.compactMap { kin.series.point(.wrist($0), f)?.distance(to: q) }.min() ?? kin.series.point(.neck, f)?.distance(to: q) ?? .infinity
                if d < best { best = d; time = at; position = q }
            }
        }
        guard let f = nearestFrame(kin, time), kin.heightPx[f] > 1, let neck = kin.series.point(.neck, f) ?? kin.series.point(.root, f) else { return nil }
        guard position.distance(to: neck) / h <= reach else { return nil }

        // How fast it leaves: the streak right after the hit is often missed, then the way to the first sighting tells.
        var velocity = out.first.velocity(at: max(time, out.first.time - 0.03))
        if out.first.time - time > 1.6 * frame { velocity = (out.first.position(at: out.first.time) - position) / (out.first.time - time) }
        let vout = velocity / h
        let height = kin.groundY[f].isFinite ? (kin.groundY[f] - position.y) / h : .nan
        let overhead = height.isFinite && height > 1.15

        // Tennis shots leave the racket forwards, not steeply down at the ground (seen from behind, a serve does look steep).
        guard velocity.y < (overhead || sideness < 0.6 ? 0.9 : 0.55) * velocity.length else { return nil }
        if sideness >= 0.6 {
            // The ball really gets away from the player (a racket or shoe the same colour as the ball moves just as
            // fast, but stays within arm's reach), or into the distance.
            let points = t.points[out.range]
            let furthest = points.map { $0.distance(to: neck) }.max() ?? 0
            let next = points.last! + velocity * (2.5 * frame), last = nearestFrame(kin, lastTime) ?? f
            let leaves = !CGRect(origin: .zero, size: picture).contains((motion?.fromFixed(last).apply(next) ?? next).cgPoint)
            let shrinks = out.first.growth.map { abs($0.value) > 2 * $0.error && abs($0.value) > 0.8 } ?? false
            guard furthest / h > (leaves ? 0.9 : 1.15) || shrinks || lastTime - time > 0.25 else { return nil }
        }

        // What speaks for a hit.
        var evidence = 0.0
        if let arriving {
            evidence += min(4, unlikeBounce(arriving.last.velocity(at: time) / h, vout))
            evidence -= 2 * max(0, 2 - vout.length)          // even a drop shot leaves with 3 m/s
        } else {
            // A flight that starts next to a hand may also be a ball that was hidden, thrown or tossed.
            guard lastTime - out.first.time >= 0.1, vout.length > 2 else { return nil }
            let tossLike = vout.y < 0 && abs(vout.x) < 0.35 * abs(vout.y) && vout.length < 6 && !overhead
            evidence += min(3, 0.6 * (vout.length - 1.5)) + (overhead ? 1 : 0) - (tossLike ? 1.5 : 0)
            guard Side.allCases.contains(where: { (kin.series.point(.wrist($0), f)?.distance(to: position) ?? .infinity) < 0.5 * h }) else { return nil }
        }
        if sideness < 0.6 {
            // Coming closer before the hit and flying away after it (or, from in front, the other way round).
            let before = arriving?.last.growth ?? (0, 0), after = out.first.growth
            if let after, arriving == nil || arriving?.last.growth != nil {
                let flip = before.value - after.value, sure = (pow(before.error, 2) + pow(after.error, 2) + 0.25).squareRoot()
                let towards = rear.map { $0 ? flip : -flip } ?? abs(flip)
                evidence += (0.7 * towards / sure).clamped(to: -1.5...2)
            }
        }
        // Next to the player it looks as big as a ball does there: neither like one far behind them nor like a speck on their
        // clothes, and not like one right in front of the camera.
        let widths = [arriving?.last.width, out.first.width].compactMap { $0 }
        if let width = widths.max() { evidence -= (sideness < 0.6 ? 4 : 8) * max(0, 0.5 - width / (ballSize * h)) }
        if let width = widths.min() { evidence -= 4 * max(0, width / (ballSize * h) - tooBig) }
        if let hand = Side.allCases.compactMap({ kin.series.point(.wrist($0), f)?.distance(to: position) }).min() {
            evidence -= 4 * max(0, hand / h - 0.45)
        }
        let around = kin.series.frames(from: time - 0.12, to: time + 0.35)
        if let swing = Stats.max(Side.allCases.flatMap { side in around.map { kin.wristSpeed(side)[$0] } }.filter(\.isFinite)) {
            evidence += ((swing - 1.5) / 1.5).clamped(to: -1...1)
        }
        return BallLaunch(time: time, frame: f, position: position, velocity: velocity, speed: vout.length, height: height,
                          hasIncoming: arriving != nil, track: out.track, start: start, evidence: evidence)
    }

    /// The toss before a serve: a ball that leaves one hand slowly, rises above the head and is still
    /// in the air shortly before contact.
    public static func toss(before contact: Double, hit: Vec2? = nil, tracks: [BallTrack], kin: Kinematics) -> BallToss? {
        if let f = tossFlight(before: contact, hit: hit, tracks: tracks, kin: kin), let ft = nearestFrame(kin, f.peakTime), kin.heightPx[ft] > 1, kin.groundY[ft].isFinite {
            return BallToss(hand: f.hand, releaseTime: f.releaseTime, contactTime: contact, peakHeight: (kin.groundY[ft] - f.peak.y) / kin.heightPx[ft], isComplete: f.complete)
        }
        // Too few sightings for a curve: the rise from the hand will do, if the ball was still there just before contact.
        return tracks.compactMap { t -> BallToss? in
            guard let last = t.times.last, last > contact - 0.7, let r = rise(of: t, before: contact, kin: kin) else { return nil }
            return BallToss(hand: r.hand, releaseTime: t.times[r.start], contactTime: contact, peakHeight: r.peakHeight, isComplete: false)
        }.max { $0.peakHeight < $1.peakHeight }
    }
}
